defmodule ThamaniDawa.Authorization.UserOrgRole do
  use Ecto.Schema
  import Ecto.Changeset

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Authorization.OrgRole
  alias ThamaniDawa.Organizations.Organization

  schema "user_org_roles" do
    belongs_to :user, User
    belongs_to :org_role, OrgRole
    belongs_to :organization, Organization

    timestamps(type: :utc_datetime)
  end

  def changeset(assignment, attrs) do
    assignment
    |> cast(attrs, [:user_id, :org_role_id])
    |> validate_required([:user_id, :org_role_id])
    |> unique_constraint(:org_role_id, name: :user_org_roles_user_id_org_role_id_index)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:org_role_id)
  end
end
