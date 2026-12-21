defmodule ThamaniDawa.Repo.Migrations.AllowIntegrationLevelIdempotencyKeys do
  use Ecto.Migration

  def change do
    alter table(:partner_idempotency_keys) do
      modify :site_id, :bigint, null: true, from: {:bigint, null: false}
    end

    create index(:partner_idempotency_keys, [:inserted_at])
  end
end
