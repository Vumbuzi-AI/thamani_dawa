defmodule ThamaniDawa.Repo.Migrations.AllowAddressDestinationOnManufacturerShipments do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_shipments) do
      modify :destination_gln, :string, null: true, from: {:string, null: false}
    end
  end
end
