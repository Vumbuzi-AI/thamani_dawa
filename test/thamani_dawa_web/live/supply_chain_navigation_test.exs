defmodule ThamaniDawaWeb.SupplyChainNavigationTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  for model <- [:distributor, :manufacturer] do
    @model model

    test "#{model} organization hides and blocks supplier and requisition flows", %{conn: conn} do
      organization = organization_fixture(%{operating_models: [@model]})
      admin = user_fixture(%{organization_id: organization.id})
      site_fixture(%{organization_id: organization.id})
      site_fixture(%{organization_id: organization.id})
      conn = log_in_user(conn, admin)

      {:ok, view, _html} = live(conn, "/org/sites")

      refute has_element?(view, "a[href='/org/suppliers']")
      refute has_element?(view, "a[href='/org/requisitions']")

      for path <- [
            "/org/suppliers",
            "/org/suppliers/new",
            "/org/suppliers/1/edit",
            "/org/requisitions",
            "/org/requisitions/1",
            "/org/requisitions/1/review",
            "/org/requisitions/1/reject",
            "/org/requisitions/1/fulfill"
          ] do
        assert {:error, {:redirect, %{to: "/org/dashboard"}}} = live(conn, path)
      end
    end
  end
end
