defmodule ThamaniDawa.Repo.Migrations.AddGs1MemberIdToOrganizations do
  use Ecto.Migration

  def change do
    alter table(:organizations) do
      add :gs1_member_id, :string
    end

    create unique_index(:organizations, [:gs1_member_id])
  end
end
