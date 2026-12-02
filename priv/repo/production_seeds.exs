import Ecto.Query, warn: false

alias ThamaniDawa.Accounts
alias ThamaniDawa.Accounts.User
alias ThamaniDawa.Organizations.Organization
alias ThamaniDawa.Repo
alias ThamaniDawa.Sites.Site

organization_name =
  System.get_env("SEED_DISTRIBUTOR_ORGANIZATION", "Test GS1 company Ltd")
  |> String.trim()

email =
  System.get_env("SEED_DISTRIBUTOR_EMAIL", "distributor@gmail.com")
  |> String.trim()
  |> String.downcase()

name =
  System.get_env("SEED_DISTRIBUTOR_NAME", "David Mwangi")
  |> String.trim()

password =
  case System.get_env("SEED_DISTRIBUTOR_PASSWORD") do
    value when is_binary(value) ->
      case String.trim(value) do
        "" -> raise "SEED_DISTRIBUTOR_PASSWORD must not be blank"
        password -> password
      end

    nil ->
      raise "SEED_DISTRIBUTOR_PASSWORD is required"
  end

organization =
  Repo.one!(
    from organization in Organization,
      where: fragment("lower(?)", organization.name) == ^String.downcase(organization_name)
  )

site_name =
  System.get_env("SEED_DISTRIBUTOR_SITE", "Test Distributor Site")
  |> String.trim()

organization =
  if :distributor in (organization.operating_models || []) do
    organization
  else
    organization
    |> Ecto.Changeset.change(operating_models: organization.operating_models ++ [:distributor])
    |> Repo.update!()
  end

site =
  case Repo.one(
         from site in Site,
           where: site.organization_id == ^organization.id,
           where: fragment("lower(?)", site.name) == ^String.downcase(site_name)
       ) do
    nil ->
      %Site{organization_id: organization.id}
      |> Site.default_changeset(
        %{name: site_name, activities: [:distribution], address: "Nairobi"},
        licences: :optional
      )
      |> Repo.insert!()

    %Site{} = site ->
      site
  end

IO.puts("Distributor site #{site.name} (id #{site.id}) in #{organization.name}")

admin =
  Repo.one!(
    from user in User,
      where: user.organization_id == ^organization.id,
      where: user.is_active,
      where: ^:admin in user.roles,
      order_by: [asc: user.id],
      limit: 1
  )

case Accounts.get_user_by_email(email) do
  nil ->
    {:ok, invited, _token} =
      Accounts.invite_user(organization.id, admin.id, %{
        name: name,
        email: email,
        roles: [:distributor],
        site_ids: [site.id]
      })

    {:ok, _user} =
      Accounts.accept_invite(invited, %{
        password: password,
        accepted_legal_terms: true
      })

    IO.puts("Created distributor #{email} in #{organization.name}")

  %User{organization_id: organization_id} when organization_id != organization.id ->
    raise "#{email} already belongs to another organization"

  %User{} = user ->
    user = Repo.preload(user, :sites)
    roles = Enum.uniq([:distributor | user.roles])

    user
    |> User.password_reset_changeset(%{password: password})
    |> Ecto.Changeset.put_assoc(:sites, Enum.uniq_by([site | user.sites], & &1.id))
    |> Ecto.Changeset.put_change(:current_site_id, user.current_site_id || site.id)
    |> Ecto.Changeset.put_change(:name, name)
    |> Ecto.Changeset.put_change(:roles, roles)
    |> Ecto.Changeset.put_change(:is_active, true)
    |> Repo.update!()

    IO.puts("Updated distributor #{email} in #{organization.name}")
end
