defmodule ThamaniDawaWeb.ManufacturerPrepareShippersTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Manufacturing.Serial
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

    %{conn: log_in_user(conn, admin), batch: batch}
  end

  test "serials and shippers sit on separate tabs and serials are paged", %{
    conn: conn,
    batch: batch
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    assert has_element?(view, "#prepare-tab-serials.is-active")
    assert has_element?(view, "#serial-row-PREP001")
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
  end
end
