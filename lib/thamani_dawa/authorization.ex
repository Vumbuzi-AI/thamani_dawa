defmodule ThamaniDawa.Authorization do
  @moduledoc """
  Resolves and enforces per-user capabilities. Portal roles in `users.roles`
  keep governing routing; the capabilities held through an organization's
  roles govern what a user may actually do.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.{MobileSession, Scope, User}
  alias ThamaniDawa.AuditLog
  alias ThamaniDawa.Authorization.{Catalog, OrgRole, UserOrgRole}
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Repo

  @doc "Builds a scope with capabilities loaded fresh from the database."
  def scope_for_user(%User{} = user) do
    base = Scope.for_user(user)
    models = operating_models(user)
    capabilities = capabilities_for(user, base, models)

    %{base | capabilities: MapSet.new(capabilities), operating_models: models}
  end

  def scope_for_user(nil), do: nil

  defp operating_models(%User{organization_id: nil}), do: []

  defp operating_models(%User{organization: %Organization{} = organization}) do
    organization.operating_models || []
  end

  defp operating_models(%User{organization_id: organization_id}) do
    case Repo.one(
           from o in Organization, where: o.id == ^organization_id, select: o.operating_models
         ) do
      nil -> []
      models -> models || []
    end
  end

  defp capabilities_for(%User{roles: roles} = user, _scope, models) do
    cond do
      :superadmin in roles ->
        Catalog.keys()

      :admin in roles ->
        Catalog.admin_capabilities(models)

      true ->
        capabilities_from_roles(user)
    end
  end

  defp capabilities_from_roles(%User{} = user) do
    assignments =
      Repo.all(
        from ur in UserOrgRole,
          join: r in OrgRole,
          on: r.id == ur.org_role_id,
          where: ur.user_id == ^user.id and ur.organization_id == ^user.organization_id,
          preload: [org_role: r]
      )

    roles = Enum.map(assignments, & &1.org_role)

    roles
    |> Enum.flat_map(&OrgRole.capability_atoms/1)
    |> Catalog.expand()
  end

  @doc "Whether a scope holds a capability. Unknown keys are always denied."
  def can?(%Scope{user: %User{is_active: true}} = scope, capability) do
    case Catalog.normalize(capability) do
      nil -> false
      key -> MapSet.member?(scope.capabilities, key)
    end
  end

  def can?(_scope, _capability), do: false

  @doc "Authorizes a capability, returning `:ok` or `{:error, :forbidden}`."
  def authorize(scope, capability) do
    if can?(scope, capability), do: :ok, else: {:error, :forbidden}
  end

  @doc "Whether a packer holds a capability on the given mobile user record."
  def can_packer?(%{capabilities: capabilities}, capability) when is_list(capabilities) do
    case Catalog.normalize(capability) do
      nil -> false
      key -> key in Enum.map(capabilities, &Catalog.normalize/1)
    end
  end

  def can_packer?(_packer, _capability), do: false

  @doc "Authorizes a packer capability."
  def authorize_packer(packer, capability) do
    if can_packer?(packer, capability), do: :ok, else: {:error, :forbidden}
  end

  @doc "Records an activity with full actor, organization and before/after state."
  def audit_action(%Scope{} = scope, action, table_name, record_id, previous, new) do
    audit(scope, action, table_name, record_id, previous, new)
  end

  @doc "Records a packer's permission change using the request's audit actor."
  def audit_mobile_capabilities(%MobileUser{} = mobile_user, previous, new) do
    case Repo.get_audit_actor() do
      nil ->
        :ok

      %{user_id: user_id, organization_id: organization_id} ->
        %AuditLog{}
        |> AuditLog.changeset(%{
          user_id: user_id,
          organization_id: organization_id || mobile_user.organization_id,
          action: "mobile_capabilities_changed",
          table_name: "distributor_mobile_users",
          record_id: mobile_user.id,
          previous_state: %{capabilities: previous},
          new_state: %{capabilities: new}
        })
        |> Repo.insert!()

        :ok
    end
  end

  @doc "Records an export for auditing."
  def audit_export(%Scope{} = scope, action, record_id) do
    %AuditLog{}
    |> AuditLog.changeset(%{
      user_id: scope.user.id,
      organization_id: scope.organization_id,
      action: action,
      table_name: "exports",
      record_id: record_id
    })
    |> Repo.insert!()

    :ok
  end

  @doc "Lists an organization's roles with their member counts."
  def list_roles(organization_id) when is_integer(organization_id) do
    roles =
      Repo.all(
        from r in OrgRole,
          where: r.organization_id == ^organization_id,
          order_by: [asc: r.name],
          select: r
      )

    roles
    |> Repo.preload(:user_org_roles)
    |> Enum.map(fn role ->
      Map.put(role, :member_count, length(role.user_org_roles))
    end)
  end

  @doc "Gets a role within an organization."
  def get_role!(organization_id, role_id) do
    Repo.get_by!(OrgRole, id: role_id, organization_id: organization_id)
  end

  @doc "Creates a custom role. The actor may only grant capabilities they hold."
  def create_role(%Scope{} = scope, attrs) do
    with :ok <- authorize(scope, :org_roles_manage),
         {:ok, capabilities} <- grantable_capabilities(scope, attrs) do
      role =
        %OrgRole{}
        |> OrgRole.changeset(
          attrs
          |> Map.drop([:capabilities])
          |> Map.put("capabilities", capabilities)
        )
        |> Ecto.Changeset.put_change(:organization_id, scope.organization_id)
        |> Repo.audited_insert()

      case role do
        {:ok, created} ->
          audit(scope, "role_created", "org_roles", created.id, %{}, %{
            name: created.name,
            capabilities: created.capabilities
          })

          {:ok, created}

        error ->
          error
      end
    end
  end

  @doc "Edits a custom role, again limited to the actor's own capabilities."
  def update_role(%Scope{} = scope, %OrgRole{} = role, attrs) do
    with :ok <- authorize(scope, :org_roles_manage),
         {:ok, capabilities} <-
           grantable_capabilities(
             scope,
             Map.put_new(attrs, "capabilities", role_capability_strings(role))
           ) do
      previous = %{name: role.name, capabilities: role.capabilities}

      changeset =
        role
        |> OrgRole.changeset(Map.put(attrs, "capabilities", capabilities))
        |> Ecto.Changeset.put_change(:organization_id, scope.organization_id)

      case Repo.audited_update(changeset) do
        {:ok, updated} ->
          audit(scope, "role_updated", "org_roles", updated.id, previous, %{
            name: updated.name,
            capabilities: updated.capabilities
          })

          broadcast_role_members(updated)

          {:ok, updated}

        error ->
          error
      end
    end
  end

  @doc "Deletes a custom role. Protected presets cannot be deleted."
  def delete_role(%Scope{} = scope, %OrgRole{} = role) do
    with :ok <- authorize(scope, :org_roles_manage),
         false <- role.protected do
      previous = %{name: role.name, capabilities: role.capabilities}
      members = role_members(role)

      result =
        Repo.transaction(fn ->
          Repo.delete_all(from ur in UserOrgRole, where: ur.org_role_id == ^role.id)
          Repo.delete!(role)
        end)

      case result do
        {:ok, _} ->
          audit(scope, "role_deleted", "org_roles", role.id, previous, %{})
          Enum.each(members, &Accounts.broadcast_user_disconnect/1)
          {:ok, role}

        {:error, reason} ->
          {:error, reason}
      end
    else
      true -> {:error, :protected_role}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Replaces a user's org role assignments, with delegation and escalation checks."
  def assign_roles(%Scope{} = scope, %User{} = user, role_ids) when is_list(role_ids) do
    with :ok <- authorize(scope, :org_roles_manage),
         false <- scope.user.id == user.id,
         {:ok, roles} <- fetch_assignable_roles(scope, user, role_ids),
         :ok <- validate_roles_manager_not_lost(user, roles) do
      previous = assigned_role_names(user)

      result =
        Repo.transaction(fn ->
          Repo.delete_all(from ur in UserOrgRole, where: ur.user_id == ^user.id)
          Enum.each(roles, &insert_assignment(scope, user, &1))
          :ok
        end)

      case result do
        {:ok, :ok} ->
          new = Enum.map(roles, & &1.name)

          audit(scope, "role_assigned", "user_org_roles", user.id, %{roles: previous}, %{
            roles: new
          })

          MobileSession.revoke_user_sessions(user.id)
          Accounts.broadcast_user_disconnect(user.id)
          {:ok, user}

        {:error, reason} ->
          {:error, reason}
      end
    else
      true -> {:error, :cannot_edit_self}
      {:error, reason} -> {:error, reason}
    end
  end

  defp fetch_assignable_roles(%Scope{} = scope, %User{} = _user, role_ids) do
    ids =
      role_ids
      |> Enum.map(fn
        id when is_integer(id) -> id
        id when is_binary(id) -> String.to_integer(id)
        _other -> nil
      end)
      |> Enum.reject(&is_nil/1)

    roles =
      Repo.all(
        from r in OrgRole,
          where: r.organization_id == ^scope.organization_id and r.id in ^ids
      )

    cond do
      length(roles) != length(Enum.uniq(ids)) ->
        {:error, :invalid_role}

      Enum.any?(roles, &superadmin_role?/1) ->
        {:error, :superadmin_not_assignable}

      Enum.any?(roles, fn role ->
        not Enum.all?(OrgRole.capability_atoms(role), &can?(scope, &1))
      end) ->
        {:error, :cannot_grant_unheld_capability}

      true ->
        {:ok, roles}
    end
  end

  defp superadmin_role?(%OrgRole{name: name, preset_key: preset_key}) do
    String.contains?(String.downcase(name || ""), "superadmin") or
      preset_key in ["superadmin", "platform_superadmin"]
  end

  defp insert_assignment(%Scope{} = scope, %User{} = user, %OrgRole{} = role) do
    %UserOrgRole{}
    |> UserOrgRole.changeset(%{user_id: user.id, org_role_id: role.id})
    |> Ecto.Changeset.put_change(:organization_id, scope.organization_id)
    |> Repo.insert!()
  end

  defp validate_roles_manager_not_lost(%User{} = user, roles) do
    new_has_manager? =
      Enum.any?(roles, fn role -> :org_roles_manage in OrgRole.capability_atoms(role) end)

    cond do
      new_has_manager? -> :ok
      not user_has_capability?(user, :org_roles_manage) -> :ok
      other_roles_manager?(user) -> :ok
      true -> {:error, :last_roles_manager}
    end
  end

  defp user_has_capability?(%User{id: user_id, organization_id: organization_id}, capability) do
    assignments =
      Repo.all(
        from ur in UserOrgRole,
          join: r in OrgRole,
          on: r.id == ur.org_role_id,
          where: ur.user_id == ^user_id and ur.organization_id == ^organization_id,
          preload: [org_role: r]
      )

    assignments
    |> Enum.map(& &1.org_role)
    |> Enum.flat_map(&OrgRole.capability_atoms/1)
    |> Enum.member?(capability)
  end

  defp other_roles_manager?(%User{id: user_id, organization_id: organization_id}) do
    OrgRole
    |> join(:inner, [r], ur in UserOrgRole, on: ur.org_role_id == r.id)
    |> join(:inner, [r, ur], u in User, on: u.id == ur.user_id)
    |> where(
      [r, ur, u],
      ur.organization_id == ^organization_id and u.is_active == true and u.id != ^user_id
    )
    |> Repo.all()
    |> Enum.any?(fn role ->
      :org_roles_manage in OrgRole.capability_atoms(role)
    end)
  end

  @doc "IDs of the org roles currently assigned to a user."
  def assigned_role_ids(%User{id: user_id, organization_id: organization_id}) do
    Repo.all(
      from ur in UserOrgRole,
        where: ur.user_id == ^user_id and ur.organization_id == ^organization_id,
        select: ur.org_role_id
    )
  end

  defp assigned_role_names(%User{id: user_id, organization_id: organization_id}) do
    Repo.all(
      from ur in UserOrgRole,
        join: r in OrgRole,
        on: r.id == ur.org_role_id,
        where: ur.user_id == ^user_id and ur.organization_id == ^organization_id,
        select: r.name
    )
  end

  defp role_members(%OrgRole{id: role_id}) do
    Repo.all(from ur in UserOrgRole, where: ur.org_role_id == ^role_id, select: ur.user_id)
  end

  defp broadcast_role_members(%OrgRole{} = role) do
    members = role_members(role)
    Enum.each(members, &Accounts.broadcast_user_disconnect/1)
  end

  defp role_capability_strings(%OrgRole{capabilities: capabilities}), do: capabilities || []

  defp grantable_capabilities(%Scope{} = scope, attrs) do
    requested =
      (Map.get(attrs, "capabilities") || Map.get(attrs, :capabilities) || [])
      |> List.wrap()

    normalized = Enum.map(requested, &Catalog.normalize/1)

    if Enum.any?(normalized, &is_nil/1) do
      {:error, :unknown_capability}
    else
      capabilities =
        normalized
        |> Catalog.expand()
        |> Enum.map(&Catalog.key_string/1)

      if Enum.all?(normalized, &can?(scope, &1)) do
        {:ok, capabilities}
      else
        {:error, :cannot_grant_unheld_capability}
      end
    end
  end

  defp audit(%Scope{} = scope, action, table_name, record_id, previous, new) do
    %AuditLog{}
    |> AuditLog.changeset(%{
      user_id: scope.user.id,
      organization_id: scope.organization_id,
      action: action,
      table_name: table_name,
      record_id: record_id,
      previous_state: previous,
      new_state: new
    })
    |> Repo.insert!()

    :ok
  end
end
