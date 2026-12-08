defmodule ThamaniDawaWeb.MCP.Plug do
  @moduledoc """
  Stateless MCP over Streamable HTTP at `POST /mcp`. One plug serves both
  servers, chosen by the `:server` option (a `ThamaniDawaWeb.MCP.Server`):

    * `ThamaniDawaWeb.MCP.DocsServer` on the docs host, with no sign-in.
    * `ThamaniDawaWeb.MCP.ApiServer` on the API and sandbox API hosts, with a
      `tdp_` key or an OAuth access token.

  `:surfaces` lists the hosts (see `ThamaniDawaWeb.Hosts`) the server answers
  on; anywhere else it is a 404.

  Every request is answered on its own with a JSON body. There are no sessions
  and no server-sent events, so `GET` and `DELETE` return 405.

  Defences, in the order they run:

    1. `OPTIONS` preflights for allowed origins.
    2. Origin validation. A request with an `Origin` header is accepted only from
       the app's own hosts or `TD_MCP_ALLOWED_ORIGINS`. This stops a web page from
       driving the server through a visitor's browser. Requests without `Origin`
       (CLI and desktop clients) pass.
    3. A per-client-IP rate limit, `429` with `Retry-After`.
    4. Credentials, for servers that need them: `401` with `WWW-Authenticate`.
    5. Size caps: `413` above the body limit, and every tool bounds its own input.
    6. `MCP-Protocol-Version` check and `Content-Type` check.
  """

  import Plug.Conn

  alias ThamaniDawaWeb.Hosts
  alias ThamaniDawaWeb.MCP.{Config, JsonRpc, RateLimit}

  @behaviour Plug

  @impl true
  def init(opts) do
    %{
      server: Keyword.get(opts, :server, ThamaniDawaWeb.MCP.DocsServer),
      surfaces: Keyword.get(opts, :surfaces, [:docs])
    }
  end

  @impl true
  def call(conn, %{surfaces: surfaces} = opts) do
    if Map.get(conn.private, :td_surface) in surfaces,
      do: route(conn, opts),
      else: not_found(conn)
  end

  defp route(%Plug.Conn{method: "OPTIONS"} = conn, _opts) do
    case check_origin(conn) do
      :ok -> conn |> put_cors() |> send_resp(204, "") |> halt()
      {:error, :origin} -> forbidden_origin(conn)
    end
  end

  defp route(%Plug.Conn{path_info: [_ | _]} = conn, _opts), do: not_found(conn)

  defp route(conn, %{server: server}) do
    case check_origin(conn) do
      :ok -> conn |> put_cors() |> handle(server)
      {:error, :origin} -> forbidden_origin(conn)
    end
  end

  defp handle(conn, server) do
    with :ok <- check_method(conn),
         :ok <- check_rate(conn),
         {:ok, context} <- authenticate(conn, server),
         :ok <- check_version(conn),
         :ok <- check_content_type(conn),
         {:ok, message, conn} <- read_message(conn) do
      respond(conn, JsonRpc.handle(message, server, context))
    else
      {:error, :unauthorized} ->
        unauthorized(conn, server)

      {:error, :method} ->
        method_not_allowed(conn)

      {:error, {:rate, retry_after}} ->
        rate_limited(conn, retry_after)

      {:error, {:version, version}} ->
        bad_version(conn, version)

      {:error, :content_type} ->
        json(
          conn,
          415,
          JsonRpc.error_body(JsonRpc.invalid_request(), "Send Content-Type: application/json.")
        )

      {:error, {:too_large, conn}} ->
        too_large(conn)

      {:error, {:parse, conn}} ->
        json(
          conn,
          400,
          JsonRpc.error_body(JsonRpc.parse_error(), "The body is not valid JSON.")
        )
    end
  end

  defp respond(conn, {:reply, body}), do: json(conn, 200, body)
  defp respond(conn, {:invalid, body}), do: json(conn, 400, body)
  defp respond(conn, :accepted), do: conn |> send_resp(202, "") |> halt()

  # --- credentials ------------------------------------------------------------

  defp authenticate(conn, server) do
    case server.authenticate(conn) do
      {:ok, context} -> {:ok, context}
      {:error, :unauthorized} -> {:error, :unauthorized}
    end
  end

  defp unauthorized(conn, server) do
    conn
    |> put_resp_header("www-authenticate", server.www_authenticate(conn))
    |> json(
      401,
      JsonRpc.error_body(
        JsonRpc.invalid_request(),
        "Send Authorization: Bearer with a Thamani Dawa partner key or an OAuth access token."
      )
    )
  end

  # --- origin ---------------------------------------------------------------

  defp check_origin(conn) do
    case get_req_header(conn, "origin") do
      [] -> :ok
      [origin] -> if origin_allowed?(origin), do: :ok, else: {:error, :origin}
      _several -> {:error, :origin}
    end
  end

  @doc false
  def origin_allowed?(origin) do
    origin in Config.get(:allowed_origins) or
      (match?(%URI{host: host} when is_binary(host), URI.parse(origin)) and
         own_host?(URI.parse(origin)))
  end

  defp own_host?(%URI{scheme: scheme, host: host}) when scheme in ["http", "https"] do
    host = String.downcase(host)
    Enum.any?(Hosts.surfaces(), &(Hosts.host(&1) == host))
  end

  defp own_host?(_uri), do: false

  defp put_cors(conn) do
    case get_req_header(conn, "origin") do
      [origin] ->
        conn
        |> put_resp_header("access-control-allow-origin", origin)
        |> put_resp_header("access-control-allow-methods", "POST, OPTIONS")
        |> put_resp_header(
          "access-control-allow-headers",
          "authorization, content-type, accept, mcp-protocol-version"
        )
        |> put_resp_header("access-control-expose-headers", "www-authenticate")
        |> put_resp_header("access-control-max-age", "600")
        |> put_resp_header("vary", "Origin")

      _none ->
        conn
    end
  end

  defp not_found(conn),
    do: json(conn, 404, JsonRpc.error_body(JsonRpc.invalid_request(), "Not found."))

  defp forbidden_origin(conn),
    do:
      json(
        conn,
        403,
        JsonRpc.error_body(JsonRpc.invalid_request(), "This origin is not allowed.")
      )

  # --- method, rate limit, headers -------------------------------------------

  defp check_method(%Plug.Conn{method: "POST"}), do: :ok
  defp check_method(_conn), do: {:error, :method}

  defp method_not_allowed(conn) do
    conn
    |> put_resp_header("allow", "POST, OPTIONS")
    |> json(
      405,
      JsonRpc.error_body(
        JsonRpc.invalid_request(),
        "Use POST. This server has no streams or sessions."
      )
    )
  end

  defp check_rate(conn) do
    case RateLimit.hit(
           {:mcp, client_ip(conn)},
           Config.get(:rate_limit),
           Config.get(:rate_window_ms)
         ) do
      :ok -> :ok
      {:error, retry_after} -> {:error, {:rate, retry_after}}
    end
  end

  defp rate_limited(conn, retry_after) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(retry_after))
    |> json(
      429,
      JsonRpc.error_body(-32_000, "Too many requests. Retry in #{retry_after} seconds.")
    )
  end

  @doc false
  # The socket address, unless `trusted_proxy_hops` says N proxies append to
  # x-forwarded-for. Then the address N entries from the right is the client:
  # earlier entries are written by the client itself and can be forged.
  def client_ip(conn) do
    hops = Config.get(:trusted_proxy_hops)

    forwarded =
      if hops > 0 do
        conn
        |> get_req_header("x-forwarded-for")
        |> Enum.flat_map(&String.split(&1, ","))
        |> Enum.map(&String.trim/1)
        |> Enum.at(-hops)
      end

    with value when is_binary(value) <- forwarded,
         {:ok, ip} <- :inet.parse_address(String.to_charlist(value)) do
      ip
    else
      _ -> conn.remote_ip
    end
    |> :inet.ntoa()
    |> to_string()
  end

  defp check_version(conn) do
    case get_req_header(conn, "mcp-protocol-version") do
      [] ->
        :ok

      [version] ->
        if version in JsonRpc.supported_versions(), do: :ok, else: {:error, {:version, version}}

      _several ->
        {:error, {:version, "multiple"}}
    end
  end

  defp bad_version(conn, version) do
    message =
      "Unsupported MCP-Protocol-Version #{inspect(String.slice(version, 0, 32))}. Supported: #{Enum.join(JsonRpc.supported_versions(), ", ")}."

    json(conn, 400, JsonRpc.error_body(JsonRpc.invalid_request(), message))
  end

  defp check_content_type(conn) do
    case get_req_header(conn, "content-type") do
      ["application/json" <> _] -> :ok
      _ -> {:error, :content_type}
    end
  end

  # --- body ------------------------------------------------------------------

  defp read_message(conn) do
    max = Config.get(:max_body_bytes)

    declared =
      case get_req_header(conn, "content-length") do
        [length] -> Integer.parse(length)
        _ -> :error
      end

    if match?({n, ""} when n > max, declared) do
      {:error, {:too_large, conn}}
    else
      case read_body(conn, length: max, read_length: max) do
        {:ok, body, conn} -> decode(body, conn)
        {:more, _partial, conn} -> {:error, {:too_large, conn}}
        {:error, _reason} -> {:error, {:parse, conn}}
      end
    end
  end

  defp too_large(conn) do
    conn
    |> put_resp_header("connection", "close")
    |> json(
      413,
      JsonRpc.error_body(
        JsonRpc.invalid_request(),
        "The request is larger than #{Config.get(:max_body_bytes)} bytes."
      )
    )
  end

  defp decode(body, conn) do
    case Jason.decode(body) do
      {:ok, message} -> {:ok, message, conn}
      {:error, _reason} -> {:error, {:parse, conn}}
    end
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end
end
