defmodule ThamaniDawaWeb.DistributorShipmentPackLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Sites

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    warehouse = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
    destination = destination_fixture(distributor.organization_id)

    shipment =
      shipment_fixture(distributor.organization_id, distributor, %{
        warehouse: warehouse,
        destination: destination
      })

    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)
    %{conn: conn, shipment: shipment}
  end

  test "a draft can be packed on the portal", %{conn: conn, shipment: shipment} do
    {:ok, show, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
    assert has_element?(show, "#pack-distributor-shipment")

    {:ok, pack, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}/pack")
    assert has_element?(pack, "#pack-scan-form")
    assert has_element?(pack, "#submit-packed-shipment[disabled]")

    pack |> form("#pack-scan-form", scan: %{code: "061600000000099999"}) |> render_submit()
    assert has_element?(pack, "#pack-scan-error")
    refute has_element?(pack, "#pack-choice-modal")
  end

  test "a pack code goes to break bulk", %{conn: conn, shipment: shipment} do
    {:ok, pack, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}/pack")

    assert {:error, {:live_redirect, %{to: to}}} =
             pack
             |> form("#pack-scan-form", scan: %{code: "010614141000001221NOTSTOCKED"})
             |> render_submit()

    {:ok, bulk, _html} = live(conn, to)
    assert has_element?(bulk, "#break-bulk-error")
    assert has_element?(bulk, "#break-bulk-create[disabled]")
  end
end
