defmodule ThamaniDawa.AccountsFixtures do
  @moduledoc """
  Test helpers for creating entities via `ThamaniDawa.Accounts`.
  """

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Authorization.{Catalog, OrgRole, UserOrgRole}
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawa.Repo

  def valid_user_email, do: "user#{System.unique_integer([:positive])}@example.com"
  def valid_user_password, do: "hello world!"
  def valid_user_name, do: "Test User #{System.unique_integer([:positive])}"

  def valid_user_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      name: valid_user_name(),
      email: valid_user_email(),
      password: valid_user_password(),
      accepted_legal_terms: true
    })
  end

  @doc """
  Creates an admin user under a fresh organization unless `organization_id`
  is given. Confirmed by default — this represents an already-set-up
  account for testing everything *other* than the signup/email-confirmation
  flow itself, which exercises `Accounts.register_user/3` directly instead.
  Pass `confirmed: false` to get the real, freshly-registered (unconfirmed)
  shape.
  """
  def user_fixture(attrs \\ %{}) do
    {confirmed?, attrs} = Map.pop(attrs, :confirmed, true)

    {organization_id, attrs} =
      Map.pop_lazy(attrs, :organization_id, fn ->
        OrganizationsFixtures.organization_fixture().id
      end)

    {:ok, user} =
      attrs
      |> valid_user_attributes()
      |> then(&Accounts.register_user(organization_id, &1))

    if confirmed?, do: confirm_user(user), else: user
  end

  defp confirm_user(user) do
    user
    |> Ecto.Changeset.change(confirmed_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update!()
  end

  def superadmin_fixture(attrs \\ %{}) do
    {:ok, user} = attrs |> valid_user_attributes() |> Accounts.create_platform_superadmin()
    user
  end

  @doc """
  Creates a staff user via the invite/accept-invite flow, defaulting to the
  `pharmacist` role. Pass `role:` (a single legacy role atom, translated to
  `roles:` — `:pharma_lab` becomes `[:pharmacist, :lab_technician]`),
  `organization_id:`, `invited_by_id:`, `site_id:` (a single site, for
  convenience), or `site_ids:` (a list, for multi-site staff) to override.
  """
  def staff_fixture(attrs \\ %{}) do
    {organization_id, attrs} =
      Map.pop_lazy(attrs, :organization_id, fn ->
        OrganizationsFixtures.organization_fixture().id
      end)

    {invited_by_id, attrs} = Map.pop(attrs, :invited_by_id, nil)
    {site_id, attrs} = Map.pop(attrs, :site_id, nil)
    {role, attrs} = Map.pop(attrs, :role, :pharmacist)

    invite_attrs =
      attrs
      |> Enum.into(%{name: valid_user_name(), email: valid_user_email(), roles: roles_for(role)})
      |> Map.put_new_lazy(:site_ids, fn -> if site_id, do: [site_id], else: [] end)

    {:ok, invited, _encoded_token} =
      Accounts.invite_user(organization_id, invited_by_id, invite_attrs)

    {:ok, user} =
      Accounts.accept_invite(invited, %{
        password: valid_user_password(),
        accepted_legal_terms: true
      })

    assign_legacy_capabilities(user)
    user
  end

  def assign_legacy_capabilities(%Accounts.User{id: user_id, organization_id: org_id} = user) do
    organization = Organizations.get_organization!(org_id)

    preset =
      if :admin in user.roles or :superadmin in user.roles,
        do: :organization_admin,
        else: :operator_legacy

    role = find_or_create_preset_role(org_id, preset, organization.operating_models)

    %UserOrgRole{}
    |> UserOrgRole.changeset(%{user_id: user_id, org_role_id: role.id})
    |> Ecto.Changeset.put_change(:organization_id, org_id)
    |> Repo.insert(on_conflict: :nothing)

    :ok
  end

  def find_or_create_preset_role(organization_id, preset, models) do
    name = Catalog.preset_label(preset)

    case Repo.get_by(OrgRole, organization_id: organization_id, name: name) do
      nil ->
        %OrgRole{}
        |> OrgRole.changeset(%{
          name: name,
          preset_key: Atom.to_string(preset),
          capabilities:
            preset
            |> Catalog.preset_capabilities(models)
            |> Enum.map(&Catalog.key_string/1)
        })
        |> Ecto.Changeset.put_change(:organization_id, organization_id)
        |> Ecto.Changeset.put_change(:protected, preset == :organization_admin)
        |> Repo.insert!()

      role ->
        role
    end
  end

  defp roles_for(:pharma_lab), do: [:pharmacist, :lab_technician]
  defp roles_for(role), do: [role]
end
