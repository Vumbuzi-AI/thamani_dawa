defmodule ThamaniDawaWeb.MCP.PlugTest do
  use ThamaniDawaWeb.ConnCase, async: false

  alias ThamaniDawaWeb.Hosts
  alias ThamaniDawaWeb.MCP.{Config, RateLimit}

  @tools ~w(explain_error generate_sample get_operation get_page get_schema list_operations search_docs)

  setup do
    hosts = Application.fetch_env!(:thamani_dawa, Hosts)
    mcp = Application.get_env(:thamani_dawa, ThamaniDawaWeb.MCP, [])

    Application.put_env(:thamani_dawa, Hosts,
      app: "localhost",
      docs: "docs.localhost",
      api: "api.localhost",
      sandbox_api: "sandbox-api.localhost",
      redirect_developers: false
    )

    Application.put_env(:thamani_dawa, ThamaniDawaWeb.MCP, rate_limit: 1_000)
    RateLimit.reset()

    on_exit(fn ->
      Application.put_env(:thamani_dawa, Hosts, hosts)
      Application.put_env(:thamani_dawa, ThamaniDawaWeb.MCP, mcp)
      RateLimit.reset()
    end)

    :ok
  end

  defp configure(settings) do
    current = Application.get_env(:thamani_dawa, ThamaniDawaWeb.MCP, [])
    Application.put_env(:thamani_dawa, ThamaniDawaWeb.MCP, Keyword.merge(current, settings))
  end

  defp conn_for(opts \\ []) do
    build_conn()
    |> Map.put(:host, Keyword.get(opts, :host, "docs.localhost"))
    |> Map.put(:remote_ip, Keyword.get(opts, :ip, {10, 1, 1, 1}))
    |> put_req_header("content-type", Keyword.get(opts, :content_type, "application/json"))
    |> then(fn conn ->
      Enum.reduce(Keyword.get(opts, :headers, []), conn, fn {k, v}, c ->
        put_req_header(c, k, v)
      end)
    end)
  end

  defp rpc(message, opts \\ []) do
    body = if is_binary(message), do: message, else: Jason.encode!(message)
    method = Keyword.get(opts, :method, :post)
    dispatch(conn_for(opts), @endpoint, method, "/mcp", body)
  end

  defp call_tool(name, arguments, opts \\ []) do
    message = %{
      "jsonrpc" => "2.0",
      "id" => 7,
      "method" => "tools/call",
      "params" => %{"name" => name, "arguments" => arguments}
    }

    rpc(message, opts)
  end

  defp request(method, params \\ %{}),
    do: %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params}

  describe "main-domain alias" do
    test "main host initializes the public docs server without credentials" do
      body =
        "initialize"
        |> request(%{"protocolVersion" => "2025-03-26"})
        |> rpc(host: "localhost")
        |> json_response(200)

      assert body["result"]["serverInfo"]["name"] == "thamani-dawa-docs"

      tools = "tools/list" |> request() |> rpc(host: "localhost") |> json_response(200)
      assert tools["result"]["tools"] |> Enum.map(& &1["name"]) |> Enum.sort() == @tools
    end

    test "main host retains protocol method and request validation" do
      assert rpc("", host: "localhost", method: :get).status == 405
      assert rpc("{bad json", host: "localhost").status == 400

      assert rpc(request("ping"),
               host: "localhost",
               headers: [{"origin", "https://evil.example"}]
             ).status == 403
    end
  end

  describe "protocol" do
    test "initialize negotiates the protocol version and advertises only tools" do
      for version <- ["2025-11-25", "2025-06-18", "2025-03-26"] do
        body =
          "initialize" |> request(%{"protocolVersion" => version}) |> rpc() |> json_response(200)

        assert %{"id" => 1, "result" => result} = body
        assert result["protocolVersion"] == version
        assert result["capabilities"] == %{"tools" => %{"listChanged" => false}}
        assert result["serverInfo"]["name"] == "thamani-dawa-docs"
      end

      body =
        "initialize"
        |> request(%{"protocolVersion" => "1999-01-01"})
        |> rpc()
        |> json_response(200)

      assert body["result"]["protocolVersion"] == "2025-11-25"
    end

    test "initialize without params is an invalid-params error" do
      body =
        %{"jsonrpc" => "2.0", "id" => 1, "method" => "initialize"} |> rpc() |> json_response(200)

      assert body["error"]["code"] == -32_602
    end

    test "notifications and client responses are accepted with no body" do
      conn = rpc(%{"jsonrpc" => "2.0", "method" => "notifications/initialized"})
      assert response(conn, 202) == ""

      conn = rpc(%{"jsonrpc" => "2.0", "id" => 3, "result" => %{}})
      assert response(conn, 202) == ""
    end

    test "ping answers an empty result" do
      assert %{"id" => 1, "result" => %{}} = "ping" |> request() |> rpc() |> json_response(200)
    end

    test "tools/list returns exactly the seven read-only docs tools" do
      %{"result" => %{"tools" => tools}} =
        "tools/list" |> request() |> rpc() |> json_response(200)

      assert tools |> Enum.map(& &1["name"]) |> Enum.sort() == @tools

      for tool <- tools do
        assert tool["inputSchema"]["type"] == "object"
        assert tool["annotations"]["readOnlyHint"] == true
        assert tool["annotations"]["openWorldHint"] == false
        assert is_binary(tool["description"]) and tool["description"] != ""
      end
    end

    test "tools/call returns text and structured content" do
      body = "search_docs" |> call_tool(%{"query" => "idempotency"}) |> json_response(200)
      result = body["result"]

      assert body["id"] == 7
      assert result["isError"] == false
      assert [%{"type" => "text", "text" => text}] = result["content"]
      assert text =~ "idempotency"
      assert [%{"slug" => "idempotency"} | _] = result["structuredContent"]["results"]
    end

    test "the response is plain JSON, with no session or cookie" do
      conn = "ping" |> request() |> rpc()
      assert conn |> get_resp_header("content-type") |> hd() =~ "application/json"
      assert get_resp_header(conn, "set-cookie") == []
      assert get_resp_header(conn, "mcp-session-id") == []
    end
  end

  describe "bad requests" do
    test "invalid JSON is a parse error" do
      conn = rpc("{not json")
      assert json_response(conn, 400)["error"]["code"] == -32_700
    end

    test "batches, non-requests and bad ids are invalid requests" do
      for message <- [
            [request("ping")],
            %{"hello" => "world"},
            %{"jsonrpc" => "1.0", "id" => 1, "method" => "ping"},
            %{"jsonrpc" => "2.0", "id" => %{"a" => 1}, "method" => "ping"},
            ~s("just a string")
          ] do
        conn = rpc(message)
        assert json_response(conn, 400)["error"]["code"] == -32_600, inspect(message)
      end
    end

    test "unknown method and unknown tool" do
      assert %{"error" => %{"code" => -32_601}} =
               "resources/list" |> request() |> rpc() |> json_response(200)

      assert %{"error" => %{"code" => -32_602, "message" => message}} =
               "drop_database" |> call_tool(%{}) |> json_response(200)

      assert message =~ "Unknown tool"
    end

    test "bad tool arguments are tool errors the model can read" do
      for {tool, args} <- [
            {"search_docs", %{}},
            {"search_docs", %{"query" => 5}},
            {"search_docs", %{"query" => "a", "limit" => 500}},
            {"get_page", %{"slug" => "nope"}},
            {"get_operation", %{"operation_id" => "dropTables"}},
            {"get_schema", %{"name" => "Nope"}},
            {"generate_sample", %{"operation_id" => "getOrder", "language" => "cobol"}},
            {"explain_error", %{"code" => "nope"}},
            {"explain_error", %{"status" => 99}}
          ] do
        result = tool |> call_tool(args) |> json_response(200) |> Map.fetch!("result")
        assert result["isError"] == true, "#{tool} #{inspect(args)}"
        assert [%{"type" => "text", "text" => text}] = result["content"]
        assert text != ""
      end
    end

    test "arguments must be an object" do
      message = %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/call",
        "params" => %{"name" => "get_page", "arguments" => "x"}
      }

      assert json_response(rpc(message), 200)["error"]["code"] == -32_602
    end

    test "only POST is supported, with no streams or sessions" do
      for method <- [:get, :delete, :put] do
        conn = rpc("", method: method)
        assert json_response(conn, 405)
        assert get_resp_header(conn, "allow") == ["POST, OPTIONS"]
      end
    end

    test "the body must be JSON" do
      conn = rpc("ping", content_type: "text/plain")
      assert json_response(conn, 415)["error"]["code"] == -32_600
    end

    test "MCP-Protocol-Version is validated when present" do
      ok = rpc(request("ping"), headers: [{"mcp-protocol-version", "2025-06-18"}])
      assert json_response(ok, 200)

      bad = rpc(request("ping"), headers: [{"mcp-protocol-version", "2024-01-01"}])
      assert json_response(bad, 400)["error"]["message"] =~ "Unsupported MCP-Protocol-Version"
    end
  end

  describe "origin validation" do
    test "requests without an Origin header pass (CLI and desktop clients)" do
      assert json_response(rpc(request("ping")), 200)
    end

    test "the app's own hosts are allowed and get CORS headers" do
      for origin <- [
            "https://docs.localhost",
            "http://docs.localhost:4002",
            "https://api.localhost",
            "http://localhost:4000"
          ] do
        conn = rpc(request("ping"), headers: [{"origin", origin}])
        assert json_response(conn, 200), origin
        assert get_resp_header(conn, "access-control-allow-origin") == [origin]
        assert get_resp_header(conn, "vary") == ["Origin"]
      end
    end

    test "other origins are refused before anything runs, without CORS headers" do
      for origin <- [
            "https://evil.example",
            "http://localhost.evil.example",
            "null",
            "not a url",
            "https://docs.localhost.evil.example"
          ] do
        conn = rpc(request("ping"), headers: [{"origin", origin}])
        assert json_response(conn, 403)["error"]["message"] =~ "origin", origin
        assert get_resp_header(conn, "access-control-allow-origin") == []
      end
    end

    test "TD_MCP_ALLOWED_ORIGINS adds exact origins" do
      configure(allowed_origins: ["https://claude.ai"])

      assert json_response(rpc(request("ping"), headers: [{"origin", "https://claude.ai"}]), 200)

      assert json_response(
               rpc(request("ping"), headers: [{"origin", "https://claude.ai.evil.example"}]),
               403
             )

      assert json_response(rpc(request("ping"), headers: [{"origin", "http://claude.ai"}]), 403)
    end

    test "preflight is answered for allowed origins and refused for others" do
      ok =
        rpc("",
          method: :options,
          headers: [
            {"origin", "https://docs.localhost"},
            {"access-control-request-method", "POST"}
          ]
        )

      assert response(ok, 204) == ""
      assert get_resp_header(ok, "access-control-allow-methods") == ["POST, OPTIONS"]
      assert [headers] = get_resp_header(ok, "access-control-allow-headers")
      assert headers =~ "mcp-protocol-version"

      refused = rpc("", method: :options, headers: [{"origin", "https://evil.example"}])
      assert json_response(refused, 403)
    end

    test "errors after the origin check still carry CORS headers, so browsers can read them" do
      conn = rpc("{nope", headers: [{"origin", "https://docs.localhost"}])
      assert json_response(conn, 400)
      assert get_resp_header(conn, "access-control-allow-origin") == ["https://docs.localhost"]
    end
  end

  describe "rate limit" do
    test "allows the limit, then answers 429 with Retry-After" do
      configure(rate_limit: 3)

      for _ <- 1..3, do: assert(json_response(rpc(request("ping")), 200))

      conn = rpc(request("ping"))
      assert json_response(conn, 429)["error"]["message"] =~ "Too many requests"
      assert [retry] = get_resp_header(conn, "retry-after")
      assert String.to_integer(retry) in 1..60
    end

    test "is per client IP" do
      configure(rate_limit: 1)

      assert json_response(rpc(request("ping"), ip: {10, 2, 2, 1}), 200)
      assert json_response(rpc(request("ping"), ip: {10, 2, 2, 1}), 429)
      assert json_response(rpc(request("ping"), ip: {10, 2, 2, 2}), 200)
    end

    test "a forged x-forwarded-for cannot dodge the limit by default" do
      configure(rate_limit: 1)

      assert json_response(rpc(request("ping"), headers: [{"x-forwarded-for", "1.1.1.1"}]), 200)
      assert json_response(rpc(request("ping"), headers: [{"x-forwarded-for", "2.2.2.2"}]), 429)
    end

    test "with trusted proxy hops, the address that many entries from the right is the client" do
      configure(rate_limit: 1, trusted_proxy_hops: 1)

      first = [{"x-forwarded-for", "9.9.9.9, 203.0.113.5"}]
      forged = [{"x-forwarded-for", "8.8.8.8, 203.0.113.5"}]
      other = [{"x-forwarded-for", "9.9.9.9, 203.0.113.6"}]

      assert json_response(rpc(request("ping"), headers: first), 200)
      assert json_response(rpc(request("ping"), headers: forged), 429)
      assert json_response(rpc(request("ping"), headers: other), 200)

      configure(trusted_proxy_hops: 2)

      assert ThamaniDawaWeb.MCP.Plug.client_ip(
               Plug.Conn.put_req_header(conn_for(), "x-forwarded-for", "9.9.9.9, 203.0.113.5")
             ) == "9.9.9.9"
    end

    test "falls back to the socket when the forwarded value is not an address" do
      configure(trusted_proxy_hops: 1)
      conn = Plug.Conn.put_req_header(conn_for(ip: {10, 3, 3, 3}), "x-forwarded-for", "garbage")
      assert ThamaniDawaWeb.MCP.Plug.client_ip(conn) == "10.3.3.3"
    end

    test "preflights do not use the budget" do
      configure(rate_limit: 1)
      headers = [{"origin", "https://docs.localhost"}]

      for _ <- 1..5, do: assert(response(rpc("", method: :options, headers: headers), 204))
      assert json_response(rpc(request("ping"), headers: headers), 200)
    end
  end

  describe "size caps" do
    test "a body over the limit is a 413" do
      padding = String.duplicate("a", Config.get(:max_body_bytes))

      conn =
        rpc(
          request("tools/call", %{"name" => "search_docs", "arguments" => %{"query" => padding}})
        )

      assert json_response(conn, 413)["error"]["message"] =~ "larger than"
    end

    test "a declared content-length over the limit is refused before reading" do
      declared = Integer.to_string(Config.get(:max_body_bytes) + 1)
      conn_with_length = conn_for(headers: [{"content-length", declared}])
      conn = dispatch(conn_with_length, @endpoint, :post, "/mcp", "{}")

      assert json_response(conn, 413)
    end

    test "a body at the limit is accepted" do
      base = Jason.encode!(request("ping"))
      padded = base <> String.duplicate(" ", Config.get(:max_body_bytes) - byte_size(base))
      assert json_response(rpc(padded), 200)
    end

    test "a tool query over 200 characters is rejected by the tool" do
      result =
        "search_docs"
        |> call_tool(%{"query" => String.duplicate("a", 201)})
        |> json_response(200)
        |> Map.fetch!("result")

      assert result["isError"] == true
      assert hd(result["content"])["text"] =~ "longer than 200"
    end

    test "a result over the cap is replaced by an error" do
      configure(max_result_bytes: 200)

      result =
        "get_page"
        |> call_tool(%{"slug" => "errors"})
        |> json_response(200)
        |> Map.fetch!("result")

      assert result["isError"] == true
      assert hd(result["content"])["text"] =~ "too large"
    end
  end
end
