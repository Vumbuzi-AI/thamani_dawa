defmodule ThamaniDawa.Repo.Migrations.CreateManufacturerShipmentDestinationChanges do
  use Ecto.Migration

  def change do
    create table(:manufacturer_shipment_destination_changes) do
      add :manufacturer_shipment_id,
          references(:manufacturer_shipments, on_delete: :delete_all),
          null: false

      add :changed_by_id, references(:users, on_delete: :nilify_all)
      add :from_gln, :string
      add :from_company, :string
      add :to_gln, :string
      add :to_company, :string
      add :reason, :text, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:manufacturer_shipment_destination_changes, [:manufacturer_shipment_id])
  end
end
