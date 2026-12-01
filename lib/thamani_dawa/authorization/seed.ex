defmodule ThamaniDawa.Authorization.Seed do
  @moduledoc "Creates the default organization roles and mobile-user capabilities."

  import Ecto.Query

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Authorization.{Catalog, OrgRole, UserOrgRole}
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Repo

  def seed_organization(%{id: id, operating_models: operating_models}) do
    organization = %{id: id, operating_models: operating_models || []}
    models = organization.operating_models || []

    roles =
      Map.new(Catalog.preset_keys_for(models), fn preset ->
        capabilities =
          Enum.map(Catalog.preset_capabilities(preset, models), &Catalog.key_string/1)

        attrs = %{
          name: Catalog.preset_label(preset),
          preset_key: Atom.to_string(preset),
          capabilities: capabilities
        }

        changeset =
          %OrgRole{}
          |> OrgRole.changeset(attrs)
          |> Ecto.Changeset.put_change(:organization_id, organization.id)
          |> Ecto.Changeset.put_change(:protected, preset == :organization_admin)

        role =
          case Repo.insert(changeset, on_conflict: :nothing) do
            {:ok, %OrgRole{id: id} = inserted} when is_integer(id) -> inserted
            _other -> Repo.get_by!(OrgRole, organization_id: organization.id, name: attrs.name)
          end

        {preset, role}
      end)

    assign_users(organization, roles)
    seed_packers(organization)
  end

  defp assign_users(%{id: organization_id}, roles) do
    admin_role = Map.get(roles, :organization_admin)
    legacy_role = Map.get(roles, :operator_legacy)

    users = Repo.all(from(u in User, where: u.organization_id == ^organization_id))

    Enum.each(users, fn user ->
      cond do
        :admin in user.roles and admin_role ->
          assign(organization_id, user.id, admin_role.id)

        (:manufacturer in user.roles or :distributor in user.roles) and legacy_role ->
          assign(organization_id, user.id, legacy_role.id)

        true ->
          :ok
      end
    end)
  end

  defp assign(organization_id, user_id, role_id) do
    %UserOrgRole{}
    |> UserOrgRole.changeset(%{user_id: user_id, org_role_id: role_id})
    |> Ecto.Changeset.put_change(:organization_id, organization_id)
    |> Repo.insert(on_conflict: :nothing)
  end

  defp seed_packers(%{id: organization_id, operating_models: models}) do
    trading? =
      Enum.any?(models, fn model ->
        model in [:manufacturer, "manufacturer", :distributor, "distributor"]
      end)

    if trading? do
      capabilities =
        Enum.map(Catalog.preset_capabilities(:packer_full, models), &Catalog.key_string/1)

      Repo.update_all(
        from(m in MobileUser,
          where: m.organization_id == ^organization_id and m.capabilities == []
        ),
        set: [capabilities: capabilities]
      )
    else
      :ok
    end
  end
end
