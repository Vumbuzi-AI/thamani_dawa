defmodule ThamaniDawa.Repo.Migrations.CreatePartnerIntegrationsAndCredentials do
  use Ecto.Migration

  def change do
    create table(:partner_integrations, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :organization_id, references(:organizations), null: false
      add :namespace, :string, null: false
      add :role, :string, null: false
      add :site_ids, {:array, :bigint}, null: false
      add :grants, {:array, :string}, null: false
      add :active, :boolean, default: true, null: false
      add :write_window, :bigint
      add :write_count, :integer, default: 0, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:partner_integrations, [:organization_id, :role, :namespace])

    create table(:partner_credentials, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :integration_id, references(:partner_integrations, type: :uuid), null: false
      add :secret_hash, :binary, null: false
      add :revoked_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:partner_credentials, [:integration_id])
  end
end
