defmodule ThamaniDawa.Repo.Migrations.AddManufacturingCompletionFields do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_batches) do
      add :manufacturing_completed_at, :utc_datetime
      add :manufacturing_completed_by_id, references(:users, on_delete: :nilify_all)
      add :completion_summary, :map
    end
  end
end
