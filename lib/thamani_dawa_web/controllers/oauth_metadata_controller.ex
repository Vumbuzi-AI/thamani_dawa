defmodule ThamaniDawaWeb.OAuthMetadataController do
  @moduledoc """
  Discovery documents for MCP clients:

    * RFC 9728 protected-resource metadata on the API hosts, at
      `/.well-known/oauth-protected-resource` and `.../mcp`.
    * RFC 8414 authorization-server metadata on the app host, at
      `/.well-known/oauth-authorization-server` (and the OpenID path, which some
      clients try first).
  """
  use ThamaniDawaWeb, :controller

  alias ThamaniDawaWeb.OAuthURLs

  def protected_resource(conn, _params) do
    if conn.private[:td_surface] in [:api, :sandbox_api] do
      conn
      |> put_resp_header("cache-control", "public, max-age=3600")
      |> put_resp_header("access-control-allow-origin", "*")
      |> json(%{
        resource: OAuthURLs.resource(conn.private[:td_surface]),
        authorization_servers: [OAuthURLs.issuer()],
        bearer_methods_supported: ["header"],
        scopes_supported: ["mcp"],
        resource_name: "Thamani Dawa Partner API",
        resource_documentation: OAuthURLs.base(:docs) <> "/"
      })
    else
      conn |> put_status(404) |> json(%{error: "not_found"})
    end
  end

  def authorization_server(conn, _params) do
    case conn.private[:td_surface] do
      surface when surface in [:api, :sandbox_api] ->
        query = if conn.query_string in [nil, ""], do: "", else: "?" <> conn.query_string

        conn
        |> put_resp_header("cache-control", "no-store")
        |> redirect(external: OAuthURLs.issuer() <> conn.request_path <> query)

      :docs ->
        conn |> put_status(404) |> json(%{error: "not_found"})

      _app ->
        authorization_server_metadata(conn)
    end
  end

  defp authorization_server_metadata(conn) do
    issuer = OAuthURLs.issuer()

    conn
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> put_resp_header("access-control-allow-origin", "*")
    |> json(%{
      issuer: issuer,
      authorization_endpoint: issuer <> "/oauth/authorize",
      token_endpoint: issuer <> "/oauth/token",
      registration_endpoint: issuer <> "/oauth/register",
      client_id_metadata_document_supported: true,
      response_types_supported: ["code"],
      grant_types_supported: ["authorization_code", "refresh_token"],
      code_challenge_methods_supported: ["S256"],
      token_endpoint_auth_methods_supported: ["none"],
      scopes_supported: ["mcp"]
    })
  end
end
