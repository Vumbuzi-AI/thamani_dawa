defmodule ThamaniDawa.Manufacturing.ShipmentTest do
  use ThamaniDawa.DataCase, async: true

  alias ThamaniDawa.Manufacturing.Shipment

  test "requires a destination GLN even when a complete address is supplied" do
    changeset =
      Shipment.changeset(%Shipment{}, %{
        "origin_gln" => "6164000000017",
        "destination_company" => "Address-only customer",
        "destination_address" => "Main Street",
        "destination_city" => "Nairobi"
      })

    assert "choose a destination GLN" in errors_on(changeset).destination_gln
  end
end
