defmodule ThamaniDawa.Authorization.OrgRole do
  use Ecto.Schema
  import Ecto.Changeset

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Organizations.Organization

  schema "org_roles" do
    field :name, :string
    field :preset_key, :string
    field :capabilities, {:array, :string}, default: []
    field :protected, :boolean, default: false

    belongs_to :organization, Organization
    has_many :user_org_roles, ThamaniDawa.Authorization.UserOrgRole

    timestamps(type: :utc_datetime)
  end

  def changeset(role, attrs) do
    role
    |> cast(attrs, [:name, :preset_key, :capabilities])
    |> update_change(:capabilities, fn capabilities ->
      capabilities
      |> List.wrap()
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.map(&Catalog.key_string/1)
    end)
    |> validate_required([:name])
    |> validate_length(:name, max: 80)
    |> validate_capabilities()
    |> unique_constraint(:name, name: :org_roles_organization_id_name_index)
    |> foreign_key_constraint(:organization_id)
  end

  defp validate_capabilities(changeset) do
    capabilities = get_field(changeset, :capabilities) || []

    cond do
      capabilities == [] ->
        add_error(changeset, :capabilities, "Select at least one permission")

      Enum.all?(capabilities, &(Catalog.normalize(&1) != nil)) ->
        changeset

      true ->
        add_error(changeset, :capabilities, "contains an unknown permission")
    end
  end

  def capability_atoms(%__MODULE__{capabilities: capabilities}) when is_list(capabilities) do
    capabilities |> Enum.map(&Catalog.normalize/1) |> Enum.reject(&is_nil/1)
  end
end
