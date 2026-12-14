defmodule ThamaniDawaWeb.DistributorShipmentShipLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Sites

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)
    %{conn: conn, distributor: distributor}
  end

  test "an approved shipment is marked as shipped before anything goes to PPB", %{
    conn: conn,
    distributor: distributor
  } do
    org_id = distributor.organization_id
    prepay_allowance_fixture(org_id, distributor)
    warehouse = Sites.get_site!(org_id, distributor.current_site_id)
    batch = received_unit_fixture(org_id, warehouse.id, distributor.id)

    shipment =
      submitted_shipment_fixture(org_id, distributor, [batch], %{
        order_number: "PO-SHIP-1",
        warehouse: warehouse
      })

    assert {:ok, approved} = Distributor.approve_shipment(org_id, distributor, shipment.id)
    assert Outbox.list_events(org_id) == []

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{approved.id}")
    assert has_element?(view, "#awaiting-ship-banner")
    refute has_element?(view, "#approved-banner")

    view |> element("#ship-distributor-shipment") |> render_click()
    assert has_element?(view, "#distributor-ship-modal")

    view |> element("#confirm-ship-shipment") |> render_click()
    refute has_element?(view, "#distributor-ship-modal")
    refute has_element?(view, "#ship-distributor-shipment")
    assert has_element?(view, "#approved-banner")
    assert Outbox.list_events(org_id) != []
  end

  test "an approved shipment is dispatched from the list", %{
    conn: conn,
    distributor: distributor
  } do
    approved = approved_shipment(distributor, "PO-LIST-1")

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments?status=awaiting_dispatch")
    assert has_element?(view, "#tab-awaiting_dispatch.is-active", "1")

    view |> element("#dispatch-shipment-#{approved.id}") |> render_click()
    assert has_element?(view, "#distributor-ship-modal")
    view |> element("#confirm-ship-shipment") |> render_click()

    refute has_element?(view, "#distributor-ship-modal")
    refute has_element?(view, "#dispatch-shipment-#{approved.id}")
    assert Distributor.get_shipment!(distributor.organization_id, approved.id).shipped_at

    view |> element("#tab-dispatched") |> render_click()
    assert has_element?(view, "#distributor-shipments tr.is-link")
    refute has_element?(view, "#dispatch-shipment-#{approved.id}")
  end

  test "an order number GS1 can't encode stays out of the label's barcode", %{
    conn: conn,
    distributor: distributor
  } do
    spaced = approved_shipment(distributor, "inv test")
    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{spaced.id}?section=labels")
    assert has_element?(view, "#shipment-labels-panel canvas[data-gs1-text^='(00)']")
    refute has_element?(view, "#shipment-labels-panel [data-gs1-text*='(400)']")
    assert has_element?(view, "#shipment-labels-panel", "inv test")
  end

  test "an encodable order number is in the label's barcode", %{
    conn: conn,
    distributor: distributor
  } do
    plain = approved_shipment(distributor, "INV-7")
    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{plain.id}?section=labels")
    assert has_element?(view, "#shipment-labels-panel canvas[data-gs1-text*='(400)INV-7']")
  end

  defp approved_shipment(distributor, order_number) do
    org_id = distributor.organization_id
    prepay_allowance_fixture(org_id, distributor)
    warehouse = Sites.get_site!(org_id, distributor.current_site_id)
    batch = received_unit_fixture(org_id, warehouse.id, distributor.id)

    shipment =
      submitted_shipment_fixture(org_id, distributor, [batch], %{
        order_number: order_number,
        warehouse: warehouse
      })

    {:ok, approved} = Distributor.approve_shipment(org_id, distributor, shipment.id)
    approved
  end
end
