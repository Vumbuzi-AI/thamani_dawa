defmodule ThamaniDawaWeb.OAuthURLs do
  @moduledoc """
  The public URLs of the OAuth authorization server (the app host) and the MCP
  resources (the API hosts), built from the configured `TD_*_HOST` names with
  `ThamaniDawaWeb.Hosts.url/2`.

  The port is the configured one: 443 in production, and the dev or test
  listener port otherwise, so the advertised resource, issuer and endpoints
  have the same origin the client reached. One module builds them all, so the
  protected-resource metadata, the authorization-server metadata, the `iss` in
  authorization responses and the token audience agree.
  """

  alias ThamaniDawaWeb.Hosts

  @doc "`scheme://host[:port]` for a surface."
  def base(surface), do: Hosts.url(surface)

  @doc "The authorization server's issuer: the app host."
  def issuer, do: base(:app)

  @doc "The MCP resource URL on a surface (`:api` or `:sandbox_api`)."
  def resource(surface) when surface in [:api, :sandbox_api], do: base(surface) <> "/mcp"

  @doc "The MCP resource URL for the request's host, or `nil` off the API hosts."
  def request_resource(conn) do
    case Hosts.surface(conn.host) do
      surface when surface in [:api, :sandbox_api] -> resource(surface)
      _other -> nil
    end
  end

  @doc "Every MCP resource this deployment serves (API host first)."
  def resources, do: Enum.map([:api, :sandbox_api], &resource/1)
end
