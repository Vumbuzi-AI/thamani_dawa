defmodule ThamaniDawa.Repo.Migrations.AddPackingConfirmationToManufacturerBatches do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_batches) do
      add :packing_confirmed_at, :utc_datetime
      add :packing_confirmed_by_id, references(:users, on_delete: :nilify_all)
    end
  end
end
