defmodule ThamaniDawa.Repo.Migrations.CreatePartnerIdempotencyKeys do
  use Ecto.Migration

  def change do
    create table(:partner_idempotency_keys) do
      add :integration_id, references(:partner_integrations, type: :uuid), null: false
      add :site_id, references(:sites), null: false
      add :operation, :string, null: false
      add :key, :string, null: false
      add :digest, :binary, null: false
      add :status, :integer, null: false
      add :body, :map, null: false
      add :location, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:partner_idempotency_keys, [:integration_id, :operation, :key],
             name: :partner_idempotency_scope_index
           )
  end
end
