defmodule ThamaniDawaWeb.Docs.AppMountTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "docs home and quickstart navigation stay under /docs", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/docs")

    assert has_element?(view, "#main a[href='/docs/quickstart/manufacturer']")
    assert has_element?(view, "#main a[href='/docs/reference']")
    assert has_element?(view, "a[href='/docs/openapi.yaml']")

    {:ok, quickstart, _html} =
      view
      |> element("#docs-quickstart")
      |> render_click()
      |> follow_redirect(conn, "/docs/quickstart/manufacturer")

    assert has_element?(quickstart, "#main a[href='/docs/mcp-server']")
    assert has_element?(quickstart, ".docs-agent-callout")
    assert has_element?(quickstart, "#main a[href^='/docs/reference/']")
  end

  test "prose, reference and tools pages render without signing in", %{conn: conn} do
    for path <- ["overview", "reference", "webhooks", "mcp-server", "sandbox", "changelog"] do
      {:ok, view, _html} = live(conn, "/docs/" <> path)
      assert has_element?(view, "#main")
      assert has_element?(view, "a[href='/docs/']")
    end
  end

  test "search links stay under /docs", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/docs")

    view
    |> form("#docs-search-form", %{"q" => "shipment"})
    |> render_change()

    assert has_element?(view, "#docs-search-results a[href^='/docs/']")
    refute has_element?(view, "#docs-search-results a[href^='/reference']")
  end

  test "OpenAPI is available under /docs", %{conn: conn} do
    conn = get(conn, "/docs/openapi.yaml")
    assert response(conn, 200) =~ "openapi:"
  end
end
