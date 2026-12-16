defmodule ThamaniDawaWeb.Docs.HomeLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ThamaniDawa.PartnerDocs.Groups
  alias ThamaniDawaWeb.Docs.Strings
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

  defp bare(surface, path), do: surface |> Hosts.url(path) |> String.replace(~r{^https?://}, "")

  test "renders the hero, hosts and OG meta without signing in", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/")

    assert html =~ "Build your integration with the Thamani Dawa Partner API"
    assert html =~ bare(:api, "/partner/v1")
    assert html =~ bare(:sandbox_api, "/partner/v1")
    refute html =~ bare(:docs, "/mcp")
    assert html =~ ~s(property="og:image" content="#{Hosts.url(:docs, "/images/og/og-docs.png")}")
    assert html =~ ~s(name="twitter:card" content="summary_large_image")
    assert html =~ "Connect your ERP to Thamani Dawa"
  end

  test "shows all seven groups with one operation total each, planned included, and the OpenAPI card",
       %{conn: conn} do
    {:ok, view, html} = live(conn, "/")

    for group <- Groups.all() do
      assert html =~ group.title
    end

    counts =
      view
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query(".cards .icard .ops")
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

    assert counts == [
             "7 operations",
             "10 operations",
             "9 operations",
             "6 operations",
             "8 operations",
             "2 operations",
             "7 operations"
           ]

    assert Enum.map(Groups.all(), &length(&1.operations)) == [7, 10, 9, 6, 8, 2, 7]
    assert Enum.sum_by(Groups.all(), &length(&1.operations)) == 49

    refute html =~ "live ·"
    refute html =~ ~r/\d+ live/
    assert html =~ ~s(href="/openapi.yaml")
  end

  test "each API card has its count once, then a Read the guide call to action", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/")

    doc = LazyHTML.from_document(html)
    cards = LazyHTML.query(doc, "a.icard")
    assert Enum.count(cards) == 7

    for card <- cards do
      assert card |> LazyHTML.query(".ops") |> Enum.count() == 1

      assert card |> LazyHTML.query(".cta") |> LazyHTML.text() |> String.trim() ==
               "Read the guide"

      assert card |> LazyHTML.query(".cta svg") |> Enum.count() == 1
      assert card |> LazyHTML.query(".num") |> Enum.count() == 0

      html = LazyHTML.to_html(card)

      positions =
        for c <- [~s(class="cell-t"), ~s(class="p cell-p"), ~s(class="ops"), ~s(class="cta")],
            do: elem(:binary.match(html, c), 0)

      assert positions == Enum.sort(positions)
    end
  end

  test "the work sequence cards have no numbers, and the arrow sits in the title row",
       %{conn: conn} do
    {:ok, _view, html} = live(conn, "/")
    doc = LazyHTML.from_document(html)

    assert doc |> LazyHTML.query("#seq-manufacturer .num") |> Enum.count() == 0
    assert doc |> LazyHTML.query("#seq-manufacturer .cell-top") |> Enum.count() == 0
    assert doc |> LazyHTML.query("#seq-manufacturer h3.cell-h .cell-arrow") |> Enum.count() == 4
  end

  test "the footer has no llms.txt line", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/")
    doc = LazyHTML.from_document(html)
    refute doc |> LazyHTML.query(".ft-b") |> LazyHTML.text() =~ "llms.txt"
  end

  test "docs home has no mono eyebrow labels", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/")

    refute html =~ ~s(class="eyebrow")
    refute html =~ "Get started · 01 to 04"
    refute html =~ "groups · 40 live"
  end

  test "the work sequence has a panel per role with operation chips", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    assert has_element?(view, "#seq-manufacturer")
    assert has_element?(view, "#seq-distributor")
    assert has_element?(view, "#seq-manufacturer .chip-op", "/gs1/parse")
    assert has_element?(view, "#seq-distributor .chip-op", "/receipts/incoming")
    refute view |> element("#seq-distributor") |> render() =~ "look up products"
  end

  test "hides AI and MCP discovery", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    refute has_element?(view, "#mcp-title")
    refute has_element?(view, ".btn-client")
    refute has_element?(view, "a[href='/mcp-server']")
    refute has_element?(view, "a[href='/llms.txt']")
    refute has_element?(view, ".ck-mcp")
  end

  test "site chrome links to the homepage, compliance and signup", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    assert has_element?(view, "#docs-site-header .wm[href='#{Hosts.url(:app, "/")}'] img")
    assert has_element?(view, "#docs-site-header a[href='#{Hosts.url(:app, "/#compliance")}']")
    assert has_element?(view, "#docs-signup[href='#{Hosts.url(:app, "/signup")}']")
    assert has_element?(view, "#docs-site-footer .wm img")
    assert has_element?(view, "#docs-site-footer a[href='#{Hosts.url(:app, "/privacy")}']")
    assert has_element?(view, "#docs-site-footer a[href='#{Hosts.url(:app, "/terms")}']")
  end

  test "search shows its initial state, results, filters and the empty state", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    assert render(view) =~ "Type to search the guides and the API reference."

    html = view |> element("#docs-search-form") |> render_change(%{"q" => "shipment"})
    assert html =~ "Cancel a"
    # Matched and unmatched parts of a title touch: no whitespace between them.
    assert html =~ ~r{<b[^>]*>shipment</b><span[^>]*>s</span>}
    assert html =~ "shipment.dispatched"

    view |> element(~s(#docs-search-dialog button[phx-value-filter="pages"])) |> render_click()
    refute render(view) =~ "shipment.dispatched"
  end

  test "Tab cycles the filter All, Pages, API", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")
    view |> element("#docs-search-form") |> render_change(%{"q" => "shipment"})

    tab = fn -> view |> with_target("#docs-search-dialog") |> render_hook("next_filter", %{}) end

    assert tab.() =~
             ~s(aria-checked="true" class="on" phx-click="filter" phx-value-filter="pages")

    tab.()
    html = view |> element("#docs-search-results") |> render()
    assert html =~ "shipment.dispatched"
    refute html =~ "Orders and shipments"
    tab.()
    assert has_element?(view, "#docs-search-results a")
    refute has_element?(view, "#docs-search-results a[href^='/mcp-server']")
  end

  test "an unmatched query shows the no-results state and Clear resets it", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    html = view |> element("#docs-search-form") |> render_change(%{"q" => "zzqxjw"})
    assert html =~ ~s(No results for &quot;zzqxjw&quot;)

    html = view |> element("#docs-search-dialog button", "Clear search") |> render_click()
    assert html =~ "Type to search the guides and the API reference."
  end

  test "the docs host serves no app routes", %{conn: conn} do
    html = conn |> get("/login") |> html_response(404)
    assert html =~ ~s(id="docs-not-found")
    refute html =~ ~s(name="user[password]")
  end

  test "hero renders the copy wrapper and both artwork images once each, with the alt text", %{
    conn: conn
  } do
    {:ok, _view, html} = live(conn, "/")
    doc = LazyHTML.from_document(html)
    alt = Strings.t("hero_image_alt")

    assert doc |> LazyHTML.query(".hero > .hero-copy") |> Enum.count() == 1

    for part <- ~w(h1.hero-t p.hero-l .hero-cta .hero-chips) do
      assert doc |> LazyHTML.query(".hero-copy " <> part) |> Enum.count() == 1
    end

    for variant <- ~w(light dark) do
      [img] =
        doc |> LazyHTML.query(~s(.hero > img.hero-art.hero-art-#{variant})) |> Enum.to_list()

      assert LazyHTML.attribute(img, "src") == ["/images/docs/hero-pallet-#{variant}.webp"]
      assert LazyHTML.attribute(img, "alt") == [alt]
      assert LazyHTML.attribute(img, "width") == ["960"]
      assert LazyHTML.attribute(img, "height") == ["220"]
      assert LazyHTML.attribute(img, "aria-hidden") == []
    end
  end

  test "the hero artwork files exist and are served on the docs host", %{conn: conn} do
    for variant <- ~w(light dark) do
      path = "priv/static/images/docs/hero-pallet-#{variant}.png"
      assert File.exists?(path)
      <<137, "PNG", 13, 10, 26, 10, _::32, "IHDR", w::32, h::32, _::binary>> = File.read!(path)
      assert {w, h} == {1421, 1456}

      conn = get(%{conn | host: "docs.localhost"}, "/images/docs/hero-pallet-#{variant}.png")
      assert conn.status == 200
      assert Plug.Conn.get_resp_header(conn, "content-type") |> hd() =~ "image/png"
    end
  end
end
