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

  test "organizations start on Serialisation + Track & Trace", %{conn: conn} do
    {:ok, view, _html} = live(conn, @billing)

    assert has_element?(view, "#token-services-serialisation[checked]")
    assert has_element?(view, "#token-services-track-and-trace[checked]")
    assert has_element?(view, "#token-services", "Serialisation + Track & Trace")
    assert has_element?(view, "#token-services", "minimum Prepay top-up is KES 5,000")
  end

  test "unticking Serialisation leaves Track & Trace only", %{conn: conn, org: org} do
    {:ok, view, _html} = live(conn, @billing)

    view
    |> element("#token-services-form")
    |> render_change(%{token_services: %{serialisation: "false", track_and_trace: "true"}})

    assert Organizations.get_organization!(org.id).token_services == [:track_and_trace]
    assert has_element?(view, "#token-services", "Track & Trace only")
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
