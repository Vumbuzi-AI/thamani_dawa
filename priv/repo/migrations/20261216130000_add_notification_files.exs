defmodule ThamaniDawa.Repo.Migrations.AddNotificationFiles do
  use Ecto.Migration

  def change do
    alter table(:notification_deliveries) do
      add :event_key, :string
      add :attempts, :integer, null: false, default: 0
      remove :files, {:array, :map}, null: false, default: []
    end

    create unique_index(:notification_deliveries, [:rule_id, :event_key])

    create table(:notification_files) do
      add :delivery_id, references(:notification_deliveries, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :content_type, :string, null: false
      add :body, :binary, null: false
      add :byte_size, :integer, null: false
      add :downloaded_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:notification_files, [:delivery_id])
  end
end
