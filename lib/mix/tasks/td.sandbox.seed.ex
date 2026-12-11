defmodule Mix.Tasks.Td.Sandbox.Seed do
  use Mix.Task

  import Ecto.Query

  alias ThamaniDawa.{Accounts, Environment, Gln, Organizations, Partners, Repo, Sites}
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Partners.Integration

  @shortdoc "Seed a sandbox deployment with a demo organization, user and partner keys"
  @moduledoc """
  Seeds a sandbox deployment (`TD_ENVIRONMENT=sandbox`) with one demo
  organization, two sites, a confirmed admin user, and a manufacturer and a
  distributor partner integration holding every grant their role allows.

      TD_ENVIRONMENT=sandbox TD_SANDBOX_PASSWORD=... mix td.sandbox.seed

  It refuses to run unless the environment is sandbox. Running it again reuses
  what exists and issues one new credential per integration. Credentials are
  printed once; store them straight away.

  The admin email defaults to `sandbox-admin@example.com`
  (`TD_SANDBOX_EMAIL`). The password comes from `TD_SANDBOX_PASSWORD`, or is
  generated and printed when unset (only when the user is first created).
  """

  @organization "Sandbox Pharma"
  @prefix "6160000"

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.start")

    unless Environment.sandbox?() do
      Mix.raise("Refusing to seed: TD_ENVIRONMENT is not sandbox.")
    end

    organization = organization!()
    sites = sites!(organization)
    user!(organization)

    for role <- [:manufacturer, :distributor] do
      integration = integration!(organization, role, sites)
      {:ok, token} = Partners.issue_credential(integration.id)
      Mix.shell().info("#{role} integration #{integration.id}: #{token}")
    end

    Mix.shell().info(
      "Organization #{organization.id}, sites #{Enum.map_join(sites, ",", & &1.id)}"
    )
  end

  defp organization! do
    case Repo.get_by(Organization, name: @organization) do
      nil ->
        {:ok, organization} =
          Organizations.create_organization(%{
            name: @organization,
            license_number: "SANDBOX-0001",
            operating_models: [:manufacturer, :distributor]
          })

        {:ok, _prefix} = Organizations.add_gs1_prefix(organization, %{prefix: @prefix})
        organization

      organization ->
        organization
    end
  end

  defp sites!(organization) do
    case Sites.list_sites(organization.id) do
      [] ->
        for {name, activities} <- [
              {"Sandbox plant", [:manufacturing]},
              {"Sandbox warehouse", [:distribution]}
            ] do
          {:ok, site} =
            Sites.create_site(organization.id, %{
              name: name,
              activities: activities,
              address: "Industrial Area, Nairobi",
              gln: Gln.generate!()
            })

          site
        end

      sites ->
        sites
    end
  end

  defp user!(organization) do
    email = System.get_env("TD_SANDBOX_EMAIL", "sandbox-admin@example.com")

    case Accounts.get_user_by_email(email) do
      nil ->
        {password, generated?} =
          case System.get_env("TD_SANDBOX_PASSWORD") do
            value when value in [nil, ""] -> {random_password(), true}
            value -> {value, false}
          end

        {:ok, user} =
          Accounts.register_user(
            organization.id,
            %{
              name: "Sandbox Admin",
              email: email,
              password: password,
              accepted_legal_terms: true
            },
            organization.operating_models
          )

        from(u in User, where: u.id == ^user.id)
        |> Repo.update_all(set: [confirmed_at: DateTime.utc_now(:second)])

        Mix.shell().info("Admin user #{email} created.")
        if generated?, do: Mix.shell().info("Generated password: #{password}")

      _user ->
        Mix.shell().info("Admin user #{email} already exists.")
    end
  end

  defp integration!(organization, role, sites) do
    existing =
      Repo.one(
        from i in Integration,
          where:
            i.organization_id == ^organization.id and i.role == ^role and i.namespace == "sandbox",
          limit: 1
      )

    existing ||
      case Partners.create_integration(organization.id, %{
             role: role,
             namespace: "sandbox",
             site_ids: for(site <- sites, activity(role) in site.activities, do: site.id),
             grants: Integration.allowed_grants(role)
           }) do
        {:ok, integration} -> integration
        {:error, reason} -> Mix.raise("Integration was not created: #{inspect(reason)}")
      end
  end

  defp activity(:manufacturer), do: :manufacturing
  defp activity(:distributor), do: :distribution

  defp random_password, do: 18 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
end
