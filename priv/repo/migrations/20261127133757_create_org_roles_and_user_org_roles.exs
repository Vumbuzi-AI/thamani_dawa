defmodule ThamaniDawa.Repo.Migrations.CreateOrgRolesAndUserOrgRoles do
  use Ecto.Migration

  def change do
    create table(:org_roles) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :preset_key, :string
      add :capabilities, {:array, :string}, null: false, default: []
      add :protected, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:org_roles, [:organization_id, :name])
    create index(:org_roles, [:organization_id, :preset_key])

    create table(:user_org_roles) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :org_role_id, references(:org_roles, on_delete: :delete_all), null: false
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:user_org_roles, [:user_id, :org_role_id])
    create index(:user_org_roles, [:organization_id, :user_id])
  end
end
