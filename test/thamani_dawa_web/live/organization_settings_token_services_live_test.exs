defmodule ThamaniDawaWeb.OrganizationSettingsTokenServicesLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawaWeb.UserAuth

  @billing "/manufacturer/settings?tab=billing"

  setup %{conn: conn} do
    org = OrganizationsFixtures.organization_fixture(%{operating_models: [:manufacturer]})

    user =
      AccountsFixtures.staff_fixture(%{organization_id: org.id, roles: [:admin, :manufacturer]})

    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)
    %{conn: conn, org: org}
  end

  test "pricing is available in the authenticated app", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/account/pricing")

    assert has_element?(view, "#pricing")
    assert has_element?(view, "#pricing-calculator")
    assert has_element?(view, "#pricing-manufacturer")
    assert has_element?(view, "#pricing-distributor")
    assert has_element?(view, "a[href='/account/pricing']")
    refute has_element?(view, "header.td-public-nav")
  end

  test "organizations start on Serialisation + Track & Trace", %{conn: conn} do
    {:ok, view, _html} = live(conn, @billing)

    assert has_element?(view, "#token-services-serialisation[checked]")
    assert has_element?(view, "#token-services-track-and-trace[checked]")
    refute has_element?(view, "#token-services-rates")
  end

  test "unticking Serialisation leaves Track & Trace only", %{conn: conn, org: org} do
    {:ok, view, _html} = live(conn, @billing)

    view
    |> element("#token-services-form")
    |> render_change(%{token_services: %{serialisation: "false", track_and_trace: "true"}})

    assert Organizations.get_organization!(org.id).token_services == [:track_and_trace]
    refute has_element?(view, "#token-services-serialisation[checked]")
    assert has_element?(view, "#token-services-track-and-trace[checked]")
    refute has_element?(view, "#token-services-tnt-off")
  end

  test "at least one service stays selected", %{conn: conn, org: org} do
    {:ok, view, _html} = live(conn, @billing)

    view
    |> element("#token-services-form")
    |> render_change(%{token_services: %{serialisation: "false", track_and_trace: "false"}})

    assert Organizations.get_organization!(org.id).token_services == [
             :serialisation,
             :track_and_trace
           ]
  end
end
