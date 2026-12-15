defmodule ThamaniDawaWeb.PricingLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  test "visitors must log in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/pricing")
  end

  test "organization users see pricing inside their sidebar", %{conn: conn} do
    {:ok, view, _html} = live(log_in_user(conn, user_fixture()), ~p"/pricing")

    assert has_element?(view, "#pricing-download[href='/pricing/download']")
    assert has_element?(view, "#sidebar-shell #pricing")
    assert has_element?(view, "#sidebar-nav a[href='/org/sites']")
    assert has_element?(view, "#nav-group-items-account a[href='/pricing']")
    refute has_element?(view, "header.td-public-nav")
    refute has_element?(view, "#footer-theme")
  end

  test "manufacturer users keep their portal navigation", %{conn: conn} do
    {:ok, view, _html} = live(log_in_user(conn, manufacturer_user_fixture()), ~p"/pricing")

    assert has_element?(view, "#sidebar-shell #pricing")
    assert has_element?(view, "#sidebar-nav a[href='/manufacturer/products']")
    assert has_element?(view, "#nav-group-items-account a[href='/pricing']")
  end
end
