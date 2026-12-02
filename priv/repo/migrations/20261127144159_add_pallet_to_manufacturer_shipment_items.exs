defmodule ThamaniDawa.Repo.Migrations.AddPalletToManufacturerShipmentItems do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_shipment_items) do
      add :manufacturer_pallet_id, references(:manufacturer_pallets, on_delete: :nilify_all)
    end

    create index(:manufacturer_shipment_items, [:manufacturer_pallet_id])
  end
end
