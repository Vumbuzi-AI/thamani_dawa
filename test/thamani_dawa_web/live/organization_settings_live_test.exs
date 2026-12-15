defmodule ThamaniDawaWeb.OrganizationSettingsLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Organizations

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)

    %{conn: conn, distributor: distributor}
  end

  test "automatic mobile shipment approval is off by default and can be enabled", %{
    conn: conn,
    distributor: distributor
  } do
    {:ok, view, _html} = live(conn, ~p"/distributor/settings")

    refute has_element?(
             view,
             "#organization-auto-approve-distributor-shipments[checked]"
           )

    view
    |> form("#distributor-gs1-settings-form", %{
      "organization" => %{"auto_approve_distributor_shipments" => "true"}
    })
    |> render_submit()

    assert has_element?(view, "#organization-auto-approve-distributor-shipments[checked]")

    assert Organizations.get_organization!(distributor.organization_id).auto_approve_distributor_shipments
  end
end
