defmodule ThamaniDawa.Repo.Migrations.AddSourceAndSyncedAtToManufacturerBatches do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_batches) do
      add :source, :string, null: false, default: "app"
      add :synced_at, :utc_datetime
    end
  end
end
