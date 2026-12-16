defmodule ThamaniDawaWeb.OrgDashboardSupplyChainLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    admin = user_fixture(%{organization_id: organization.id})
    %{conn: log_in_user(conn, admin), site: site}
  end

  test "a manufacturer org dashboard shows its sites, not revenue", %{conn: conn, site: site} do
    {:ok, view, _html} = live(conn, ~p"/org/dashboard")

    assert has_element?(view, "#site-overview-stats")
    assert has_element?(view, "#overview-site-#{site.id}")
    refute has_element?(view, "#admin-dashboard-stats")
  end

  test "earnings are not available to a manufacturer org", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/org/dashboard"}}} = live(conn, ~p"/org/earnings")
  end
end
