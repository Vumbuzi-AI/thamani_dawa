defmodule ThamaniDawaWeb.ProductSiteAccessTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.SitesFixtures

  test "Headquarters hides Products and direct product links require a site", %{conn: conn} do
    admin = user_fixture()
    site_fixture(%{organization_id: admin.organization_id})
    conn = log_in_user(conn, admin)
    {:ok, view, _} = live(conn, ~p"/org/sites")
    refute has_element?(view, "#sidebar-aside a[href='/org/products']")

    for path <- [~p"/org/products", ~p"/org/products/new", ~p"/org/products/import"] do
      assert {:error, {:redirect, %{to: "/org/sites"}}} = live(conn, path)
    end
  end

  test "an individual pharmacy site offers Products", %{conn: conn} do
    admin = user_fixture()
    site = site_fixture(%{organization_id: admin.organization_id})
    admin = admin |> Ecto.Changeset.change(current_site_id: site.id) |> ThamaniDawa.Repo.update!()
    {:ok, view, _} = live(log_in_user(conn, admin), ~p"/org/products")
    assert has_element?(view, "#products")
    assert has_element?(view, "#sidebar-aside a[href='/org/products']")
  end
end
