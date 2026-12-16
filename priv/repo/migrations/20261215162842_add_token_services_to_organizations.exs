defmodule ThamaniDawa.Repo.Migrations.AddTokenServicesToOrganizations do
  use Ecto.Migration

  # Which services an organization pays for with Thamani Dawa tokens. Every
  # organization starts on both; one that serialises with GS1 Kenya unticks
  # Serialisation in Settings → Billing.
  def change do
    alter table(:organizations) do
      add :token_services, {:array, :string},
        null: false,
        default: ["serialisation", "track_and_trace"]
    end
  end
end
