defmodule ThamaniDawaWeb.Docs.PagesLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ThamaniDawaWeb.Docs.{Nav, Pages, QuickstartLive}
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

  test "every concept and guide page renders on the docs host", %{conn: conn} do
    for id <- Pages.ids() do
      page = Nav.page!(id)
      {:ok, view, html} = live(conn, page.path)
      {:ok, content} = Pages.fetch(id)

      assert html =~ content.title
      assert has_element?(view, ~s(.side a.pg.on[aria-current="page"]), page.title)

      for entry <- content.toc do
        assert has_element?(view, ~s(.toc a[href="##{entry.id}"]))
      end
    end
  end

  test "pages are not served on the app host", %{conn: conn} do
    conn = get(Map.put(conn, :host, "localhost"), "/authentication")
    assert conn.status == 404
  end

  test "the manufacturer quickstart has 8 steps and the distributor one 6", %{conn: conn} do
    {:ok, m, _} = live(conn, "/quickstart/manufacturer")
    {:ok, d, html} = live(conn, "/quickstart/distributor")

    assert m |> render() |> count(~r/<li[^>]*class="dsec qs-step/) == 8
    assert d |> render() |> count(~r/<li[^>]*class="dsec qs-step/) == 6
    assert length(QuickstartLive.steps(:distributor)) == 6
    refute html =~ "8 calls"
    assert html =~ "6 calls"
    assert html =~ "use the CSV or JSON import"
  end

  test "the distributor 202 chip appears once, on step 5, with the job Location", %{conn: conn} do
    {:ok, view, html} = live(conn, "/quickstart/distributor")

    assert count(html, ~r/data-status="202"/) == 1
    assert has_element?(view, ~s(#step-5 [data-status="202"]), "Location: /jobs/{id}")
    refute has_element?(view, "#step-5 .qs-chips .chip:not([data-status]) b", "202")
  end

  test "every step has its sample inline on the API base URL, and no right rail", %{conn: conn} do
    {:ok, view, html} = live(conn, "/quickstart/distributor")

    assert html =~ Hosts.url(:app, "/partner/v1")
    refute html =~ bare(:sandbox_api, "")
    refute has_element?(view, "aside.rail")
    assert has_element?(view, "#step-1 .codegrp #qs-sample-1 .fn", "GET /receipts/incoming")

    assert has_element?(
             view,
             "#qs-sample-1-curl",
             Hosts.url(:app, "/partner/v1/receipts/incoming")
           )

    refute render(view) =~ Hosts.url(:api, "/partner/v1")

    assert has_element?(
             view,
             "#step-5 .codegrp #qs-sample-5 .fn",
             "POST /orders/{order_id}/shipments"
           )

    assert has_element?(view, "#step-5 .codegrp #qs-response-5", "job_id")
  end

  defp count(html, regex), do: regex |> Regex.scan(html) |> length()
end
