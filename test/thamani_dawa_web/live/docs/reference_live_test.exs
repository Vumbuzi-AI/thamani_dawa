defmodule ThamaniDawaWeb.Docs.ReferenceLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ThamaniDawa.PartnerDocs.{Groups, Spec}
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

  test "the index lists every operation in its group", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/reference")

    for group <- Groups.all() do
      assert has_element?(view, "section##{group.id}", group.title)

      for op <- group.operations do
        assert has_element?(view, ~s(##{group.id} a#ref-row-#{op.id}[href="/reference/#{op.id}"]))
      end
    end

    assert Enum.sum_by(Groups.all(), &length(&1.operations)) == 61

    # The R2 lead states the counts; keep it true.
    totals = Groups.totals()
    assert {totals.groups, totals.live, totals.planned} == {13, 52, 9}
    assert has_element?(view, ".page-l", "all 61 Partner API operations in 13 groups")
  end

  test "all 61 operations render; live ones have sample tabs, planned ones none", %{conn: conn} do
    ops = Spec.operations()
    assert length(ops) == 61

    for op <- ops do
      {:ok, view, html} = live(conn, "/reference/" <> op.id)
      assert html =~ op.id
      assert has_element?(view, "#ref-headers")
      assert has_element?(view, ~s(.side a.it.on[aria-current="page"]))

      if op.status == :live do
        for lang <- ~w(curl python node java) do
          assert has_element?(view, "#ref-sample-0-tab-#{lang}")
        end

        assert has_element?(
                 view,
                 ~s(#try-sandbox[phx-hook="DocsCopy"][data-copy-from="#ref-sample-0"])
               )

        refute has_element?(view, "#try-sandbox[disabled]")
        refute has_element?(view, "#planned-notice")

        assert has_element?(
                 view,
                 ~s(a#sandbox-key-link[href="#{Hosts.url(:app, "/onboarding/api-keys")}"]),
                 "Get a test key"
               )
      else
        refute has_element?(view, ".rail pre.code[data-lang]")
        assert has_element?(view, "#try-sandbox[disabled]")
        assert has_element?(view, "#planned-notice", "This operation is planned")
        refute has_element?(view, "#sandbox-key-link")
        # pushEvent and decommissionSerials keep the prefix until the PPB question is answered.
        if op.id not in ~w(pushEvent decommissionSerials),
          do: refute(html =~ "Planned. Not available yet: the request")
      end
    end
  end

  test "samples use the one API base URL, never a separate sandbox or API host", %{conn: conn} do
    {:ok, view, html} = live(conn, "/reference/createShipment")

    assert has_element?(
             view,
             "#ref-sample-0-curl",
             Hosts.url(:app, "/partner/v1/orders/")
           )

    refute html =~ Hosts.url(:sandbox_api, "/partner/v1")
    refute html =~ Hosts.url(:api, "/partner/v1")
    assert has_element?(view, "#ref-body summary", "DistributorManifest")
    assert has_element?(view, "#ref-body td.k", "parcels[].sscc")
    assert has_element?(view, ~s(#ref-response .chip[data-status="202"]), "202 Accepted")
    assert has_element?(view, ~s(#ref-response .chip[data-status="201"]), "201 Created")
    assert has_element?(view, "#ref-response dd", "Distributor parcel allocation queued")
    assert has_element?(view, "#ref-errors td.k", "409")
    assert has_element?(view, "#ref-headers td.k", "Idempotency-Key")
  end

  test "read operations do not list an Idempotency-Key header", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/reference/listStock")

    refute has_element?(view, "#ref-headers td.k", "Idempotency-Key")
    assert has_element?(view, "#ref-query-params td.k", "site_gln")
  end

  test "an unknown operation is a 404", %{conn: conn} do
    assert_error_sent 404, fn -> get(conn, "/reference/dropTables") end
  end

  test "sample responses show test mode: docs samples are meant for a test key" do
    alias ThamaniDawaWeb.Docs.Reference

    for op <- Spec.operations(), {status, _} <- op.responses, status =~ ~r/^2/ do
      case Reference.example(op, status) do
        nil -> :ok
        json -> refute json =~ ~s("mode": "live"), "#{op.id} #{status}"
      end
    end
  end
end
