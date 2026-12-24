defmodule ThamaniDawaWeb.ManufacturerShipFromLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Manufacturing

  @destination "0614141000784"

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    plant = manufacturing_site_fixture(organization.id, %{name: "Nairobi plant"})
    second = manufacturing_site_fixture(organization.id, %{name: "Thika plant"})
    product = manufacturer_product_fixture(organization.id, %{name: "Amoxicillin 500mg"})

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        batch_no: "SHIPFROM1",
        from_gln: plant.gln,
        to_gln: @destination,
        pack_quantity: 2,
        packs_per_shipper: 2
      })

    %{
      conn: conn,
      organization: organization,
      plant: plant,
      second: second,
      batch: batch
    }
  end

  defp edit_path(batch),
    do: ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare?#{[mode: "edit_shipment"]}"

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> log_in_user(user)

  test "an admin with two manufacturing sites chooses where shippers ship from", ctx do
    admin =
      AccountsFixtures.staff_fixture(%{
        organization_id: ctx.organization.id,
        site_id: ctx.plant.id,
        role: :admin
      })

    {:ok, view, _html} = live(log_in(ctx.conn, admin), edit_path(ctx.batch))

    assert has_element?(view, "#registry-setup-from-gln option[value='#{ctx.second.gln}']")

    view
    |> form("#registry-shipper-setup-form", %{
      "shipper_quantity" => %{"packs_per_shipper" => "2", "from_gln" => ctx.second.gln}
    })
    |> render_submit()

    refute has_element?(view, "#registry-shipper-setup-modal")
    assert Manufacturing.get_batch!(ctx.organization.id, ctx.batch.id).from_gln == ctx.second.gln

    {:ok, reopened, _html} = live(log_in(ctx.conn, admin), edit_path(ctx.batch))

    assert has_element?(
             reopened,
             "#registry-setup-from-gln option[value='#{ctx.second.gln}'][selected]"
           )
  end

  test "staff assigned to one site are not asked", ctx do
    staff =
      manufacturer_user_fixture(%{organization_id: ctx.organization.id, site_id: ctx.plant.id})

    {:ok, view, _html} = live(log_in(ctx.conn, staff), edit_path(ctx.batch))

    assert has_element?(view, "#registry-shipper-setup-form")
    refute has_element?(view, "#registry-setup-from-gln")
  end
end
