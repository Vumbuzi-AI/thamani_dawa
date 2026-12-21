defmodule ThamaniDawa.Repo.Migrations.AddPartnerKeyModesAndRequestLog do
  use Ecto.Migration

  # Partner keys are now live (td_live_) or test (td_test_) on the same base
  # URL. Existing tdp_ keys stay live. Every authenticated call is logged
  # against the key that made it, so the portal can show usage per key.
  def change do
    alter table(:partner_credentials) do
      add :mode, :string, null: false, default: "live"
      add :last_used_at, :utc_datetime
    end

    create table(:partner_api_requests) do
      add :credential_id, references(:partner_credentials, type: :uuid, on_delete: :delete_all),
        null: false

      add :integration_id, references(:partner_integrations, type: :uuid, on_delete: :delete_all),
        null: false

      add :mode, :string, null: false
      add :method, :string, null: false
      add :path, :string, null: false
      add :status, :integer, null: false
      add :inserted_at, :utc_datetime, null: false, default: fragment("now()")
    end

    create index(:partner_api_requests, [:credential_id, :inserted_at])
    create index(:partner_api_requests, [:integration_id, :inserted_at])
  end
end
