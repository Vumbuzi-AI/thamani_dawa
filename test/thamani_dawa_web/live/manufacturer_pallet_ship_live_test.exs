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

  defp select_destination(view, gln) do
    view
    |> element("#destination-gln-search-input")
    |> render_keyup(%{"value" => gln})

    render_async(view)

    view
    |> element("#destination-gln-search-option-#{gln}")
    |> render_click()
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

    {:ok, form, _html} = live(conn, ~p"/manufacturer/shipments/new")

    assert has_element?(form, "#manufacturer-consignment-form")
    assert has_element?(form, "#add-stock-pallet-#{pallet.id}")
    assert has_element?(form, "#consignment-summary")

    form |> element("#add-stock-pallet-#{pallet.id}") |> render_click()
    assert has_element?(form, "#consignment-selected", pallet.code)

    select_destination(form, warehouse.gln)
    assert has_element?(form, "#destination-resolution", "Own site")

    form
    |> form("#manufacturer-consignment-form", shipment: %{order_number: "PO-24109"})
    |> render_submit()

    [shipment] = Manufacturing.list_shipments(organization.id)
    assert shipment.status == "draft"
    assert shipment.order_number == "PO-24109"
    assert shipment.origin_company == site.name
    assert Enum.sort(Enum.map(shipment.shipper_ssccs, & &1.id)) == Enum.sort([a.id, b.id])

    assert Distributor.list_shipments(organization.id, %{participant_tier: "manufacturer"}).entries ==
             []

    assert_redirect(form, ~p"/manufacturer/shipments/#{shipment.id}")

    {:ok, show, _html} = live(conn, ~p"/manufacturer/shipments/#{shipment.id}")
    assert has_element?(show, "#packed-shipment-route .td-receive-route.is-flush")
    assert has_element?(show, "#packed-shipment-origin", "Ship from")
    assert has_element?(show, "#packed-shipment-destination", "Ship to")
    assert has_element?(show, "#packed-shipment-route .td-receive-route-arrow")
    assert has_element?(show, "#shipment-pallets-table")
    assert has_element?(show, "#shipment-shippers-table")
    assert has_element?(show, "#shipment-sscc-#{a.id}")
    assert has_element?(show, "#shipment-sscc-#{b.id}")
    show |> element("#dispatch-shipment") |> render_click()
    assert has_element?(show, "#dispatch-shipment-modal")
    show |> element("#confirm-dispatch") |> render_click()

    shipment = Manufacturing.get_shipment!(organization.id, shipment.id)
    assert shipment.status == "approved"
    refute has_element?(show, "#dispatch-shipment")

    {:ok, list, _html} = live(conn, ~p"/manufacturer/shipments")
    assert has_element?(list, "#review-m-#{shipment.id}")
  end
end
