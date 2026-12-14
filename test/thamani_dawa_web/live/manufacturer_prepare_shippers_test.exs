defmodule ThamaniDawaWeb.ManufacturerPrepareShippersTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Manufacturing.{Serial, ShipperSscc}
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    admin =
      staff_fixture(%{organization_id: organization.id, role: :admin, site_id: site.id})

    product = manufacturer_product_fixture(organization.id)

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        from_gln: site.gln,
        to_gln: "0614141000784",
        pack_quantity: 60,
        packs_per_shipper: 6
      })

    now = DateTime.utc_now(:second)

    Repo.insert_all(
      Serial,
      for n <- 1..60 do
        %{
          organization_id: organization.id,
          manufacturer_product_id: product.id,
          manufacturer_batch_id: batch.id,
          serial: "PREP#{String.pad_leading(Integer.to_string(n), 3, "0")}",
          inserted_at: now,
          updated_at: now
        }
      end
    )

    %{conn: log_in_user(conn, admin), batch: batch, product: product}
  end

  test "serials, shippers and pallets sit on separate tabs and serials are paged", %{
    conn: conn,
    batch: batch
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    assert has_element?(view, "#prepare-tab-scan.is-active")
    assert has_element?(view, "#scan-station")

    view |> element("#prepare-tab-serials") |> render_click()

    assert has_element?(view, "#prepare-tab-serials.is-active")
    assert has_element?(view, "#serial-row-PREP001")

    assert has_element?(
             view,
             "#serial-datamatrix-PREP001[phx-hook='DataMatrix'][data-gs1-text]"
           )

    refute has_element?(view, "#serial-row-PREP051")
    assert has_element?(view, "#unpacked-serials-pagination")

    view
    |> element("#unpacked-serials-pagination button[phx-value-to='2']")
    |> render_click()

    assert has_element?(view, "#serial-row-PREP051")
    refute has_element?(view, "#serial-row-PREP001")

    view |> element("#prepare-tab-shippers") |> render_click()

    assert has_element?(view, "#prepare-tab-shippers.is-active")
    assert has_element?(view, "#serial-shipper-selection.hidden")
    refute has_element?(view, "#prepare-shipper-labels.hidden")

    view |> element("#prepare-tab-pallets") |> render_click()

    assert has_element?(view, "#prepare-tab-pallets.is-active")
    assert has_element?(view, "#prepare-pallets-empty")
    refute has_element?(view, "#prepare-pallets.hidden")
  end

  test "clicking a serial row opens its label preview", %{
    conn: conn,
    batch: batch,
    product: product
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    refute has_element?(view, "#serial-preview-modal")

    view |> element("#select-serial-PREP001") |> render_click()
    refute has_element?(view, "#serial-preview-modal")
    assert has_element?(view, "#select-serial-PREP001[checked]")

    view |> element("#serial-row-PREP001") |> render_click()

    assert has_element?(view, "#serial-preview-modal", "Serial PREP001")
    assert has_element?(view, "#serial-preview-label", product.name)
    assert has_element?(view, "#serial-preview-label", batch.batch_no)
    assert has_element?(view, "#serial-preview-label", "SN PREP001")

    view |> element("#close-serial-preview") |> render_click()
    refute has_element?(view, "#serial-preview-modal")
  end

  test "created shippers are listed by SSCC without an on-screen DataMatrix", %{
    conn: conn,
    batch: batch,
    product: product
  } do
    shipper =
      %ShipperSscc{
        organization_id: batch.organization_id,
        manufacturer_batch_id: batch.id,
        code: "106141410007817643",
        gtin: product.gtin,
        batch: batch.batch_no,
        production_date: batch.production_date,
        expiry_date: batch.expiry_date,
        count_of_trade_items: 6,
        status: "completed"
      }
      |> Repo.insert!()

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    view |> element("#prepare-tab-shippers") |> render_click()

    assert has_element?(view, "#prepared-shippers-table td", "106141410007817643")
    refute has_element?(view, "#prepared-shippers-table canvas")

    {:ok, shipment_view, _html} =
      view
      |> element("#ship-shipper-#{shipper.id}")
      |> render_click()
      |> follow_redirect(conn)

    assert has_element?(shipment_view, "#unit-shipper-#{shipper.id}-check[checked]")

    Repo.update!(Ecto.Changeset.change(shipper, status: "in_transit"))
    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")
    assert has_element?(view, "#prepared-shipper-#{shipper.id}")
    refute has_element?(view, "#ship-shipper-#{shipper.id}")
    Repo.update!(Ecto.Changeset.change(Repo.reload!(shipper), status: "completed"))
    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    view |> element("#prepare-tab-pallets") |> render_click()

    assert has_element?(view, "#aggregate-all-shippers-into-pallet", "Aggregate all 1 shippers")

    assert has_element?(
             view,
             "#aggregate-all-shippers-into-pallet[href*='all=1'][href*='q=#{batch.batch_no}']"
           )
  end
end
