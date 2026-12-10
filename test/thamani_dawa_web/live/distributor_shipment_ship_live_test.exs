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
end
