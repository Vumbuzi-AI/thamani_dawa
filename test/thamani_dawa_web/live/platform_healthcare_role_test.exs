defmodule ThamaniDawaWeb.PlatformHealthcareRoleTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  test "superadmin can correct an organization and selected site", %{conn: conn} do
    org = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(org.id)
    conn = log_in_user(conn, superadmin_fixture())
    {:ok, view, _} = live(conn, "/platform/organizations/#{org.id}")
    assert has_element?(view, "#platform-healthcare-role-form")

    view
    |> form("#platform-healthcare-role-form",
      healthcare_role: %{site_id: site.id, role: "distributor"}
    )
    |> render_submit()

    assert Organizations.get_organization!(org.id).operating_models == [:distributor]
    assert Repo.get!(Site, site.id).activities == [:distribution]
  end

  test "changing one site retains access to the organization's other sites" do
    org = manufacturer_organization_fixture()
    first = manufacturing_site_fixture(org.id)
    other = manufacturing_site_fixture(org.id)

    assert {:ok, updated} =
             Organizations.set_healthcare_role(
               Scope.for_user(superadmin_fixture()),
               org.id,
               first.id,
               "distributor"
             )

    assert Enum.sort(updated.operating_models) == [:distributor, :manufacturer]
    assert Repo.get!(Site, other.id).activities == [:manufacturing]
  end

  test "organization admins cannot use the correction context" do
    admin = user_fixture()
    org = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(org.id)

    assert {:error, :unauthorized} =
             Organizations.set_healthcare_role(
               Scope.for_user(admin),
               org.id,
               site.id,
               "distributor"
             )

    assert Repo.get!(Site, site.id).activities == [:manufacturing]
  end

  test "a site belonging to another organization is rejected" do
    org = manufacturer_organization_fixture()
    other = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(other.id)

    assert {:error, :invalid_site} =
             Organizations.set_healthcare_role(
               Scope.for_user(superadmin_fixture()),
               org.id,
               site.id,
               "distributor"
             )

    assert Organizations.get_organization!(org.id).operating_models == [:manufacturer]
  end

  test "GS1 corrects a primary site misclassified during an earlier signup" do
    admin = user_fixture()
    org = Organizations.get_organization!(admin.organization_id)

    site =
      ThamaniDawa.SitesFixtures.site_fixture(%{organization_id: org.id, activities: [:pharmacy]})

    org |> Ecto.Changeset.change(gln: site.gln) |> Repo.update!()

    identity = %{
      sub: "gs1-primary",
      member_id: "primary-sync",
      api_key: "primary-key",
      sector: "Healthcare Distributor"
    }

    assert {:ok, _} = Organizations.connect_gs1(admin, identity)
    assert Repo.get!(Site, site.id).activities == [:distribution]
  end

  test "GS1 sign-in refreshes the sector even when the API key is unchanged" do
    admin = user_fixture()
    org = Organizations.get_organization!(admin.organization_id)
    site = manufacturing_site_fixture(org.id)

    identity = %{
      sub: "gs1-refresh",
      member_id: "sector-sync",
      api_key: "unchanged-key",
      sector: "Healthcare Manufacturer"
    }

    assert {:ok, _} = Organizations.connect_gs1(admin, identity)

    assert :ok =
             Organizations.refresh_gs1_connection(admin, %{
               identity
               | sector: "Healthcare Distributor"
             })

    assert Organizations.get_organization!(org.id).operating_models == [:distributor]
    assert Repo.get!(Site, site.id).activities == [:distribution]
  end
end
