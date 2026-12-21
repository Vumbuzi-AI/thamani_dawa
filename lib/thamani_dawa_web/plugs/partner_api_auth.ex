defmodule ThamaniDawaWeb.Plugs.PartnerApiAuth do
  import Plug.Conn

  alias ThamaniDawa.Partners
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  def init(opts), do: opts

  # The API MCP server has already authenticated the caller and hands the
  # integration over in conn.private, which HTTP clients cannot set.
  def call(%Plug.Conn{private: %{partner_mcp_integration: integration}} = conn, _opts) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> assign(:partner_integration, integration)
    |> parse_body()
  end

  def call(conn, _opts) do
    with [<<"Bearer ", credential::binary>>] <- get_req_header(conn, "authorization"),
         {:ok, integration} <- Partners.authenticate(credential) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> assign(:partner_integration, integration)
      |> register_before_send(&rate_limit_headers(&1, integration.id))
      |> parse_body()
    else
      _ -> ErrorJSON.send(conn, :unauthorized)
    end
  end

  defp rate_limit_headers(%Plug.Conn{method: method} = conn, _integration_id)
       when method in ["GET", "HEAD", "OPTIONS"],
       do: conn

  defp rate_limit_headers(conn, integration_id) do
    {limit, remaining, reset} = Partners.write_allowance(integration_id)

    conn
    |> put_resp_header("ratelimit-limit", Integer.to_string(limit))
    |> put_resp_header("ratelimit-remaining", Integer.to_string(remaining))
    |> put_resp_header("ratelimit-reset", Integer.to_string(reset))
  end

  def require_grant(conn, grants) do
    if grants in conn.assigns.partner_integration.grants do
      conn
    else
      ErrorJSON.send(conn, :forbidden)
    end
  end

  def require_key(conn, _opts) do
    with [key] when byte_size(key) in 1..128 <- get_req_header(conn, "idempotency-key"),
         true <- Regex.match?(~r/\A[!-~]+\z/, key) do
      assign(conn, :partner_idempotency_key, key)
    else
      _ -> ErrorJSON.send(conn, :idempotency_key_required)
    end
  end

  defp parse_body(%Plug.Conn{method: method} = conn) when method in ["GET", "HEAD"], do: conn

  defp parse_body(%Plug.Conn{path_info: ["partner", "v1", "imports"]} = conn) do
    case get_req_header(conn, "content-type") do
      ["text/csv" <> suffix] when suffix == "" or binary_part(suffix, 0, 1) == ";" ->
        limit = Application.fetch_env!(:thamani_dawa, :partner_request_bytes)

        case read_body(conn, length: limit + 1) do
          {:ok, csv, conn} when byte_size(csv) <= limit ->
            conn = fetch_query_params(conn)

            %{
              conn
              | body_params:
                  Map.merge(Map.take(conn.query_params, ~w(mode ship_from_gln)), %{"csv" => csv})
            }

          {status, _csv, conn} when status in [:ok, :more] ->
            ErrorJSON.send(conn, :too_large)

          {:error, _reason} ->
            ErrorJSON.send(conn, :malformed)
        end

      ["multipart/form-data" <> _] ->
        ErrorJSON.send(conn, :multipart_import)

      _ ->
        parse_json(conn)
    end
  end

  defp parse_body(conn), do: parse_json(conn)

  defp parse_json(conn) do
    opts =
      Plug.Parsers.init(
        parsers: [:json],
        json_decoder: Phoenix.json_library(),
        length: Application.fetch_env!(:thamani_dawa, :partner_request_bytes)
      )

    parsed = Plug.Parsers.call(conn, opts)

    if is_map(parsed.body_params) and not Map.has_key?(parsed.body_params, "_json"),
      do: parsed,
      else: ErrorJSON.send(conn, :malformed)
  rescue
    Plug.Parsers.RequestTooLargeError ->
      ErrorJSON.send(conn, :too_large)

    _exception in [Plug.Parsers.ParseError, Plug.Parsers.UnsupportedMediaTypeError] ->
      ErrorJSON.send(conn, :malformed)
  end
end
