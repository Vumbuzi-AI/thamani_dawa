defmodule ThamaniDawa.Repo.Migrations.AddWebhookSecretRotation do
  use Ecto.Migration

  def change do
    alter table(:partner_webhook_endpoints) do
      add :previous_secret, :binary
      add :previous_secret_expires_at, :utc_datetime
    end
  end
end
