alias ThamaniDawa.Accounts
alias ThamaniDawa.Repo
alias ThamaniDawa.Sites.Site
import Ecto.Query

admin_email = System.get_env("ADMIN_EMAIL", "gs1@gs1kenya.org")
site_name = System.get_env("SITE_NAME", "Test Distributor Site")

admin = Accounts.get_user_by_email(admin_email) || raise "No user #{admin_email}"
organization = Repo.get!(ThamaniDawa.Organizations.Organization, admin.organization_id)

unless :distributor in (organization.operating_models || []) do
  organization
  |> Ecto.Changeset.change(operating_models: (organization.operating_models || []) ++ [:distributor])
  |> Repo.update!()
end

site =
  Repo.one(
    from s in Site,
      where: s.organization_id == ^organization.id and s.name == ^site_name,
      limit: 1
  ) ||
    %Site{organization_id: organization.id}
    |> Site.default_changeset(
      %{name: site_name, activities: [:distribution], address: "Nairobi"},
      licences: :optional
    )
    |> Repo.insert!()

IO.puts("Distributor site #{site.name} (id #{site.id}) in #{organization.name}")
