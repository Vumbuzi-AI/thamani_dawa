defmodule ThamaniDawa.Repo.Migrations.AddCustomerToManufacturerPallets do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_pallet_boxes) do
      add :customer_id, references(:customers, on_delete: :nilify_all)
    end

    alter table(:manufacturer_pallets) do
      add :customer_id, references(:customers, on_delete: :nilify_all)
    end

    create index(:manufacturer_pallet_boxes, [:customer_id])
    create index(:manufacturer_pallets, [:customer_id])
  end
end
