defmodule ThamaniDawa.Repo.Migrations.CreateManufacturerSerialDeclarations do
  use Ecto.Migration

  def change do
    create table(:manufacturer_serial_declarations) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false

      add :manufacturer_batch_id, references(:manufacturer_batches, on_delete: :delete_all),
        null: false

      add :kind, :string, null: false
      add :note, :text
      add :declared_by_id, references(:users, on_delete: :nilify_all), null: false
      add :declared_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:manufacturer_serial_declarations, [:manufacturer_batch_id, :kind])
  end
end
