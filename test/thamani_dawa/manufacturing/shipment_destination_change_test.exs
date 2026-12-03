defmodule ThamaniDawa.Manufacturing.ShipmentDestinationChangeTest do
  use ThamaniDawa.DataCase, async: false

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.{Pallet, ShipperSscc}
  alias ThamaniDawa.Repo

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    origin = manufacturing_site_fixture(organization.id)
    first = manufacturing_site_fixture(organization.id)
    second = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    shipper = pallet_ready_shipper_fixture(organization.id)
    pallet = pallet_from_shippers_fixture(organization.id, user, [shipper])

    {:ok, shipment} =
      Manufacturing.create_shipment(
        organization.id,
        user,
        %{"origin_gln" => origin.gln, "destination_gln" => first.gln, "order_number" => "MO-1"},
        [{:pallet, pallet.id}]
      )

    %{
      organization: organization,
      user: user,
      second: second,
      shipment: shipment,
      shipper: shipper,
      pallet: pallet
    }
  end

  defp change_destination(ctx, attrs),
    do:
      Manufacturing.change_shipment_destination(
        ctx.organization.id,
        ctx.user,
        ctx.shipment.id,
        attrs
      )

  test "changes the destination before dispatch and copies it to the labels", ctx do
    assert {:ok, updated} =
             change_destination(ctx, %{
               "destination_gln" => ctx.second.gln,
               "reason" => "Wrong branch"
             })

    assert updated.destination_gln == ctx.second.gln
    assert updated.destination_site_id == ctx.second.id
    assert Repo.get!(Pallet, ctx.pallet.id).to_gln == ctx.second.gln
    assert Repo.get!(ShipperSscc, ctx.shipper.id).to_gln == ctx.second.gln

    assert [entry] =
             Manufacturing.list_shipment_destination_changes(ctx.organization.id, updated.id)

    assert entry.to_gln == ctx.second.gln
    assert entry.reason == "Wrong branch"

    assert {:ok, dispatched} =
             Manufacturing.approve_shipment(ctx.organization.id, ctx.user, updated.id)

    assert dispatched.status == "approved"
  end

  test "needs a reason", ctx do
    assert {:error, :reason_required} =
             change_destination(ctx, %{"destination_gln" => ctx.second.gln})
  end

  test "is refused once dispatched", ctx do
    {:ok, _} = Manufacturing.approve_shipment(ctx.organization.id, ctx.user, ctx.shipment.id)

    assert {:error, {:invalid_state, "approved"}} =
             change_destination(ctx, %{
               "destination_gln" => ctx.second.gln,
               "reason" => "Too late"
             })
  end
end
