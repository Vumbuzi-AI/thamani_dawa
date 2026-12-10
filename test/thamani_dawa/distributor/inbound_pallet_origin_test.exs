defmodule ThamaniDawa.Distributor.InboundPalletOriginTest do
  use ThamaniDawa.DataCase, async: true

  alias ThamaniDawa.Distributor.Inbound
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.Repo

  import ThamaniDawa.ManufacturerFixtures

  test "a scanned pallet SSCC resolves its origin and destination from the pallet" do
    organization = manufacturer_organization_fixture()

    pallet =
      Repo.insert!(%Pallet{
        organization_id: organization.id,
        code: "161640050560000538",
        status: "completed",
        from_gln: "6164005056753",
        from_company_name: "Test GS1 company Ltd",
        to_gln: "6164005056876"
      })

    shipper = %{shipment: nil, sscc: pallet.code}

    assert %{gln: "6164005056753", company: "Test GS1 company Ltd"} =
             Inbound.origin(shipper, pallet.code)

    assert Inbound.destination_gln(shipper) == "6164005056876"
  end
end
