defmodule ThamaniDawaWeb.ManufacturerPalletShipLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Manufacturing

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    warehouse = warehouse_fixture(organization.id)

    %{
      conn: log_in_user(conn, user),
      organization: organization,
      user: user,
      site: site,
      warehouse: warehouse
    }
  end

  defp shipper!(organization_id, _code) do
    pallet_ready_shipper_fixture(organization_id)
  end

  test "ships a pallet as one shipment and dispatches it", %{
    conn: conn,
    organization: organization,
    user: user,
    site: site,
    warehouse: warehouse
  } do
    a = shipper!(organization.id, "SHIP-A")
    b = shipper!(organization.id, "SHIP-B")
    pallet = pallet_from_shippers_fixture(organization.id, user, [a, b])

    assert {:ok, shipment} =
             Manufacturing.create_shipment(
               organization.id,
               user,
               %{
                 "origin_gln" => site.gln,
                 "destination_gln" => warehouse.gln,
                 "order_number" => "PO-24109"
               },
               [{:pallet, pallet.id}]
             )

    assert shipment.status == "draft"
    assert shipment.origin_company == site.name
    assert Enum.sort(Enum.map(shipment.shipper_ssccs, & &1.id)) == Enum.sort([a.id, b.id])

    assert Distributor.list_shipments(organization.id, %{participant_tier: "manufacturer"}).entries ==
             []

    {:ok, show, _html} = live(conn, ~p"/manufacturer/shipments/#{shipment.id}")
    assert has_element?(show, "#shipment-route-line")
    assert has_element?(show, "#packed-shipment-origin", site.name)
    assert has_element?(show, "#packed-shipment-destination", warehouse.name)
    assert has_element?(show, "#packed-shipment-packing")
    assert has_element?(show, "#shipment-sscc-#{a.id}")
    assert has_element?(show, "#shipment-sscc-#{b.id}")
    show |> element("#dispatch-shipment") |> render_click()
    assert has_element?(show, "#dispatch-shipment-modal")
    show |> element("#confirm-dispatch") |> render_click()

    shipment = Manufacturing.get_shipment!(organization.id, shipment.id)
    assert shipment.status == "approved"
    refute has_element?(show, "#dispatch-shipment")

    {:ok, list, _html} = live(conn, ~p"/manufacturer/shipments")
    list |> element("#shipments-dispatched-tab") |> render_click()
    assert has_element?(list, "#manufacturer-shipments")
  end
end
