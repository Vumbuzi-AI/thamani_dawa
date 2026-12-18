defmodule ThamaniDawa.Repo.Migrations.CreateNotificationRules do
  use Ecto.Migration

  def change do
    create table(:notification_rules) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :trigger, :string, null: false
      add :grouping, :string
      add :all_products, :boolean, null: false, default: true
      add :product_ids, {:array, :integer}, null: false, default: []
      add :recipients, {:array, :string}, null: false, default: []
      add :attach_csv, :boolean, null: false, default: true
      add :attach_pdf, :boolean, null: false, default: false
      add :message, :text
      add :status, :string, null: false, default: "draft"
      add :created_by_id, references(:users, on_delete: :nilify_all)
      add :updated_by_id, references(:users, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:notification_rules, [:organization_id, :trigger, :status])

    create table(:notification_deliveries) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :rule_id, references(:notification_rules, on_delete: :nilify_all)
      add :trigger, :string, null: false
      add :event_ref, :map, null: false, default: %{}
      add :recipients, {:array, :string}, null: false, default: []
      add :subject, :string
      add :status, :string, null: false, default: "queued"
      add :error, :text
      add :files, {:array, :map}, null: false, default: []
      add :token_hash, :binary
      add :link_expires_at, :utc_datetime
      add :link_revoked_at, :utc_datetime
      add :sent_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create index(:notification_deliveries, [:organization_id, :inserted_at])
    create index(:notification_deliveries, [:rule_id])
    create unique_index(:notification_deliveries, [:token_hash])
  end
end
