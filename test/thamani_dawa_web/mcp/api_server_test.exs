defmodule ThamaniDawaWeb.MCP.ApiServerTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.{Gln, Partners}
  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawaWeb.Hosts
  alias ThamaniDawaWeb.MCP.{ApiTools, RateLimit}

  @grants ~w(orders:read orders:write shipments:read shipments:write shipments:dispatch jobs:read
             locations:read gs1:read events:read)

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
      Application.put_env(:thamani_dawa, :environment, :production)
      RateLimit.reset()
    end)

    org = organization_fixture(%{operating_models: [:distributor, :manufacturer]})
    site = site_fixture(%{organization_id: org.id, activities: [:distribution, :manufacturing]})

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: :distributor,
        namespace: "erp",
        site_ids: [site.id],
        grants: @grants
      })

    {:ok, token} = Partners.issue_credential(integration.id)
    {:ok, site: site, integration: integration, token: token}
  end

  defp rpc(token, method, params, host \\ "api.localhost") do
    build_conn()
    |> Map.put(:host, host)
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
    |> post("/mcp", Jason.encode!(%{jsonrpc: "2.0", id: 1, method: method, params: params}))
  end

  defp tool_names(token, host \\ "api.localhost") do
    token
    |> rpc("tools/list", %{}, host)
    |> json_response(200)
    |> get_in(["result", "tools"])
    |> Enum.map(& &1["name"])
    |> Enum.sort()
  end

  defp call_tool(token, name, arguments) do
    token
    |> rpc("tools/call", %{name: name, arguments: arguments})
    |> json_response(200)
    |> Map.fetch!("result")
  end

  describe "authentication" do
    test "no or a bad credential is a 401 with WWW-Authenticate pointing at the metadata" do
      conn =
        build_conn()
        |> Map.put(:host, "api.localhost")
        |> put_req_header("content-type", "application/json")
        |> post("/mcp", ~s({"jsonrpc":"2.0","id":1,"method":"ping"}))

      assert json_response(conn, 401)

      assert get_resp_header(conn, "www-authenticate") == [
               ~s(Bearer realm="thamani-dawa-mcp", resource_metadata="#{Hosts.url(:api, "/.well-known/oauth-protected-resource/mcp")}")
             ]

      assert json_response(rpc("tdp_nope", "ping", %{}), 401)
      assert json_response(rpc("some-oauth-looking-token", "ping", %{}), 401)
    end

    test "a revoked key is refused", ctx do
      [credential] = ThamaniDawa.Repo.preload(ctx.integration, :credentials).credentials
      {:ok, _} = Partners.revoke_credential(credential.id)
      assert json_response(rpc(ctx.token, "ping", %{}), 401)
    end

    test "initialize describes the integration", ctx do
      result =
        ctx.token |> rpc("initialize", %{protocolVersion: "2025-06-18"}) |> json_response(200)

      assert result["result"]["serverInfo"]["name"] == "thamani-dawa-api"
      assert result["result"]["instructions"] =~ "distributor"
      assert result["result"]["instructions"] =~ "read tools only"
    end
  end

  describe "tools/list" do
    test "is the live operations the role and grants allow, reads only by default", ctx do
      expected =
        :distributor
        |> Spec.for_grants(@grants)
        |> Enum.filter(&(&1.method == :get or &1.mcp_read?))
        |> Enum.map(& &1.id)
        |> Enum.sort()

      assert tool_names(ctx.token) == expected
      assert "lookupOrder" in expected
      refute "createOrder" in expected
      refute "listProducts" in expected
      refute Enum.any?(Spec.planned_operations(), &(&1.id in expected))
    end

    test "x-mcp-read POSTs are read tools: listed without the write opt-in, read-only hint",
         ctx do
      {:ok, integration} =
        Partners.create_integration(ctx.integration.organization_id, %{
          role: :distributor,
          namespace: "erp-reads",
          site_ids: [ctx.site.id],
          grants: @grants ++ ~w(stock:read)
        })

      refute integration.mcp_writes_enabled
      {:ok, token} = Partners.issue_credential(integration.id)

      tools =
        token |> rpc("tools/list", %{}) |> json_response(200) |> get_in(["result", "tools"])

      names = Enum.map(tools, & &1["name"])
      assert "resolveStock" in names
      assert "parseScan" in names
      refute "createOrder" in names

      for name <- ~w(resolveStock parseScan) do
        tool = Enum.find(tools, &(&1["name"] == name))
        assert tool["annotations"]["readOnlyHint"] == true
      end
    end

    test "write tools appear when mcp_writes_enabled is on; dispatchShipment only in a sandbox",
         ctx do
      {:ok, _} = Partners.set_mcp_writes(ctx.integration.id, true)

      names = tool_names(ctx.token)
      assert "createOrder" in names
      assert "cancelShipment" in names
      refute "dispatchShipment" in names
      refute "createWebhook" in names, "webhooks:manage is not granted"

      Application.put_env(:thamani_dawa, :environment, :sandbox)
      assert "dispatchShipment" in tool_names(ctx.token, "sandbox-api.localhost")
    end

    test "tools carry an object input schema with refs inlined and write hints", ctx do
      {:ok, _} = Partners.set_mcp_writes(ctx.integration.id, true)

      tools =
        ctx.token |> rpc("tools/list", %{}) |> json_response(200) |> get_in(["result", "tools"])

      create = Enum.find(tools, &(&1["name"] == "createOrder"))
      assert create["inputSchema"]["type"] == "object"
      assert "body" in create["inputSchema"]["required"]
      assert create["inputSchema"]["properties"]["idempotency_key"]
      refute create |> Jason.encode!() |> String.contains?("$ref")
      assert create["annotations"]["readOnlyHint"] == false

      get = Enum.find(tools, &(&1["name"] == "getOrder"))
      assert get["inputSchema"]["required"] == ["id"]
      assert get["annotations"]["readOnlyHint"] == true
    end
  end

  describe "tools/call" do
    test "reads go through the real pipeline", ctx do
      result = call_tool(ctx.token, "getMe", %{})
      assert result["isError"] == false
      assert result["structuredContent"]["status"] == 200
      assert result["structuredContent"]["body"]["data"]["integration_id"] == ctx.integration.id
      assert result["structuredContent"]["body"]["data"]["environment"] == "production"
    end

    test "API errors come back as tool errors", ctx do
      result = call_tool(ctx.token, "getOrder", %{"id" => Ecto.UUID.generate()})
      assert result["isError"] == true
      assert result["structuredContent"]["status"] == 404
    end

    test "bad arguments are tool errors", ctx do
      assert %{"isError" => true, "content" => [%{"text" => text}]} =
               call_tool(ctx.token, "getOrder", %{"nope" => 1})

      assert text =~ "Unknown arguments"
    end

    test "a tool the caller cannot see is unknown, even if the operation exists", ctx do
      body =
        ctx.token
        |> rpc("tools/call", %{name: "createOrder", arguments: %{}})
        |> json_response(200)

      assert body["error"]["message"] =~ "Unknown tool"

      body =
        ctx.token
        |> rpc("tools/call", %{name: "listProducts", arguments: %{}})
        |> json_response(200)

      assert body["error"]["message"] =~ "Unknown tool"
    end

    test "writes send a derived Idempotency-Key, so repeating a call replays the first result",
         ctx do
      {:ok, _} = Partners.set_mcp_writes(ctx.integration.id, true)

      order = %{
        "external_order_id" => "MCP-1",
        "ship_from_gln" => ctx.site.gln,
        "destination_gln" => Gln.generate!(),
        "lines" => [%{"gtin" => "00012345600012", "quantity" => 2}]
      }

      first = call_tool(ctx.token, "createOrder", %{"body" => order})
      assert first["structuredContent"]["status"] == 201
      assert first["structuredContent"]["location"] =~ "/partner/v1/orders/"

      again = call_tool(ctx.token, "createOrder", %{"body" => order})
      assert again["structuredContent"] == first["structuredContent"]

      changed =
        call_tool(ctx.token, "createOrder", %{
          "body" => %{order | "lines" => [%{"gtin" => "00012345600012", "quantity" => 3}]}
        })

      # A different body gets a different key, so the API sees a new request for the
      # same external order id and refuses it instead of silently replaying.
      assert changed["isError"] == true
      assert changed["structuredContent"]["status"] == 409
    end
  end

  describe "idempotency keys" do
    test "depend on the integration, tool and arguments, not key order" do
      {:ok, op} = Spec.operation("createOrder")
      context = %{integration: %{id: "a"}}

      k1 =
        ApiTools.idempotency_key(
          op,
          %{"body" => %{"a" => 1, "b" => [1, %{"x" => 2, "y" => 3}]}},
          context
        )

      k2 =
        ApiTools.idempotency_key(
          op,
          %{"body" => %{"b" => [1, %{"y" => 3, "x" => 2}], "a" => 1}},
          context
        )

      k3 = ApiTools.idempotency_key(op, %{"body" => %{"a" => 2}}, context)

      k4 =
        ApiTools.idempotency_key(
          op,
          %{"body" => %{"a" => 1, "b" => [1, %{"x" => 2, "y" => 3}]}},
          %{integration: %{id: "b"}}
        )

      assert k1 == k2
      assert k1 != k3
      assert k1 != k4
      assert String.starts_with?(k1, "mcp-") and byte_size(k1) <= 128
      assert ApiTools.idempotency_key(op, %{"idempotency_key" => "mine"}, context) == "mcp-mine"
    end
  end
end
