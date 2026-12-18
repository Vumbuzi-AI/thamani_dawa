defmodule ThamaniDawa.Accounts.Scope do
  @moduledoc """
  The execution scope for the current request/session: which user is signed
  in, and which organization their data is confined to. Every context
  function that touches tenant data takes a scope (or its `organization_id`)
  as its first argument and filters on it — see `ThamaniDawa.Organizations`.
  """

  alias ThamaniDawa.Accounts.User

  defstruct user: nil,
            organization_id: nil,
            current_site_id: nil,
            capabilities: MapSet.new(),
            operating_models: [],
            crm_team?: false

  @doc "Builds a scope for the given user, nil if there is no user."
  def for_user(%User{roles: [:superadmin]} = user) do
    %__MODULE__{
      user: %{user | sites: []},
      organization_id: nil,
      current_site_id: nil
    }
  end

  def for_user(%User{} = user) do
    %__MODULE__{
      user: user,
      organization_id: user.organization_id,
      current_site_id: user.current_site_id
    }
  end

  def for_user(nil), do: nil

  @doc "Whether the signed-in user holds the given role (§7). A user may hold several."
  def role?(%__MODULE__{user: %User{roles: roles}}, wanted_role), do: wanted_role in roles
  def role?(_scope, _wanted_role), do: false

  @doc """
  Whether the signed-in user is an org admin (§7) whose account is still active
  """
  def admin?(%__MODULE__{user: %User{is_active: true}} = scope), do: role?(scope, :admin)
  def admin?(_scope), do: false

  @doc "Whether the signed-in user is an active platform superadmin, not an organization admin."
  def superadmin?(%__MODULE__{user: %User{roles: roles, is_active: true}}),
    do: :superadmin in roles

  def superadmin?(_scope), do: false

  @doc """
  Whether the signed-in user is a platform operator: an active account whose
  email is listed in `:platform_operator_emails`. Operators can list every
  registered user and log in as them.
  """
  def platform_operator?(%__MODULE__{user: %User{is_active: true} = user}),
    do: User.platform_operator?(user)

  def platform_operator?(_scope), do: false

  @doc "Whether this is a platform superadmin or the personal GS1 operator account allowed to correct healthcare types."
  def healthcare_type_editor?(scope),
    do: superadmin?(scope) or personal_gs1_operator?(scope)

  defp personal_gs1_operator?(%__MODULE__{user: %User{email: email}} = scope)
       when is_binary(email) do
    platform_operator?(scope) and String.downcase(email) == "gs1@gs1kenya.org"
  end

  defp personal_gs1_operator?(_scope), do: false

  @doc """
  Whether the signed-in user may use the GS1 CRM (`/admin/crm`): a platform
  operator, or staff of an operator's organization. `crm_team?` is filled in
  for browser sessions by `ThamaniDawaWeb.UserAuth`.
  """
  def crm_access?(%__MODULE__{user: %User{is_active: true}} = scope),
    do: scope.crm_team? or platform_operator?(scope)

  def crm_access?(_scope), do: false

  @doc "Whether the signed-in user is a pharmacist (§7)."
  def pharmacist?(scope), do: role?(scope, :pharmacist)

  @doc "Whether the signed-in user is a lab technician (§7)."
  def lab_technician?(scope), do: role?(scope, :lab_technician)

  @doc """
  Whether the signed-in user holds both the pharmacist and lab technician
  roles (§7). Combined staff work across both operational portals.
  """
  def pharma_lab?(scope), do: pharmacist?(scope) and lab_technician?(scope)

  @doc "Whether the signed-in user is a distributor."
  def distributor?(scope), do: role?(scope, :distributor)

  @doc """
  Whether the signed-in user can enter the distributor portal: an active
  user holding the distributor role — admins are exempt (they administer
  every operation of the organization, §7). The organization's operating
  model is checked separately by `ThamaniDawaWeb.Portals` since it needs a
  database read.
  """
  def distributor_access?(%__MODULE__{user: %User{is_active: true}} = scope),
    do: distributor?(scope) or admin?(scope)

  def distributor_access?(_scope), do: false

  @doc "Whether the signed-in user is a manufacturer."
  def manufacturer?(scope), do: role?(scope, :manufacturer)

  @doc """
  Whether the signed-in user can enter the manufacturer portal: an active
  user holding the manufacturer role — admins are exempt (they administer
  every operation of the organization, §7). The organization's operating
  model is checked separately by `ThamaniDawaWeb.Portals` since it needs a
  database read.
  """
  def manufacturer_access?(%__MODULE__{user: %User{is_active: true}} = scope),
    do: manufacturer?(scope) or admin?(scope)

  def manufacturer_access?(_scope), do: false

  @doc """
  Whether the signed-in user can enter the pharmacy portal: an admin or a
  pharmacist (combined pharmacy/lab staff hold the pharmacist role too).
  """
  def pharmacy_access?(scope), do: admin?(scope) or pharmacist?(scope)

  @doc """
  Whether the signed-in user can enter the lab portal: an admin or a lab
  technician (combined pharmacy/lab staff hold the lab technician role too).
  """
  def lab_access?(scope), do: admin?(scope) or lab_technician?(scope)
end
