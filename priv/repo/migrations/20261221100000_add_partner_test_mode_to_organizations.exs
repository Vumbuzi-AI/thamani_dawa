defmodule ThamaniDawa.Repo.Migrations.AddPartnerTestModeToOrganizations do
  use Ecto.Migration

  # Test mode is per account: while it is on, every Partner API call for the
  # organization runs as a test call (validated, GS1 simulated, rolled back),
  # whichever key or OAuth token made it.
  def change do
    alter table(:organizations) do
      add :partner_test_mode, :boolean, null: false, default: false
    end
  end
end
