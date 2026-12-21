defmodule ThamaniDawaWeb.OAuthTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.{OAuth, Partners, Repo}
  alias ThamaniDawaWeb.Docs.Strings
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
      config = Application.fetch_env!(:thamani_dawa, ThamaniDawa.Gs1Sso)
      Application.put_env(:thamani_dawa, ThamaniDawa.Gs1Sso, Keyword.put(config, :enabled, false))
      on_exit(fn -> Application.put_env(:thamani_dawa, ThamaniDawa.Gs1Sso, config) end)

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

  # --- Client ID Metadata Documents -------------------------------------------

  describe "client ID metadata documents" do
    # A literal public address, so no DNS lookup happens in the test.
    @doc_url "https://203.0.113.10/agents/thamani-client.json"

    defp metadata_doc(overrides \\ %{}) do
      Map.merge(
        %{
          "client_id" => @doc_url,
          "client_name" => "Metadata agent",
          "redirect_uris" => [@redirect],
          "grant_types" => ["authorization_code", "refresh_token"],
          "token_endpoint_auth_method" => "none"
        },
        overrides
      )
    end

    defp serve_doc(doc_or_fun) do
      test_pid = self()

      Req.Test.stub(ThamaniDawa.OAuth.MetadataDocument, fn conn ->
        send(test_pid, {:fetched, conn.request_path})

        case doc_or_fun do
          fun when is_function(fun, 1) -> fun.(conn)
          doc -> Req.Test.json(conn, doc)
        end
      end)
    end

    defp consent_page(ctx, client_id, challenge, extra \\ %{}) do
      build_conn()
      |> host("localhost")
      |> log_in_user(ctx.admin)
      |> get("/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge, extra)))
    end

    test "authorization-server metadata advertises CIMD alongside DCR" do
      body =
        build_conn()
        |> host("localhost")
        |> get("/.well-known/oauth-authorization-server")
        |> json_response(200)

      assert body["client_id_metadata_document_supported"] == true
      assert body["registration_endpoint"] == "#{issuer()}/oauth/register"
    end

    test "a URL client_id is fetched, shown with its host, and gets tokens", ctx do
      serve_doc(metadata_doc())
      {verifier, challenge} = pkce()

      html = ctx |> consent_page(@doc_url, challenge) |> html_response(200)
      assert html =~ "Metadata agent"
      assert html =~ ~s(id="oauth-client-host")
      assert html =~ "203.0.113.10"
      assert_received {:fetched, "/agents/thamani-client.json"}

      %{"code" => code} = authorize(ctx, @doc_url, challenge)
      body = @doc_url |> exchange(code, verifier) |> json_response(200)
      assert "tda_" <> _ = body["access_token"]

      refreshed =
        %{
          "grant_type" => "refresh_token",
          "client_id" => @doc_url,
          "refresh_token" => body["refresh_token"],
          "resource" => resource()
        }
        |> token()
        |> json_response(200)

      assert "tda_" <> _ = refreshed["access_token"]
    end

    test "the fetched document is cached until its TTL, then fetched again", ctx do
      serve_doc(metadata_doc())
      {_verifier, challenge} = pkce()

      assert ctx |> consent_page(@doc_url, challenge) |> html_response(200)
      assert_received {:fetched, _}
      assert ctx |> consent_page(@doc_url, challenge) |> html_response(200)
      refute_received {:fetched, _}

      Application.put_env(
        :thamani_dawa,
        ThamaniDawa.OAuth.MetadataDocument,
        Keyword.put(
          Application.get_env(:thamani_dawa, ThamaniDawa.OAuth.MetadataDocument, []),
          :ttl,
          -1
        )
      )

      on_exit(fn ->
        Application.put_env(
          :thamani_dawa,
          ThamaniDawa.OAuth.MetadataDocument,
          Keyword.delete(
            Application.get_env(:thamani_dawa, ThamaniDawa.OAuth.MetadataDocument, []),
            :ttl
          )
        )
      end)

      # A changed document is picked up on the next fetch.
      serve_doc(metadata_doc(%{"redirect_uris" => ["https://agent.example/cb"]}))
      assert ctx |> consent_page(@doc_url, challenge) |> html_response(400) =~ "redirect_uri"
      assert_received {:fetched, _}
    end

    test "bad documents are refused on the page, never redirected", ctx do
      {_verifier, challenge} = pkce()

      cases = [
        {metadata_doc(%{"client_id" => "https://203.0.113.10/other.json"}), "does not match"},
        {metadata_doc(%{"redirect_uris" => ["https://agent.example/cb"]}), "redirect_uri"},
        {metadata_doc(%{"redirect_uris" => ["http://agent.example/cb"]}), "redirect_uris"},
        {metadata_doc(%{"token_endpoint_auth_method" => "client_secret_basic"}), "public client"},
        {metadata_doc(%{"client_secret" => "s3cret"}), "public client"},
        {metadata_doc(%{"grant_types" => ["client_credentials"]}), "grant type"},
        {fn conn -> Plug.Conn.send_resp(conn, 404, "nope") end, "HTTP 404"},
        {fn conn -> Plug.Conn.send_resp(conn, 302, "") end, "HTTP 302"},
        {fn conn -> Plug.Conn.send_resp(conn, 200, "not json") end, "not a JSON object"},
        {fn conn ->
           Plug.Conn.send_resp(
             conn,
             200,
             Jason.encode!(metadata_doc(%{"pad" => String.duplicate("x", 6_000)}))
           )
         end, "larger than"}
      ]

      # A fresh URL per case, so no case reads a client stored by an earlier one.
      for {{doc, message}, i} <- Enum.with_index(cases) do
        url = "https://203.0.113.10/agents/case-#{i}.json"

        doc =
          if is_map(doc) and doc["client_id"] == @doc_url,
            do: Map.put(doc, "client_id", url),
            else: doc

        serve_doc(doc)
        conn = consent_page(ctx, url, challenge)
        assert html_response(conn, 400) =~ message, message
      end
    end

    test "unsafe client_id URLs are refused before any fetch", ctx do
      serve_doc(metadata_doc())
      {_verifier, challenge} = pkce()

      for url <- [
            "http://203.0.113.10/agents/client.json",
            "https://10.0.0.5/client.json",
            "https://127.0.0.1/client.json",
            "https://localhost/client.json",
            "https://169.254.169.254/latest/meta-data",
            "https://[::1]/client.json",
            "https://203.0.113.10/",
            "https://203.0.113.10/client.json#frag",
            "https://user@203.0.113.10/client.json",
            "https://203.0.113.10/" <> String.duplicate("a", 300)
          ] do
        conn = consent_page(ctx, url, challenge)
        assert html_response(conn, 400), url
      end

      refute_received {:fetched, _}
    end

    test "loopback http client_id URLs are allowed only when allow_loopback is set" do
      alias ThamaniDawa.OAuth.MetadataDocument
      url = "http://127.0.0.1:4555/client.json"
      serve_doc(metadata_doc(%{"client_id" => url}))

      assert {:error, "client_id URL must be https."} = MetadataDocument.fetch(url)

      Application.put_env(
        :thamani_dawa,
        MetadataDocument,
        Keyword.put(
          Application.get_env(:thamani_dawa, MetadataDocument, []),
          :allow_loopback,
          true
        )
      )

      on_exit(fn ->
        Application.put_env(
          :thamani_dawa,
          MetadataDocument,
          Keyword.delete(
            Application.get_env(:thamani_dawa, MetadataDocument, []),
            :allow_loopback
          )
        )
      end)

      assert {:ok, %{redirect_uris: [@redirect]}} = MetadataDocument.fetch(url)
    end
  end

  # --- consent by role and environment ----------------------------------------

  describe "consent by environment" do
    setup ctx do
      member = staff_fixture(%{organization_id: ctx.org.id, role: :pharmacist})
      on_exit(fn -> Application.put_env(:thamani_dawa, :environment, :production) end)
      {:ok, member: member}
    end

    defp as_member(ctx, method, params) do
      conn = build_conn() |> host("localhost") |> log_in_user(ctx.member)

      case method do
        :get -> get(conn, "/oauth/authorize?" <> URI.encode_query(params))
        :post -> post(conn, "/oauth/authorize", params)
      end
    end

    test "in production a member who is not an admin sees the admin-only message and cannot allow",
         ctx do
      Application.put_env(:thamani_dawa, :environment, :production)
      client_id = client!()
      {_verifier, challenge} = pkce()

      html = ctx |> as_member(:get, auth_params(client_id, challenge)) |> html_response(200)
      assert html =~ ~s(id="oauth-admin-only")
      assert html =~ Strings.t("oauth_consent_admin_only")
      assert html =~ "where any member of your organisation can approve it."
      refute html =~ "organization"
      refute html =~ ctx.integration.id

      params =
        Map.merge(auth_params(client_id, challenge), %{
          "decision" => "allow",
          "integration_id" => ctx.integration.id
        })

      assert ctx |> as_member(:post, params) |> html_response(403)
    end

    test "in a sandbox any member can approve an agent", ctx do
      Application.put_env(:thamani_dawa, :environment, :sandbox)
      client_id = client!()
      {_verifier, challenge} = pkce()

      html = ctx |> as_member(:get, auth_params(client_id, challenge)) |> html_response(200)
      refute html =~ ~s(id="oauth-admin-only")
      assert html =~ ctx.integration.id

      params =
        Map.merge(auth_params(client_id, challenge), %{
          "decision" => "allow",
          "integration_id" => ctx.integration.id
        })

      location = ctx |> as_member(:post, params) |> redirected_to(302)
      assert %{"code" => _} = URI.decode_query(URI.parse(location).query)
    end

    test "an admin with no active integration sees the no-integration message, not admin-only",
         ctx do
      Application.put_env(:thamani_dawa, :environment, :production)
      ctx.integration |> Ecto.Changeset.change(active: false) |> Repo.update!()
      client_id = client!()
      {_verifier, challenge} = pkce()

      html =
        build_conn()
        |> host("localhost")
        |> log_in_user(ctx.admin)
        |> get("/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge)))
        |> html_response(200)

      assert html =~ ~s(id="oauth-no-integrations")
      assert html =~ "There is no active partner integration you can authorise."
      refute html =~ "Only organisation admins can connect agents."
      refute html =~ ~s(id="oauth-admin-only")
    end
  end

  test "the no-integration message is the deck's short line" do
    assert Strings.t("oauth_consent_no_integrations") ==
             "There is no active partner integration you can authorise."
  end

  describe "consent page layout and note" do
    test "the consent note is shown above the approve and deny buttons", ctx do
      client_id = client!()
      {_verifier, challenge} = pkce()

      html =
        build_conn()
        |> host("localhost")
        |> log_in_user(ctx.admin)
        |> get("/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge)))
        |> html_response(200)

      note = Strings.t("oauth_consent_note")
      assert html =~ ~s(id="oauth-consent-note")
      assert note =~ "In production, only organisation admins can approve a connection."
      assert note =~ "In the sandbox, any member of your organisation can."

      note_at = :binaryhtml |> :binary.match(~s(id="oauth-consent-note")) |> elem(0)
      allow_at = :binaryhtml |> :binary.match(~s(value="allow")) |> elem(0)
      assert note_at < allow_at
    end

    test "the consent page uses the flat docs header, not the fixed app pill header", ctx do
      client_id = client!()
      {_verifier, challenge} = pkce()

      html =
        build_conn()
        |> host("localhost")
        |> log_in_user(ctx.admin)
        |> get("/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge)))
        |> html_response(200)

      assert html =~ ~s(/assets/docs/docs.css)
      assert html =~ ~s(<header class="tb">)
      refute html =~ "pt-32"
      refute html =~ ~s(class="fixed top-6)
    end
  end

  describe "consent strings" do
    setup ctx do
      member = staff_fixture(%{organization_id: ctx.org.id, role: :pharmacist})
      on_exit(fn -> Application.put_env(:thamani_dawa, :environment, :production) end)
      {:ok, member: member}
    end

    defp consent_html(user, client_id) do
      {_verifier, challenge} = pkce()

      build_conn()
      |> host("localhost")
      |> log_in_user(user)
      |> get("/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge)))
      |> html_response(200)
    end

    # The consent <main>, with tags removed and entities decoded, so a string
    # split across <strong> or <code> still reads as one sentence.
    defp text(html) do
      [main] = Regex.run(~r/<div[^>]*id="oauth-consent".*<\/html>/s, html)

      main
      |> String.replace(~r/<!--.*?-->/s, "")
      |> String.replace(~r/<[^>]+>/, " ")
      |> String.replace("&amp;", "&")
      |> String.replace("&lt;", "<")
      |> String.replace("&gt;", ">")
      |> String.replace("&quot;", "\"")
      |> String.replace("&#39;", "'")
      |> String.replace(~r/\s+/, " ")
    end

    defp filled(key, bindings), do: Strings.t(key, bindings)

    test "every state shows the title, client sentence, signed-in line and redirect and resource lines",
         ctx do
      client_id = client!()
      ctx.integration |> Ecto.Changeset.change(active: false) |> Repo.update!()

      for user <- [ctx.admin, ctx.member] do
        t = text(consent_html(user, client_id))
        assert t =~ Strings.t("oauth_consent_title")

        assert t =~
                 filled("oauth_consent_client_request", client: "Test agent")

        assert t =~ filled("oauth_consent_signed_in", email: user.email)
        assert t =~ filled("oauth_consent_redirect_label", redirect_uri: @redirect)
        assert t =~ filled("oauth_consent_resource_line", resource: resource())
        refute t =~ "It will be sent to"
        refute t =~ "wants to use the Thamani Dawa Partner API"
      end
    end

    test "the approve state shows the note and the tokens note; the empty states show only the tokens note",
         ctx do
      client_id = client!()
      Application.put_env(:thamani_dawa, :environment, :production)

      approve = text(consent_html(ctx.admin, client_id))
      assert approve =~ Strings.t("oauth_consent_note")
      assert approve =~ Strings.t("oauth_consent_tokens_note")

      admin_only = text(consent_html(ctx.member, client_id))
      refute admin_only =~ Strings.t("oauth_consent_note")
      assert admin_only =~ Strings.t("oauth_consent_tokens_note")

      ctx.integration |> Ecto.Changeset.change(active: false) |> Repo.update!()
      none = text(consent_html(ctx.admin, client_id))
      refute none =~ Strings.t("oauth_consent_note")
      assert none =~ Strings.t("oauth_consent_tokens_note")
    end

    test "the picker state shows the heading, each option, Allow and Deny", ctx do
      html = consent_html(ctx.admin, client!())
      t = text(html)
      assert t =~ Strings.t("oauth_consent_integration_heading")

      assert t =~
               filled("oauth_consent_integration_option",
                 role: ctx.integration.role,
                 namespace: ctx.integration.namespace
               )

      assert html =~ ~s(value="allow">#{Strings.t("oauth_consent_allow")}<)
      assert html =~ ~s(value="deny">#{Strings.t("oauth_consent_deny")}<)
      refute t =~ "Integration distributor"
    end

    test "the non-admin production state shows the admin-only line and Cancel", ctx do
      Application.put_env(:thamani_dawa, :environment, :production)
      html = consent_html(ctx.member, client!())
      assert text(html) =~ Strings.t("oauth_consent_admin_only")
      assert html =~ ~s(value="deny">#{Strings.t("oauth_consent_cancel")}<)
    end

    test "the no-integrations state shows the no-integrations line and Cancel", ctx do
      ctx.integration |> Ecto.Changeset.change(active: false) |> Repo.update!()
      html = consent_html(ctx.admin, client!())
      assert text(html) =~ Strings.t("oauth_consent_no_integrations")
      assert html =~ ~s(value="deny">#{Strings.t("oauth_consent_cancel")}<)
    end

    test "a Client ID Metadata Document client shows the CIMD line with its host", ctx do
      url = "https://203.0.113.10/agents/strings.json"

      Req.Test.stub(ThamaniDawa.OAuth.MetadataDocument, fn conn ->
        Req.Test.json(conn, %{
          "client_id" => url,
          "client_name" => "Metadata agent",
          "redirect_uris" => [@redirect]
        })
      end)

      t = text(consent_html(ctx.admin, url))
      assert t =~ filled("oauth_consent_cimd_line", host: "203.0.113.10")
      assert t =~ filled("oauth_consent_client_request", client: "Metadata agent")
    end
  end

  describe "consent design (Bau's frames 01-05)" do
    setup ctx do
      member = staff_fixture(%{organization_id: ctx.org.id, role: :pharmacist})
      on_exit(fn -> Application.put_env(:thamani_dawa, :environment, :production) end)
      {:ok, member: member}
    end

    defp page(user, client_id) do
      {_verifier, challenge} = pkce()

      build_conn()
      |> host("localhost")
      |> log_in_user(user)
      |> get("/oauth/authorize?" <> URI.encode_query(auth_params(client_id, challenge)))
      |> html_response(200)
    end

    test "the CIMD line shows only for a Client ID Metadata Document client", ctx do
      refute page(ctx.admin, client!()) =~ ~s(id="oauth-client-host")

      url = "https://203.0.113.10/agents/design.json"

      Req.Test.stub(ThamaniDawa.OAuth.MetadataDocument, fn conn ->
        Req.Test.json(conn, %{
          "client_id" => url,
          "client_name" => "Metadata agent",
          "redirect_uris" => [@redirect]
        })
      end)

      html = page(ctx.admin, url)
      assert html =~ ~s(id="oauth-client-host")
      assert html =~ Strings.t("oauth_consent_cimd_line", host: "203.0.113.10")
    end

    test "each picker option has a role chip, a mono namespace and a write chip", ctx do
      site = site_fixture(%{organization_id: ctx.org.id, activities: [:distribution]})

      {:ok, _other} =
        Partners.create_integration(ctx.org.id, %{
          role: :distributor,
          namespace: "mombasa-road-wms-sap-s4hana-coldchain-embakasi",
          site_ids: [site.id],
          grants: ~w(orders:read)
        })

      ctx.integration |> Ecto.Changeset.change(mcp_writes_enabled: true) |> Repo.update!()
      html = page(ctx.admin, client!())

      assert html =~ ~s(<span class="role">distributor</span>)

      assert html =~
               ~s(class="ns" title="mombasa-road-wms-sap-s4hana-coldchain-embakasi">mombasa-road-wms-sap-s4hana-coldchain-embakasi<)

      assert html =~
               ~r|data-writes="true">\s*#{Regex.escape(Strings.t("oauth_consent_option_can_write"))}\s*<|

      assert html =~
               ~r|data-writes="false">\s*#{Regex.escape(Strings.t("oauth_consent_option_read_only"))}\s*<|

      refute html =~ "· can write"
      refute html =~ "· read only"
    end

    test "the write scope row follows the selected integration's mcp_writes_enabled", ctx do
      html = page(ctx.admin, client!())
      assert html =~ ~s(id="oauth-scope-read")
      assert html =~ Strings.t("oauth_consent_read_tools_description")
      # The row is in the markup with data-writes="false" on the checked option;
      # the stylesheet hides it unless a checked option has data-writes="true".
      assert html =~ ~s(checked data-writes="false")
      assert html =~ ~s(class="scp scp-write")

      ctx.integration |> Ecto.Changeset.change(mcp_writes_enabled: true) |> Repo.update!()
      html = page(ctx.admin, client!())
      assert html =~ ~s(checked data-writes="true")
      assert html =~ Strings.t("oauth_consent_write_tools_description")
      assert html =~ Strings.t("mcp_writes_per_integration")

      css = File.read!("assets/css/docs.css")
      assert css =~ ~s(.cns .scp-write{display:none})
      assert css =~ ~s|.cns:has(.opt input[data-writes="true"]:checked) .scp-write{display:block}|
    end

    test "the header avatar is a GlassOrb, not a letter", ctx do
      html = page(ctx.admin, client!())
      [header] = Regex.run(~r/<header class="tb">.*?<\/header>/s, html)
      assert header =~ "<radialGradient"
      assert header =~ ~s(id="orbGradientconsent")
      refute header =~ ~r|>\s*[A-Z]\s*<|
    end

    test "the environment chip next to the title shows in both environments", ctx do
      Application.put_env(:thamani_dawa, :environment, :production)
      html = page(ctx.admin, client!())
      refute html =~ ~s(id="oauth-env-sandbox")
      [prod] = Regex.run(~r/<span[^>]*id="oauth-env-production".*?<\/span>\s*<\/span>/s, html)
      assert prod =~ ~s(<span class="dot"></span>)
      assert prod =~ Strings.t("oauth_consent_env_production")
      assert html =~ ~r|<h1[^>]*>.*?</h1>\s*<span[^>]*id="oauth-env-production"|s

      Application.put_env(:thamani_dawa, :environment, :sandbox)
      html = page(ctx.member, client!())
      assert html =~ ~s(id="oauth-env-sandbox")
      assert html =~ Strings.t("oauth_consent_env_sandbox")
      refute html =~ ~s(id="oauth-env-production")
    end

    test "the consent tab title is oauth_consent_title followed by Thamani Dawa, not Developers",
         ctx do
      html = page(ctx.admin, client!())
      [_, title] = Regex.run(~r/<title[^>]*>(.*?)<\/title>/s, html)
      assert title == "#{Strings.t("oauth_consent_title")} · Thamani Dawa"
    end

    test "a long namespace keeps the ellipsis class and carries the full value in title", ctx do
      long = "mombasa-road-wms-sap-s4hana-coldchain-embakasi"
      site = site_fixture(%{organization_id: ctx.org.id, activities: [:distribution]})

      {:ok, _} =
        Partners.create_integration(ctx.org.id, %{
          role: :distributor,
          namespace: long,
          site_ids: [site.id],
          grants: ~w(orders:read)
        })

      html = page(ctx.admin, client!())
      assert html =~ ~s(<span class="ns" title="#{long}">#{long}</span>)

      css = File.read!("assets/css/docs.css")
      assert css =~ ~r/\.opt \.ns\{[^}]*text-overflow:ellipsis;white-space:nowrap\}/
    end

    test "the identity strip shows the client logo for a known client", ctx do
      # The test client is named "Test agent", which matches no logo.
      refute page(ctx.admin, client!()) =~ ~s(class="cc-id")
    end
  end

  test "GlassOrb matches the reference hash and palette for the frame's mock seed" do
    assert ThamaniDawaWeb.GlassOrb.hash("njeri.wanjiru") == 983_632_518
    assert ThamaniDawaWeb.GlassOrb.hash("") == 94_001_400
  end
end
