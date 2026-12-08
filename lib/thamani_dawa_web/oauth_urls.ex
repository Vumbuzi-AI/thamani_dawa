defmodule ThamaniDawaWeb.OAuthURLs do
  @moduledoc """
  The public URLs of the OAuth authorization server (the app host) and the MCP
  resources (the API hosts), built from the configured `TD_*_HOST` names.
  """

  alias ThamaniDawaWeb.Hosts

  @doc """
  `scheme://host[:port]`. Behind a TLS-terminating proxy the socket is plain
  HTTP on an internal port, so a configured endpoint URL scheme (production)
  wins over the socket.
  """
  def base(conn, host) do
    url = ThamaniDawaWeb.Endpoint.config(:url) || []

    {scheme, port} =
      case url[:scheme] do
        scheme when scheme in ["http", "https"] -> {scheme, url[:port]}
        _ -> {Atom.to_string(conn.scheme), conn.port}
      end

    default? = {scheme, port} in [{"https", nil}, {"https", 443}, {"http", nil}, {"http", 80}]
    "#{scheme}://#{host}#{if default?, do: "", else: ":#{port}"}"
  end

  @doc "The authorization server's issuer: the app host."
  def issuer(conn), do: base(conn, Hosts.host(:app))

  @doc "The MCP resource URL on a host."
  def resource(conn, host), do: base(conn, host) <> "/mcp"

  @doc "Every MCP resource this deployment serves (API host first)."
  def resources(conn), do: Enum.map([:api, :sandbox_api], &resource(conn, Hosts.host(&1)))
end
