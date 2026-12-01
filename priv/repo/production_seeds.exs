import Ecto.Query, warn: false

alias ThamaniDawa.Accounts
alias ThamaniDawa.Accounts.User
alias ThamaniDawa.Organizations.Organization
alias ThamaniDawa.Repo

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
        site_ids: []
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
    roles = Enum.uniq([:distributor | user.roles])

    user
    |> User.password_reset_changeset(%{password: password})
    |> Ecto.Changeset.put_change(:name, name)
    |> Ecto.Changeset.put_change(:roles, roles)
    |> Ecto.Changeset.put_change(:is_active, true)
    |> Repo.update!()

    IO.puts("Updated distributor #{email} in #{organization.name}")
end
