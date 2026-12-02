defmodule ThamaniDawa.Manufacturing.ShipperStatusTest do
  use ThamaniDawa.DataCase, async: false

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.{Pallet, ShipperSscc}
  alias ThamaniDawa.Repo

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})

    %{organization: organization, user: user}
  end

  test "approving a shipment moves its shippers and their pallets in transit", %{
    organization: organization,
    user: user
  } do
    first = pallet_ready_shipper_fixture(organization.id)
    second = pallet_ready_shipper_fixture(organization.id, to_gln: first.to_gln)
    pallet = pallet_from_shippers_fixture(organization.id, user, [first, second])

    MemberApiStub.put_glns([
      %{"gln" => first.to_gln, "company" => "Downstream Ltd", "address" => "Nairobi"}
    ])

    assert {:ok, shipment} =
             Manufacturing.create_shipment_from_pallet(
               organization.id,
               user,
               pallet.id,
               "PO-SHIP"
             )

    assert {:ok, submitted} = Manufacturing.submit_shipment(organization.id, shipment.id)
    assert {:ok, approved} = Manufacturing.approve_shipment(organization.id, user, submitted.id)
    assert approved.status == "approved"

    for shipper <- [first, second] do
      assert Repo.get!(ShipperSscc, shipper.id).status == "in_transit"
    end

    assert Repo.get!(Pallet, pallet.id).status == "in_transit"
  end
end
