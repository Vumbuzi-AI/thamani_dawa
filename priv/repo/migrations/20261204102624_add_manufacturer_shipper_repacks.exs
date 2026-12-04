defmodule ThamaniDawa.Repo.Migrations.AddManufacturerShipperRepacks do
  use Ecto.Migration

  def change do
    create table(:manufacturer_shipper_repacks) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :source_id, references(:manufacturer_shipper_ssccs, on_delete: :delete_all), null: false
      add :destination_id, references(:manufacturer_shipper_ssccs, on_delete: :nilify_all)
      add :created_by_id, references(:users, on_delete: :nilify_all)
      add :request_key, :uuid, null: false
      add :reason, :text, null: false
      add :serials, {:array, :string}, null: false, default: []
      add :children, {:array, :map}, null: false, default: []
      add :status, :string, null: false, default: "pending"

      timestamps(type: :utc_datetime)
    end

    create unique_index(:manufacturer_shipper_repacks, [:request_key])
    create index(:manufacturer_shipper_repacks, [:organization_id])
    create index(:manufacturer_shipper_repacks, [:source_id])

    create unique_index(:manufacturer_shipper_repacks, [:source_id],
             where: "status = 'pending'",
             name: :manufacturer_shipper_repacks_pending_source_index
           )
  end
end
