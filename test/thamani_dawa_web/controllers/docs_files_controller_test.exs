defmodule ThamaniDawaWeb.DocsFilesControllerTest do
  use ThamaniDawaWeb.ConnCase, async: false

  alias ThamaniDawa.PartnerDocs.{Changelog, Spec}
  alias ThamaniDawaWeb.DocsFilesController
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

  test "llms.txt links the spec, MCP server, pages and every operation", %{conn: conn} do
    body = conn |> get("/llms.txt") |> text_response(200)

    assert body =~ "# Thamani Dawa Partner API"
    assert body =~ Hosts.url(:docs, "/openapi.yaml")
    assert body =~ Hosts.url(:docs, "/mcp")
    assert body =~ Hosts.url(:docs, "/webhooks")
    for op <- Spec.operations(), do: assert(body =~ "[#{op.id}]")
    assert body =~ "(planned)"
  end

  test "sitemap.xml lists every docs page on the configured host", %{conn: conn} do
    conn = get(conn, "/sitemap.xml")
    assert response_content_type(conn, :xml)
    body = response(conn, 200)

    for path <- DocsFilesController.page_paths() do
      assert body =~ "<loc>#{Hosts.url(:docs, path)}</loc>"
    end

    assert body =~ Hosts.url(:docs, "/reference/createShipment")
    refute body =~ "llms.txt"
  end

  test "every sitemap page answers 200", %{conn: conn} do
    for path <- DocsFilesController.page_paths() do
      assert conn
             |> recycle()
             |> Map.put(:host, "docs.localhost")
             |> get(path)
             |> html_response(200)
    end
  end

  test "changelog.rss has one item per released entry", %{conn: conn} do
    body = conn |> get("/changelog.rss") |> response(200)

    assert body =~ ~s(<rss version="2.0">)
    items = Regex.scan(~r/<item>/, body)
    assert length(items) == length(Changelog.released())
    assert body =~ "Fri, 04 Dec 2026 00:00:00 +0000"

    assert body =~
             "<description>#{ThamaniDawaWeb.Docs.Strings.t("rss_description")}</description>"

    assert body =~ "<title>Thamani Dawa Partner API changelog</title>"
    assert body =~ "<title>2026-12-04: /partner/v1</title>"
    refute body =~ ThamaniDawaWeb.Docs.Strings.t("changelog_policy")
    refute body =~ "/trace/{identifier}"
  end

  test "the docs host serves its own robots.txt; the app keeps its file", %{conn: conn} do
    body = conn |> get("/robots.txt") |> text_response(200)
    assert body =~ "Sitemap: #{Hosts.url(:docs, "/sitemap.xml")}"

    app = build_conn() |> Map.put(:host, "localhost") |> get("/robots.txt") |> response(200)
    refute app =~ "Sitemap:"
  end

  test "unknown docs paths get the docs 404 page", %{conn: conn} do
    html = conn |> get("/no/such/page") |> html_response(404)

    assert html =~ ~s(id="docs-not-found")
    assert html =~ "Page not found"
    assert html =~ ~s(href="/reference")
    refute html =~ "Sign up"
    # No dead search button: the 404 is controller-rendered, so search is not mounted.
    refute html =~ ~s(class="srch")
    refute html =~ ~s(aria-label="Search the documentation")
    refute html =~ "Search the docs"
  end

  test "LiveView docs pages keep the search button", %{conn: conn} do
    html = conn |> get("/webhooks") |> html_response(200)
    assert html =~ ~s(class="srch")
  end

  test "the catch-all does not touch the app host" do
    conn = build_conn() |> Map.put(:host, "localhost") |> get("/no/such/page")
    refute conn.resp_body =~ "docs-not-found"
  end

  test "an RSS item uses the entry title when it has one, else the version" do
    assert DocsFilesController.item_title(%{date: ~D[2026-12-02], version: "/partner/v1"}) ==
             "2026-12-02: /partner/v1"

    entry = %{date: ~D[2026-12-02], version: "/partner/v1", title: "Bulk import"}
    assert DocsFilesController.item_title(entry) == "2026-12-02: Bulk import"
  end
end
