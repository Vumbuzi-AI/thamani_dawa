defmodule ThamaniDawaWeb.ManufacturerInventoryLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Manufacturing

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    %{conn: log_in_user(conn, user), organization: organization}
  end

  test "renders inventory summary and batch table without TrackIQ", %{
    conn: conn,
    organization: organization
  } do
    product =
      manufacturer_product_fixture(organization.id, %{name: "Amoxicillin", gtin: "12345678901234"})

    batch = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "BATCH1"})

    {:ok, view, html} = live(conn, ~p"/manufacturer/inventory")

    assert has_element?(view, "#inventory-summary")
    assert has_element?(view, "#inventory-batches-tab.is-active")
    assert has_element?(view, "#inventory-batches-table")
    assert html =~ "Amoxicillin"
    assert html =~ "12345678901234"
    assert html =~ "BATCH1"

    assert has_element?(
             view,
             "#inventory-batch-serials-#{batch.id}[href='/manufacturer/batches/#{batch.id}']",
             "BATCH1"
           )

    assert has_element?(
             view,
             "#inventory-batch-#{batch.id}.is-link td:first-child .td-sub",
             "12345678901234"
           )

    assert has_element?(view, "#inventory-batch-lifecycle-#{batch.id}")
    refute has_element?(view, "#inventory-batch-action-#{batch.id}")
    refute html =~ "Outstanding serials"

    refute html =~ "TrackIQ"
    refute html =~ "standalone"
  end

  test "searches and filters batches", %{conn: conn, organization: organization} do
    p1 =
      manufacturer_product_fixture(organization.id, %{name: "Paracetamol", gtin: "11111111111111"})

    p2 =
      manufacturer_product_fixture(organization.id, %{name: "Ibuprofen", gtin: "22222222222222"})

    b1 = manufacturer_batch_fixture(organization.id, p1.id, %{batch_no: "PARA1"})
    _b2 = manufacturer_batch_fixture(organization.id, p2.id, %{batch_no: "IBU1"})

    {:ok, view, _html} = live(conn, ~p"/manufacturer/inventory")

    for status <- ~w(generating ready_to_pack packing ready_to_complete completed needs_attention) do
      assert has_element?(view, "#inventory-status-status-#{status}")
    end

    refute has_element?(view, "#inventory-status-status-packing_in_progress")
    refute has_element?(view, "#inventory-status-status-packed")

    view
    |> form("#inventory-search-form", search: "Para")
    |> render_change()

    assert_patch(view, ~p"/manufacturer/inventory?q=Para&tab=batches")
    assert has_element?(view, "#inventory-batch-#{b1.id}")
    refute has_element?(view, "#inventory-batches-table", "IBU1")

    view
    |> element("#inventory-status-status-ready_to_pack")
    |> render_click()

    assert_patch(view, ~p"/manufacturer/inventory?q=Para&status=ready_to_pack&tab=batches")
  end

  test "switches tabs and shows all shippers with Not on a pallet", %{
    conn: conn,
    organization: organization
  } do
    product = manufacturer_product_fixture(organization.id, %{name: "Cough Syrup"})
    batch = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "CS1"})

    {:ok, shipper} =
      manufacturer_shipper_fixture(organization.id, nil, %{
        "code" => "100000000000000001",
        "gtin" => product.gtin,
        "batch" => batch.batch_no,
        "count_of_trade_items" => 10,
        "status" => "available"
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/inventory")

    view |> element("#inventory-shippers-tab") |> render_click()
    assert_patch(view, ~p"/manufacturer/inventory?tab=shippers")
    html = render(view)

    assert has_element?(view, "#inventory-shippers-table")
    assert has_element?(view, "#inventory-shipper-detail-#{shipper.id}", shipper.code)
    assert html =~ shipper.code
    assert html =~ "Not on a pallet"
    refute html =~ "TrackIQ"
    refute html =~ "standalone"
  end

  test "shows pallet composition summary", %{conn: conn, organization: organization} do
    product = manufacturer_product_fixture(organization.id, %{name: "Tablet A"})
    batch = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "TAB1"})

    {:ok, pallet} =
      manufacturer_pallet_fixture(organization.id, %{
        "code" => "200000000000000001",
        "status" => "draft"
      })

    {:ok, shipper} =
      manufacturer_shipper_fixture(organization.id, pallet, %{
        "code" => "100000000000000002",
        "gtin" => product.gtin,
        "batch" => batch.batch_no,
        "count_of_trade_items" => 5,
        "status" => "available"
      })

    _ = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/inventory?tab=pallets")

    html = render(view)
    assert has_element?(view, "#inventory-pallets-table")
    assert html =~ pallet.code
    assert html =~ "1 shipper"
    assert html =~ "1 product"
    assert html =~ "Batch TAB1"
    refute html =~ "TrackIQ"
    refute html =~ "standalone"
  end

  test "sorts batches by newest by default and supports sort change", %{
    conn: conn,
    organization: organization
  } do
    product = manufacturer_product_fixture(organization.id)
    older = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "OLD1"})
    newer = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "NEW1"})

    {:ok, view, _html} = live(conn, ~p"/manufacturer/inventory")
    html = render(view)
    assert html =~ ~r/NEW1.*OLD1/s

    view |> element("#inventory-sort-sort-oldest") |> render_click()
    assert_patch(view, ~p"/manufacturer/inventory?sort=oldest&tab=batches")
    html = render(view)
    assert html =~ ~r/OLD1.*NEW1/s
    _ = older
    _ = newer
  end

  test "shows empty states for shippers and pallets", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/inventory?tab=shippers")
    assert render(view) =~ "No shippers yet"

    {:ok, view, _html} = live(conn, ~p"/manufacturer/inventory?tab=pallets")
    assert render(view) =~ "No pallets yet"
  end

  test "paginates long lists", %{conn: conn, organization: organization} do
    product = manufacturer_product_fixture(organization.id)

    for n <- 1..11 do
      manufacturer_batch_fixture(organization.id, product.id, %{
        batch_no: "PAG#{String.pad_leading(to_string(n), 3, "0")}"
      })
    end

    {:ok, view, html} = live(conn, ~p"/manufacturer/inventory")

    assert has_element?(view, "#inventory-pagination")
    assert html =~ "of 11 batches"
    assert has_element?(view, "#inventory-result-count", "11 batches")
    assert html =~ "PAG011"
    refute html =~ "PAG001"

    view |> element("#inventory-pagination a[aria-label='Next page']") |> render_click()
    assert_patch(view, ~p"/manufacturer/inventory?tab=batches&page=2")
    html = render(view)
    assert html =~ "PAG001"
    refute html =~ "PAG011"
  end
end
