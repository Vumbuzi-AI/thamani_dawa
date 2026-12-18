defmodule ThamaniDawa.GS1.MemberApiSimulatorRestartTest do
  use ThamaniDawa.DataCase, async: false

  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiSimulator
  alias ThamaniDawa.Manufacturing.Serial

  test "after a restart, serials continue past those already stored for the GTIN" do
    org = manufacturer_organization_fixture()
    product = manufacturer_product_fixture(org.id)
    batch = manufacturer_batch_fixture(org.id, product.id)

    Repo.insert!(%Serial{
      serial: "0042",
      organization_id: org.id,
      manufacturer_product_id: product.id,
      manufacturer_batch_id: batch.id
    })

    MemberApiSimulator.reset()

    {:ok, response} =
      MemberApiSimulator.post_create_serials(%{
        "barcode" => product.gtin,
        "batch" => "NEWLOT",
        "production" => "2026-01-01",
        "expiry" => "2028-01-01",
        "trade_item_qty" => 2
      })

    assert Enum.map(response["primary_datamatrices"], & &1["serial"]) == ~w(0043 0044)
  end
end
