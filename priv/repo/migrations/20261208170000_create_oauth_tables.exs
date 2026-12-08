defmodule ThamaniDawa.Repo.Migrations.CreateOauthTables do
  use Ecto.Migration

  # OAuth 2.1 for the API MCP server. Codes and tokens are stored only as
  # SHA-256 hashes.
  def change do
    create table(:oauth_clients, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :client_id, :string, null: false
      add :client_name, :string
      add :redirect_uris, {:array, :string}, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:oauth_clients, [:client_id])

    create table(:oauth_authorization_codes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :code_hash, :binary, null: false

      add :client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all),
        null: false

      add :user_id, references(:users, on_delete: :delete_all), null: false

      add :integration_id,
          references(:partner_integrations, type: :binary_id, on_delete: :delete_all),
          null: false

      add :redirect_uri, :text, null: false
      add :code_challenge, :string, null: false
      add :resource, :text, null: false
      add :grants, {:array, :string}, null: false
      add :expires_at, :utc_datetime, null: false
      add :used_at, :utc_datetime
      add :family_id, :binary_id
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:oauth_authorization_codes, [:code_hash])

    create table(:oauth_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :kind, :string, null: false
      add :token_hash, :binary, null: false
      add :family_id, :binary_id, null: false

      add :client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all),
        null: false

      add :user_id, references(:users, on_delete: :delete_all), null: false

      add :integration_id,
          references(:partner_integrations, type: :binary_id, on_delete: :delete_all),
          null: false

      add :resource, :text, null: false
      add :grants, {:array, :string}, null: false
      add :expires_at, :utc_datetime, null: false
      add :used_at, :utc_datetime
      add :revoked_at, :utc_datetime
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:oauth_tokens, [:token_hash])
    create index(:oauth_tokens, [:family_id])
  end
end
