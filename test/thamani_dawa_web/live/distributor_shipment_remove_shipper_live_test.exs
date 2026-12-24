defmodule ThamaniDawaWeb.DistributorShipmentRemoveShipperLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.{ShipmentEvent, ShipmentItem, Shipper}
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)
    org_id = distributor.organization_id
    warehouse = Sites.get_site!(org_id, distributor.current_site_id)
    batch = received_unit_fixture(org_id, warehouse.id, distributor.id)
    shipment = submitted_shipment_fixture(org_id, distributor, [batch], %{warehouse: warehouse})
    shipper = Repo.get_by!(Shipper, shipment_id: shipment.id)

    %{conn: conn, distributor: distributor, shipment: shipment, shipper: shipper}
  end

  test "a shipper emptied on a submitted order can be removed", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}")
    refute has_element?(view, "#remove-shipper-#{ctx.shipper.id}")

    for item <- Repo.all_by(ShipmentItem, shipper_id: ctx.shipper.id) do
      {:ok, _} =
        Distributor.remove_item(
          ctx.distributor.organization_id,
          ctx.distributor,
          ctx.shipment.id,
          item.id
        )
    end

    {:ok, view, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}")
    view |> element("#remove-shipper-#{ctx.shipper.id}") |> render_click()

    refute Repo.get(Shipper, ctx.shipper.id)
    refute has_element?(view, "#shipper-row-#{ctx.shipper.id}")
    assert Repo.get_by(ShipmentEvent, shipment_id: ctx.shipment.id, event: "shipper_removed")
  end

  test "a shipper that still holds units is not removed", ctx do
    assert {:error, :shipper_not_empty} =
             Distributor.remove_empty_shipper(
               ctx.distributor.organization_id,
               ctx.distributor,
               ctx.shipment.id,
               ctx.shipper.id
             )

    assert Repo.get(Shipper, ctx.shipper.id)
  end

  test "a shipper from another shipment is not found", ctx do
    other = shipment_fixture(ctx.distributor.organization_id, ctx.distributor)

    assert {:error, :not_found} =
             Distributor.remove_empty_shipper(
               ctx.distributor.organization_id,
               ctx.distributor,
               other.id,
               ctx.shipper.id
             )
  end
end
