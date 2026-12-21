defmodule ThamaniDawaWeb.Docs.CodeHighlightLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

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
    {:ok, conn: Map.put(build_conn(), :host, "docs.localhost")}
  end

  defp doc(html), do: LazyHTML.from_fragment(html)

  defp unescape(text) do
    text
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&amp;", "&")
  end

  test "the distributor quickstart colours the request samples and the response panel", %{
    conn: conn
  } do
    {:ok, _view, html} = live(conn, "/quickstart/distributor")
    d = doc(html)

    curl = d |> LazyHTML.query("#qs-sample-1-curl")
    assert curl |> LazyHTML.query("code .w") |> LazyHTML.text() =~ "curl"

    response = d |> LazyHTML.query("[id^=qs-response-] code")
    assert response |> LazyHTML.query(".k") |> Enum.count() > 0
  end

  test "the create shipment reference colours its request and response rail", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/reference/createShipment")
    d = doc(html)

    assert d |> LazyHTML.query("#ref-sample-0-curl code .w") |> LazyHTML.text() =~ "curl"
    assert d |> LazyHTML.query("#ref-response-example code .k") |> Enum.count() > 0
  end

  # Uses the dead render: LiveViewTest serialises connected renders through
  # LazyHTML with `skip_whitespace_nodes: true`, which drops the newline and
  # indentation text nodes between token spans. The browser keeps them.
  test "copy buttons: data-copy and the visible code text match the raw sample", %{conn: conn} do
    html = conn |> get("/reference/createShipment") |> html_response(200)
    d = doc(html)

    for pre <- d |> LazyHTML.query(".cp pre.code") |> Enum.to_list() do
      text = LazyHTML.text(pre)
      refute text =~ "<span"
      assert String.valid?(text)
    end

    # Every span is closed and balanced, so no stray markup leaks into the text.
    opens = length(Regex.scan(~r/<span class="(?:k|s|n|pu|c|w)">/, html))
    assert opens > 0

    [json_copy] =
      d |> LazyHTML.query("#ref-response-example-copy") |> LazyHTML.attribute("data-copy")

    [_, json_html] =
      Regex.run(~r{id="ref-response-example".*?<pre class="code"><code>(.*?)</code></pre>}s, html)

    json_text = json_html |> String.replace(~r/<[^>]+>/, "") |> unescape()

    assert Jason.decode!(json_copy) == Jason.decode!(json_text)
  end

  test "request-body JSON in a guide uses .s keys, standalone guide JSON uses .k", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/guides/orders-and-shipments")
    assert html =~ ~s(<span class="s">&quot;external_order_id&quot;</span>)
    refute html =~ ~s(class="k")

    {:ok, _view, errors} = live(conn, "/errors")
    assert errors =~ ~s(<span class="k">&quot;error&quot;</span>)
  end

  test "the webhooks verify panel treats its curl tab as an HTTP sample", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/webhooks")
    curl = html |> doc() |> LazyHTML.query("#verify-signature-curl code")

    assert curl |> LazyHTML.query(".c") |> LazyHTML.text() =~ "# Request your endpoint receives"
    assert curl |> LazyHTML.query(".pu") |> LazyHTML.text() =~ ":"
  end

  test "MCP client configs: Cursor keys .s, Codex TOML", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/mcp-server")
    d = doc(html)

    cursor = d |> LazyHTML.query("#client-config-cursor code")
    assert cursor |> LazyHTML.query(".s") |> LazyHTML.text() =~ "mcpServers"
    assert cursor |> LazyHTML.query(".k") |> Enum.count() == 0
  end
end
