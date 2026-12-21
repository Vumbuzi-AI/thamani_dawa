defmodule ThamaniDawaWeb.UserManualLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  defp log_in(conn, user),
    do: conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(user)

  test "a distributor opens the manual from the sidebar", %{conn: conn} do
    conn = log_in(conn, distributor_user_fixture(%{roles: [:distributor]}))
    {:ok, view, _html} = live(conn, ~p"/distributor/manual")

    assert has_element?(view, "#user-manual")
    assert has_element?(view, "#manual-api-integration")

    assert has_element?(
             view,
             ~s(#manual-download-pdf[href="/distributor/manual/pdf"])
           )

    assert has_element?(view, "#manual-receive")
    assert has_element?(view, "#manual-mobile-app")
    assert has_element?(view, ~s(#sidebar-nav a[href="/distributor/manual"]))
  end

  test "a manufacturer sees the manufacturing sections", %{conn: conn} do
    conn = log_in(conn, manufacturer_user_fixture())
    {:ok, view, _html} = live(conn, ~p"/manufacturer/manual")

    assert has_element?(view, "#manual-aggregation")
    assert has_element?(view, "#manual-api-integration")

    assert has_element?(
             view,
             ~s(#manual-download-pdf[href="/manufacturer/manual/pdf"])
           )

    assert has_element?(view, "#manual-connections")
    refute has_element?(view, "#manual-receive")
  end

  test "an admin opens the Headquarters manual with the Partner API guide", %{conn: conn} do
    conn = log_in(conn, manufacturer_user_fixture(%{roles: [:admin]}))
    {:ok, view, _html} = live(conn, ~p"/org/manual")

    assert has_element?(view, "#manual-partner-api")
    assert has_element?(view, "#manual-partner-api-developers")
    assert has_element?(view, ~s(#manual-download-pdf[href="/org/manual/pdf"]))
  end
end
