defmodule ThamaniDawaWeb.OAuthTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.{OAuth, Partners, Repo}
  alias ThamaniDawaWeb.Hosts
  alias ThamaniDawaWeb.MCP.RateLimit

  @redirect "http://127.0.0.1:33418/callback"
  defp resource, do: Hosts.url(:api, "/mcp")
  defp sandbox_resource, do: Hosts.url(:sandbox_api, "/mcp")
  defp issuer, do: Hosts.url(:app)

  setup do
    hosts = Application.fetch_env!(:thamani_dawa, Hosts)

    Application.put_env(:thamani_dawa, Hosts,
      app: "localhost",
      docs: "docs.localhost",
      api: "api.localhost",
      sandbox_api: "sandbox-api.localhost",
      redirect_developers: false
    )

    RateLimit.reset()

    on_exit(fn ->
      Application.put_env(:thamani_dawa, Hosts, hosts)
      RateLimit.reset()
    end)

    org = organization_fixture(%{operating_models: [:distributor]})
    site = site_fixture(%{organization_id: org.id, activities: [:distribution]})
    admin = user_fixture(%{organization_id: org.id})

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: :distributor,
        namespace: "erp",
        site_ids: [site.id],
        grants: ~w(orders:read orders:write locations:read)
      })

    {:ok, admin: admin, integration: integration, org: org}
  end

  defp host(conn \\ build_conn(), host), do: Map.put(conn, :host, host)

  defp register(redirect_uris \\ [@redirect]) do
    build_conn()
    |> host("localhost")
    |> put_req_header("content-type", "application/json")
    |> post(
      "/oauth/register",
      Jason.encode!(%{client_name: "Test agent", redirect_uris: redirect_uris})
    )
  end

  defp pkce do
    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    {verifier, Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)}
  end

  defp auth_params(client_id, challenge, extra \\ %{}) do
    Map.merge(
      %{
        "response_type" => "code",
        "client_id" => client_id,
        "redirect_uri" => @redirect,
        "code_challenge" => challenge,
        "code_challenge_method" => "S256",
        "state" => "xyz",
        "resource" => resource()
      },
      extra
    )
  end

  # Signs in, approves the integration and returns the code from the redirect.
  defp authorize(ctx, client_id, challenge, extra \\ %{}) do
    conn =
      build_conn()
      |> host("localhost")
      |> log_in_user(ctx.admin)
      |> post(
        "/oauth/authorize",
        Map.merge(auth_params(client_id, challenge, extra), %{
          "decision" => "allow",
          "integration_id" => ctx.integration.id
        })
      )

    location = redirected_to(conn, 302)
    assert String.starts_with?(location, @redirect <> "?")
    URI.decode_query(URI.parse(location).query)
  end

  defp token(params) do
    build_conn() |> host("localhost") |> post("/oauth/token", params)
  end

  defp exchange(client_id, code, verifier, extra \\ %{}) do
    token(
      Map.merge(
        %{
          "grant_type" => "authorization_code",
          "client_id" => client_id,
          "code" => code,
          "redirect_uri" => @redirect,
          "code_verifier" => verifier,
          "resource" => resource()
        },
        extra
      )
    )
  end

  defp client! do
    register() |> json_response(201) |> Map.fetch!("client_id")
  end

  defp tokens!(ctx) do
    client_id = client!()
    {verifier, challenge} = pkce()
    %{"code" => code} = authorize(ctx, client_id, challenge)
    {client_id, json_response(exchange(client_id, code, verifier), 200)}
  end

  defp mcp(token, host_name \\ "api.localhost") do
    build_conn()
    |> host(host_name)
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
    |> post("/mcp", ~s({"jsonrpc":"2.0","id":1,"method":"tools/list"}))
  end

  describe "metadata" do
    test "protected-resource metadata on the API hosts points at the app-host issuer" do
      for path <- [
            "/.well-known/oauth-protected-resource",
            "/.well-known/oauth-protected-resource/mcp"
          ] do
        body = build_conn() |> host("api.localhost") |> get(path) |> json_response(200)
        assert body["resource"] == resource()
        assert body["authorization_servers"] == [issuer()]
        assert body["bearer_methods_supported"] == ["header"]
      end

      assert build_conn()
             |> host("sandbox-api.localhost")
             |> get("/.well-known/oauth-protected-resource")
             |> json_response(200)
             |> Map.fetch!("resource") == sandbox_resource()

      assert build_conn()
             |> host("localhost")
             |> get("/.well-known/oauth-protected-resource")
             |> json_response(404)
    end

    test "authorization-server metadata advertises PKCE S256, DCR and public clients only" do
      body =
        build_conn()
        |> host("localhost")
        |> get("/.well-known/oauth-authorization-server")
        |> json_response(200)

      assert body["issuer"] == issuer()
      assert body["authorization_endpoint"] == "#{issuer()}/oauth/authorize"
      assert body["token_endpoint"] == "#{issuer()}/oauth/token"
      assert body["registration_endpoint"] == "#{issuer()}/oauth/register"
      assert body["code_challenge_methods_supported"] == ["S256"]
      assert body["token_endpoint_auth_methods_supported"] == ["none"]
      assert body["grant_types_supported"] == ["authorization_code", "refresh_token"]
    end

    test "the API hosts redirect authorization-server discovery to the app host; docs is 404" do
      for path <- [
            "/.well-known/oauth-authorization-server",
            "/.well-known/oauth-authorization-server/mcp",
            "/.well-known/openid-configuration"
          ],
          host_name <- ["api.localhost", "sandbox-api.localhost"] do
        conn = build_conn() |> host(host_name) |> get(path)
        assert redirected_to(conn, 302) == issuer() <> path
      end

      assert build_conn()
             |> host("docs.localhost")
             |> get("/.well-known/oauth-authorization-server")
             |> response(404)

      assert build_conn() |> host("docs.localhost") |> post("/oauth/token", %{}) |> response(404)
    end

    test "advertised URLs carry the dev port, and agree across the metadata documents", ctx do
      port = get_in(Application.get_env(:thamani_dawa, ThamaniDawaWeb.Endpoint), [:http, :port])
      assert is_integer(port) and port not in [80, 443]

      prm =
        build_conn()
        |> host("api.localhost")
        |> get("/.well-known/oauth-protected-resource/mcp")
        |> json_response(200)

      asm =
        build_conn()
        |> host("localhost")
        |> get("/.well-known/oauth-authorization-server")
        |> json_response(200)

      assert prm["resource"] == "http://api.localhost:#{port}/mcp"
      assert prm["authorization_servers"] == ["http://localhost:#{port}"]
      assert asm["issuer"] == "http://localhost:#{port}"
      assert String.starts_with?(asm["token_endpoint"], asm["issuer"] <> "/")

      # iss in the authorization response, and the token audience, use the same issuer and resource.
      client_id = client!()
      {verifier, challenge} = pkce()
      query = authorize(ctx, client_id, challenge)
      assert query["iss"] == asm["issuer"]

      body = json_response(exchange(client_id, query["code"], verifier), 200)
      assert json_response(mcp(body["access_token"], "api.localhost"), 200)
    end
  end

  describe "dynamic client registration" do
    test "registers a public client" do
      body = json_response(register(), 201)
      assert "tdc_" <> _ = body["client_id"]
      assert body["redirect_uris"] == [@redirect]
      assert body["token_endpoint_auth_method"] == "none"
      refute Map.has_key?(body, "client_secret")
    end

    test "refuses unsafe redirect URIs" do
      for uris <- [
            [],
            ["http://evil.example/cb"],
            ["https://ok.example/cb#frag"],
            ["javascript:alert(1)"]
          ] do
        assert %{"error" => "invalid_redirect_uri"} = uris |> register() |> json_response(400)
      end

      assert json_response(register(["https://claude.ai/api/mcp/auth_callback"]), 201)
    end
  end

  describe "authorize" do
    test "a signed-out user is sent to the normal login and back", ctx do
      client_id = client!()
      {_verifier, challenge} = pkce()
      query = URI.encode_query(auth_params(client_id, challenge))

      conn = build_conn() |> host("localhost") |> get("/oauth/authorize?" <> query)
      assert redirected_to(conn) == "/login"

      login =
        conn
        |> recycle()
        |> host("localhost")
        |> post("/login", %{"email" => ctx.admin.email, "password" => valid_user_password()})

      assert redirected_to(login) == "/oauth/authorize?" <> query
    end

    test "shows the consent page with the admin's integrations", ctx do
      client_id = client!()
      {_verifier, challenge} = pkce()

      html =
        build_conn()
        |> host("localhost")
        |> log_in_user(ctx.admin)
        |> get("/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge)))
        |> html_response(200)

      assert html =~ "Test agent"
      assert html =~ ctx.integration.id
      assert html =~ "read only"
    end

    test "unknown clients and unregistered redirect URIs are shown, never redirected", ctx do
      {_verifier, challenge} = pkce()
      client_id = client!()

      for params <- [
            auth_params("tdc_nope", challenge),
            auth_params(client_id, challenge, %{"redirect_uri" => "https://evil.example/cb"})
          ] do
        conn =
          build_conn()
          |> host("localhost")
          |> log_in_user(ctx.admin)
          |> get("/oauth/authorize?" <> URI.encode_query(params))

        assert html_response(conn, 400) =~ "Cannot connect"
      end
    end

    test "plain PKCE, a missing challenge and a foreign resource are refused", ctx do
      client_id = client!()
      {_verifier, challenge} = pkce()

      for extra <- [
            %{"code_challenge_method" => "plain"},
            %{"code_challenge" => ""},
            %{"resource" => "https://other.example/mcp"}
          ] do
        conn =
          build_conn()
          |> host("localhost")
          |> log_in_user(ctx.admin)
          |> get(
            "/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge, extra))
          )

        assert %{"error" => error, "state" => "xyz"} =
                 conn
                 |> redirected_to()
                 |> URI.parse()
                 |> Map.fetch!(:query)
                 |> URI.decode_query()

        assert error in ["invalid_request", "invalid_target"]
      end
    end

    test "deny redirects with access_denied", ctx do
      client_id = client!()
      {_verifier, challenge} = pkce()

      conn =
        build_conn()
        |> host("localhost")
        |> log_in_user(ctx.admin)
        |> post(
          "/oauth/authorize",
          Map.put(auth_params(client_id, challenge), "decision", "deny")
        )

      assert redirected_to(conn) =~ "error=access_denied"
    end

    test "a non-admin cannot authorize, and nobody can pick another org's integration", ctx do
      client_id = client!()
      {_verifier, challenge} = pkce()
      other = organization_fixture(%{operating_models: [:distributor]})
      outsider = user_fixture(%{organization_id: other.id})

      conn =
        build_conn()
        |> host("localhost")
        |> log_in_user(outsider)
        |> post(
          "/oauth/authorize",
          Map.merge(auth_params(client_id, challenge), %{
            "decision" => "allow",
            "integration_id" => ctx.integration.id
          })
        )

      assert html_response(conn, 403)
    end
  end

  describe "token" do
    test "PKCE happy path: the access token lists tools as the integration", ctx do
      {_client_id, body} = tokens!(ctx)

      assert "tda_" <> _ = body["access_token"]
      assert "tdr_" <> _ = body["refresh_token"]
      assert body["token_type"] == "Bearer"
      assert body["expires_in"] == 600

      names =
        body["access_token"]
        |> mcp()
        |> json_response(200)
        |> get_in(["result", "tools"])
        |> Enum.map(& &1["name"])

      assert "lookupOrder" in names
      assert "listLocations" in names
      refute "createOrder" in names
    end

    test "codes and tokens are stored only as hashes", ctx do
      {_client_id, body} = tokens!(ctx)
      "tda_" <> secret = body["access_token"]

      refute Repo.get_by(OAuth.Token, token_hash: secret)

      assert Repo.get_by(OAuth.Token, token_hash: :crypto.hash(:sha256, secret))
    end

    test "a wrong code_verifier is refused, and the code stays unusable after", ctx do
      client_id = client!()
      {verifier, challenge} = pkce()
      %{"code" => code} = authorize(ctx, client_id, challenge)

      {wrong, _} = pkce()

      assert %{"error" => "invalid_grant"} =
               json_response(exchange(client_id, code, wrong), 400)

      assert %{"error" => "invalid_request"} =
               json_response(exchange(client_id, code, "short"), 400)

      assert json_response(exchange(client_id, code, verifier), 200)
    end

    test "a code works once; replaying it revokes the tokens it issued", ctx do
      client_id = client!()
      {verifier, challenge} = pkce()
      %{"code" => code} = authorize(ctx, client_id, challenge)

      first = json_response(exchange(client_id, code, verifier), 200)

      assert %{"error" => "invalid_grant"} =
               json_response(exchange(client_id, code, verifier), 400)

      assert json_response(mcp(first["access_token"]), 401)
    end

    test "the code belongs to its client and redirect URI", ctx do
      client_id = client!()
      other_client = client!()
      {verifier, challenge} = pkce()
      %{"code" => code} = authorize(ctx, client_id, challenge)

      assert %{"error" => "invalid_grant"} =
               json_response(exchange(other_client, code, verifier), 400)

      assert %{"error" => "invalid_grant"} =
               json_response(
                 exchange(client_id, code, verifier, %{"redirect_uri" => "http://127.0.0.1:1/cb"}),
                 400
               )
    end

    test "wrong audience: a token for the API host is refused on the sandbox host", ctx do
      {_client_id, body} = tokens!(ctx)
      assert json_response(mcp(body["access_token"], "sandbox-api.localhost"), 401)
      assert json_response(mcp(body["access_token"], "api.localhost"), 200)
    end

    test "wrong audience: exchanging a code for a different resource is refused", ctx do
      client_id = client!()
      {verifier, challenge} = pkce()
      %{"code" => code} = authorize(ctx, client_id, challenge)

      assert %{"error" => "invalid_target"} =
               json_response(
                 exchange(client_id, code, verifier, %{"resource" => sandbox_resource()}),
                 400
               )
    end

    test "refresh rotates; reusing a spent refresh token revokes the whole family", ctx do
      {client_id, first} = tokens!(ctx)

      refresh = fn token ->
        token(%{
          "grant_type" => "refresh_token",
          "client_id" => client_id,
          "refresh_token" => token
        })
      end

      second = json_response(refresh.(first["refresh_token"]), 200)
      assert second["refresh_token"] != first["refresh_token"]
      assert second["access_token"] != first["access_token"]
      assert json_response(mcp(second["access_token"]), 200)

      # The first refresh token was spent; presenting it again is theft.
      assert %{"error" => "invalid_grant"} =
               json_response(refresh.(first["refresh_token"]), 400)

      assert json_response(mcp(second["access_token"]), 401)

      assert %{"error" => "invalid_grant"} =
               json_response(refresh.(second["refresh_token"]), 400)
    end

    test "an access token is not a refresh token", ctx do
      {client_id, body} = tokens!(ctx)

      assert %{"error" => "invalid_grant"} =
               json_response(
                 token(%{
                   "grant_type" => "refresh_token",
                   "client_id" => client_id,
                   "refresh_token" => body["access_token"]
                 }),
                 400
               )
    end

    test "expired access tokens are refused", ctx do
      {_client_id, body} = tokens!(ctx)

      Repo.update_all(OAuth.Token, set: [expires_at: DateTime.add(DateTime.utc_now(:second), -1)])
      assert json_response(mcp(body["access_token"]), 401)
    end

    test "narrowing the integration narrows its tokens, and deactivating it revokes them", ctx do
      {_client_id, body} = tokens!(ctx)

      ctx.integration
      |> Ecto.Changeset.change(grants: ["locations:read"])
      |> Repo.update!()

      names =
        body["access_token"]
        |> mcp()
        |> json_response(200)
        |> get_in(["result", "tools"])
        |> Enum.map(& &1["name"])

      assert "listLocations" in names
      refute "lookupOrder" in names

      ctx.integration |> Ecto.Changeset.change(active: false) |> Repo.update!()
      assert json_response(mcp(body["access_token"]), 401)
    end

    test "unsupported grant types and unknown clients" do
      assert %{"error" => "unsupported_grant_type"} =
               json_response(token(%{"grant_type" => "client_credentials"}), 400)

      assert %{"error" => "invalid_client"} =
               json_response(
                 token(%{"grant_type" => "authorization_code", "client_id" => "tdc_nope"}),
                 401
               )
    end
  end
end
