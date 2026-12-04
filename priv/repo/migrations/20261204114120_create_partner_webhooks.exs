defmodule ThamaniDawa.Repo.Migrations.CreatePartnerWebhooks do
  use Ecto.Migration

  def change do
    create table(:partner_webhook_endpoints, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :integration_id, references(:partner_integrations, type: :uuid, on_delete: :delete_all),
        null: false

      add :url, :text, null: false
      # Encrypted at rest (Cloak); needed in clear to sign deliveries.
      add :secret, :binary, null: false
      add :event_types, {:array, :string}, null: false
      add :active, :boolean, null: false, default: true
      add :disabled_reason, :string
      timestamps(type: :utc_datetime)
    end

    create index(:partner_webhook_endpoints, [:integration_id])

    create table(:partner_webhook_deliveries, primary_key: false) do
      add :id, :uuid, primary_key: true

      add :endpoint_id,
          references(:partner_webhook_endpoints, type: :uuid, on_delete: :delete_all),
          null: false

      # Stable across endpoints and retries: receivers deduplicate on it.
      add :event_id, :uuid, null: false
      add :event_type, :string, null: false
      add :payload, :map, null: false
      add :state, :string, null: false, default: "pending"
      add :attempts, :integer, null: false, default: 0
      add :last_status, :integer
      add :last_error, :string
      add :delivered_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:partner_webhook_deliveries, [:endpoint_id, :inserted_at])
    create unique_index(:partner_webhook_deliveries, [:endpoint_id, :event_id])

    # The job sweep remembers the last state it announced for each job.
    alter table(:partner_jobs) do
      add :notified_state, :string
    end

    create index(:partner_jobs, [:inserted_at],
             where: "notified_state IS NULL OR notified_state = 'needs_review'"
           )
  end
end
