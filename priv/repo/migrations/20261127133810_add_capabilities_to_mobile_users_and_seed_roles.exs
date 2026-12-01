defmodule ThamaniDawa.Repo.Migrations.AddCapabilitiesToMobileUsersAndSeedRoles do
  use Ecto.Migration

  alias ThamaniDawa.Authorization.Seed
  alias ThamaniDawa.Repo

  def up do
    alter table(:distributor_mobile_users) do
      add :capabilities, {:array, :string}, null: false, default: []
    end

    flush()

    Repo.query!(
      """
      SELECT id, operating_models FROM organizations
      WHERE $1 = ANY(operating_models) OR $2 = ANY(operating_models)
      """,
      ["distributor", "manufacturer"]
    ).rows
    |> Enum.map(fn [id, operating_models] -> %{id: id, operating_models: operating_models} end)
    |> Enum.each(&Seed.seed_organization/1)
  end

  def down do
    alter table(:distributor_mobile_users) do
      remove :capabilities
    end
  end
end
