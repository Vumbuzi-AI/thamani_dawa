defmodule ThamaniDawa.Repo.Migrations.AddEpcisPausedToOrganizations do
  use Ecto.Migration

  def change do
    alter table(:organizations) do
      add :epcis_paused, :map, default: %{}, null: false
    end
  end
end
