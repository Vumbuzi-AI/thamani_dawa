defmodule ThamaniDawaWeb.Plugs.HostGatewayTest do
  use ThamaniDawaWeb.ConnCase, async: false

  alias ThamaniDawaWeb.Hosts

  setup do
    original = Application.fetch_env!(:thamani_dawa, Hosts)

    Application.put_env(:thamani_dawa, Hosts,
      app: "localhost",
      docs: "docs.localhost",
      api: "api.localhost",
      sandbox_api: "sandbox-api.localhost",
      redirect_developers: false
    )

    on_exit(fn -> Application.put_env(:thamani_dawa, Hosts, original) end)
    :ok
  end

  defp request(host, method \\ :get, path) do
    build_conn() |> Map.put(:host, host) |> dispatch(@endpoint, method, path)
  end

  defp surface_url(surface, path \\ ""), do: Hosts.url(surface, path)

  @initialize ~s({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}})

  defp mcp_post(host, path \\ "/mcp") do
    build_conn()
    |> Map.put(:host, host)
    |> put_req_header("content-type", "application/json")
    |> dispatch(@endpoint, :post, path, @initialize)
  end

  defp enable_redirect do
    Application.put_env(
      :thamani_dawa,
      Hosts,
      Keyword.put(Application.fetch_env!(:thamani_dawa, Hosts), :redirect_developers, true)
    )
  end

  describe "surfaces" do
    test "every surface except the app has an allowed-pipelines entry" do
      gateway = ThamaniDawaWeb.Plugs.HostGateway

      for surface <- Hosts.surfaces() -- [:app] do
        assert [_ | _] = Map.get(gateway.allowed_pipelines(), surface),
               "surface #{inspect(surface)} has no entry in HostGateway.allowed_pipelines/0"
      end
    end

    test "the docs surface may reach the docs LiveViews' pipeline" do
      assert :docs_html in ThamaniDawaWeb.Plugs.HostGateway.allowed_pipelines().docs
    end
  end

  describe "docs host" do
    test "serves the docs home without a session or sign-in" do
      conn = request("docs.localhost", "/")
      html = html_response(conn, 200)

      assert html =~ "Build your integration with the Thamani Dawa Partner API"
      assert html =~ ~s(href="/openapi.yaml")
      assert conn.private[:td_surface] == :docs
    end

    test "the docs home names the API host as the base URL" do
      html = "docs.localhost" |> request("/") |> html_response(200)
      assert html =~ "api.localhost"
    end

    test "serves the OpenAPI document, listing the API host as its server" do
      conn = request("docs.localhost", "/openapi.yaml")
      body = response(conn, 200)

      assert conn |> get_resp_header("content-type") |> hd() =~ "application/yaml"
      assert body =~ "url: #{surface_url(:api, "/partner/v1")}"
      refute body =~ "url: #{surface_url(:docs)}"
    end

    test "HEAD on a docs route is allowed" do
      assert request("docs.localhost", :head, "/openapi.yaml").status == 200
    end

    test "does not serve the app, login or partner API" do
      for {method, path} <- [
            {:get, "/login"},
            {:get, "/privacy"},
            {:get, "/developers"},
            {:get, "/partner/v1/orders"},
            {:post, "/partner/v1/orders"}
          ] do
        conn = request("docs.localhost", method, path)
        assert conn.status == 404, "#{method} #{path}"
        body = response(conn, 404)

        if method == :get do
          # Unknown docs-host pages get the docs 404 page, never the app.
          assert body =~ ~s(id="docs-not-found"), "#{method} #{path}"
          refute body =~ ~s(name="user[password]"), "#{method} #{path}"
        else
          # Other methods never reach the router; the gateway answers plain text.
          assert body == "Not found", "#{method} #{path}"
        end
      end
    end

    test "does not parse the body of a request it rejects" do
      conn =
        build_conn()
        |> Map.put(:host, "docs.localhost")
        |> put_req_header("content-type", "application/json")
        |> dispatch(@endpoint, :post, "/partner/v1/imports", "{not json")

      assert conn.status == 404
    end

    test "serves the MCP endpoint at /mcp, and only at /mcp" do
      conn = mcp_post("docs.localhost")

      assert %{"result" => %{"serverInfo" => %{"name" => "thamani-dawa-docs"}}} =
               json_response(conn, 200)

      assert conn.private[:td_surface] == :docs

      # Reaches the MCP plug, which answers verbs it does not support with its own 405.
      assert request("docs.localhost", :get, "/mcp").status == 405
      assert request("docs.localhost", :options, "/mcp").status == 204

      # Nothing underneath it, and no other path, is an MCP endpoint.
      assert mcp_post("docs.localhost", "/mcp/extra").status == 404
      assert mcp_post("docs.localhost", "/mcp-other").status == 404
    end

    test "matches the host ignoring case" do
      conn = request("DOCS.LOCALHOST", "/")

      assert html_response(conn, 200) =~
               "Build your integration with the Thamani Dawa Partner API"

      assert conn.host == "docs.localhost"
    end
  end

  describe "API hosts" do
    for host <- ["api.localhost", "sandbox-api.localhost"] do
      test "#{host}: partner API routes reach the API (401 without a credential)" do
        conn = request(unquote(host), "/partner/v1/orders")

        assert conn |> json_response(401) |> get_in(["error", "code"]) == "unauthorized"
        assert conn.private[:td_surface] in [:api, :sandbox_api]
      end

      test "#{host}: app, login and docs routes are a 404 error envelope" do
        for path <- ["/", "/login", "/developers", "/developers/openapi.yaml", "/openapi.yaml"] do
          conn = request(unquote(host), path)
          assert conn |> json_response(404) |> get_in(["error", "code"]) == "not_found", path
        end
      end
    end

    for host <- ["api.localhost", "sandbox-api.localhost"] do
      test "#{host}: /mcp is the API MCP server, which asks for credentials" do
        conn = mcp_post(unquote(host))
        assert json_response(conn, 401)
        assert [challenge] = get_resp_header(conn, "www-authenticate")

        assert challenge =~
                 ~s(resource_metadata="#{surface_url(ThamaniDawaWeb.Hosts.surface(unquote(host)), "/.well-known/oauth-protected-resource/mcp")}")
      end
    end

    test "the two API hosts are told apart" do
      assert request("api.localhost", "/partner/v1/orders").private[:td_surface] == :api

      assert request("sandbox-api.localhost", "/partner/v1/orders").private[:td_surface] ==
               :sandbox_api
    end
  end

  describe "app host" do
    test "keeps serving the app, the existing developer page and the partner API" do
      conn = request("localhost", "/")
      assert conn.status == 302
      assert get_resp_header(conn, "location") == ["/login"]
      assert request("localhost", "/login").status == 200

      html = "localhost" |> request("/developers") |> html_response(200)
      assert html =~ ~s(href="/developers/openapi.yaml")

      conn = request("localhost", "/partner/v1/orders")
      assert conn |> json_response(401) |> get_in(["error", "code"]) == "unauthorized"
    end

    test "an unknown host is treated as the app host" do
      conn = request("some-platform-host.example", "/login")
      assert conn.status == 200
      assert conn.private[:td_surface] == :app
    end

    test "the docs host routes are not reachable on the app host" do
      assert request("localhost", "/openapi.yaml").status == 404
    end

    test "/mcp is not served on the app host, nor on an unknown host" do
      assert mcp_post("localhost").status == 404
      assert mcp_post("some-platform-host.example").status == 404
      assert request("localhost", :get, "/mcp").status == 404
    end
  end

  describe "/developers redirect" do
    test "is off by default" do
      assert request("localhost", "/developers").status == 200
      assert request("localhost", "/developers/openapi.yaml").status == 200
    end

    test "when enabled, /developers on the app host redirects to the docs host" do
      enable_redirect()

      conn = request("localhost", "/developers")
      assert conn.status == 301
      assert redirected_to(conn, 301) == surface_url(:docs, "/")

      conn = request("localhost", "/developers/openapi.yaml")
      assert conn.status == 301
      assert redirected_to(conn, 301) == surface_url(:docs, "/openapi.yaml")
    end

    test "when enabled, the docs host itself never redirects" do
      enable_redirect()
      assert request("docs.localhost", "/").status == 200
      assert request("docs.localhost", "/openapi.yaml").status == 200
    end
  end
end
