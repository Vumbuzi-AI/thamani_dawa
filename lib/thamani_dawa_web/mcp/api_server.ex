defmodule ThamaniDawaWeb.MCP.ApiServer do
  @moduledoc """
  The API MCP server, `POST /mcp` on the API and sandbox API hosts.

  The caller signs in with `Authorization: Bearer` and either a `tdp_` partner
  key or an OAuth access token issued for this server. Either way the request
  acts as one partner integration, and `ThamaniDawaWeb.MCP.ApiTools` offers only
  the operations that integration may call.
  """

  @behaviour ThamaniDawaWeb.MCP.Server

  import Plug.Conn

  alias ThamaniDawa.{Environment, Partners}
  alias ThamaniDawaWeb.MCP.{ApiTools, Config}

  @info %{
    "name" => "thamani-dawa-api",
    "title" => "Thamani Dawa Partner API",
    "version" => "1.0.0"
  }

  @impl true
  def info, do: @info

  @impl true
  def instructions(context) do
    writes =
      if context.writes?,
        do:
          "Write tools are on for this integration. Each write sends an Idempotency-Key derived from its arguments, so repeating a call returns the first result.",
        else: "This integration has read tools only."

    """
    Calls the Thamani Dawa Partner API v1 (#{Environment.current()}) as one partner integration \
    (#{context.integration.role}, grants: #{Enum.join(Enum.sort(context.integration.grants), ", ")}). \
    Every tool is one API operation; results are the API's JSON responses. \
    Lists page with next_cursor: pass it back as the cursor argument. \
    Writes that start background work return 202 with a job; poll it with getJob. \
    #{writes}\
    """
  end

  @impl true
  def tools(context), do: ApiTools.definitions(context)

  @impl true
  def call(name, arguments, context), do: ApiTools.call(name, arguments, context)

  @impl true
  def max_result_bytes, do: Config.get(:api_max_result_bytes)

  @impl true
  def authenticate(conn) do
    with [<<"Bearer ", token::binary>>] <- get_req_header(conn, "authorization"),
         {:ok, integration, via} <- verify(String.trim(token), conn) do
      {:ok, context(conn, integration, via)}
    else
      _ -> {:error, :unauthorized}
    end
  end

  defp verify("tdp_" <> _ = key, _conn) do
    case Partners.authenticate(key) do
      {:ok, integration} -> {:ok, integration, :key}
      {:error, _reason} -> :error
    end
  end

  defp verify(token, conn) do
    case oauth_module().verify_access_token(token, resource_url(conn)) do
      {:ok, integration} -> {:ok, integration, :oauth}
      {:error, _reason} -> :error
    end
  end

  defp context(conn, integration, via) do
    %{
      integration: integration,
      via: via,
      writes?: integration.mcp_writes_enabled == true,
      host: conn.host,
      scheme: conn.scheme,
      port: conn.port,
      remote_ip: conn.remote_ip
    }
  end

  @impl true
  def www_authenticate(conn) do
    ~s(Bearer realm="thamani-dawa-mcp", resource_metadata="#{metadata_url(conn)}")
  end

  @doc "This server's resource URL (the OAuth audience): the `/mcp` URL on the request's host."
  def resource_url(conn), do: base_url(conn) <> "/mcp"

  @doc "The RFC 9728 protected-resource metadata URL for this host."
  def metadata_url(conn), do: base_url(conn) <> "/.well-known/oauth-protected-resource/mcp"

  @doc false
  # Behind a TLS-terminating proxy the socket is plain HTTP on an internal port,
  # so a configured endpoint URL scheme (production) wins over the socket.
  def base_url(conn) do
    url = ThamaniDawaWeb.Endpoint.config(:url) || []

    {scheme, port} =
      case url[:scheme] do
        scheme when scheme in ["http", "https"] -> {scheme, url[:port]}
        _ -> {Atom.to_string(conn.scheme), conn.port}
      end

    default_port? =
      (port in [nil, 443] and scheme == "https") or (port in [nil, 80] and scheme == "http")

    "#{scheme}://#{conn.host}#{if default_port?, do: "", else: ":#{port}"}"
  end

  defp oauth_module, do: Application.get_env(:thamani_dawa, :mcp_oauth, ThamaniDawa.OAuth)
end
