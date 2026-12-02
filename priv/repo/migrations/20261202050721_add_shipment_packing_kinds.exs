defmodule ThamaniDawa.Repo.Migrations.AddShipmentPackingKinds do
  use Ecto.Migration

  def change do
    alter table(:distributor_shippers) do
      add :kind, :string, null: false, default: "new_shipper"
      add :source_logistic_unit_id, references(:logistic_units, on_delete: :nilify_all)
      add :parent_shipper_id, references(:distributor_shippers, on_delete: :nilify_all)
    end

    create index(:distributor_shippers, [:parent_shipper_id])
    create index(:distributor_shippers, [:source_logistic_unit_id])

    alter table(:distributor_shipments) do
      add :approval_started_at, :utc_datetime
    end

    alter table(:stock_serials) do
      add :shipment_id, references(:distributor_shipments, on_delete: :nilify_all)
    end

    create index(:stock_serials, [:shipment_id])
  end
end
