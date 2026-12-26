defmodule ThamaniDawa.Repo.Migrations.CreateManufacturerBulkPackRuns do
  use Ecto.Migration

  def change do
    create table(:manufacturer_bulk_pack_runs) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false

      add :manufacturer_batch_id, references(:manufacturer_batches, on_delete: :delete_all),
        null: false

      add :requested_by_id, references(:users, on_delete: :nilify_all)
      add :group_size, :integer, null: false
      add :status, :string, null: false, default: "running"
      add :total_serials, :integer, null: false, default: 0
      add :shippers_created, :integer, null: false, default: 0
      add :serials_packed, :integer, null: false, default: 0
      add :shipper_attrs, :map, null: false, default: %{}
      add :site_gln, :string
      add :last_error, :text
      add :finished_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:manufacturer_bulk_pack_runs, [:organization_id, :manufacturer_batch_id])

    create unique_index(:manufacturer_bulk_pack_runs, [:manufacturer_batch_id],
             where: "status = 'running'",
             name: :manufacturer_bulk_pack_runs_one_running_per_batch
           )
  end
end
