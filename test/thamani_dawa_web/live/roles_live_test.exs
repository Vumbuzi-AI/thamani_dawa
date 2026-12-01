defmodule ThamaniDawaWeb.RolesLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.Authorization

  setup %{conn: conn} do
    organization = organization_fixture(%{operating_models: [:manufacturer, :distributor]})
    admin = user_fixture(%{organization_id: organization.id, roles: [:admin]})

    %{conn: log_in_user(conn, admin), organization: organization}
  end

  test "keeps permissions selected on hidden tabs when saving", %{
    conn: conn,
    organization: organization
  } do
    {:ok, view, _html} = live(conn, ~p"/org/roles/new")

    view
    |> form("#role-form", role: %{name: "Mixed", capabilities: ["mfg.view", "dist.view"]})
    |> render_change()

    view |> element("#role-tab-distribution") |> render_click()

    assert has_element?(
             view,
             "#role-panel-manufacturing.hidden\\! input[value='mfg.view'][checked]"
           )

    view |> form("#role-form") |> render_submit()

    role = Enum.find(Authorization.list_roles(organization.id), &(&1.name == "Mixed"))
    assert Enum.sort(role.capabilities) == ["dist.view", "mfg.view"]
  end

  test "opens the first tab that has a selected permission", %{
    conn: conn,
    organization: organization
  } do
    {:ok, admin_view, _html} = live(conn, ~p"/org/roles/new")

    admin_view
    |> form("#role-form", role: %{name: "Receiver", capabilities: ["dist.view"]})
    |> render_submit()

    role = Enum.find(Authorization.list_roles(organization.id), &(&1.name == "Receiver"))
    {:ok, view, _html} = live(conn, ~p"/org/roles/#{role.id}/edit")

    assert has_element?(view, "#role-tab-distribution.is-active")
  end

  test "deletes a role only after confirmation", %{conn: conn, organization: organization} do
    {:ok, view, _html} = live(conn, ~p"/org/roles/new")

    view
    |> form("#role-form", role: %{name: "Temporary", capabilities: ["mfg.view"]})
    |> render_submit()

    role = Enum.find(Authorization.list_roles(organization.id), &(&1.name == "Temporary"))

    view |> element("#delete-role-#{role.id}") |> render_click()
    assert has_element?(view, "#delete-role-modal")
    assert Authorization.get_role!(organization.id, role.id)

    view |> element("#confirm-delete-role") |> render_click()
    refute has_element?(view, "#delete-role-modal")
    refute has_element?(view, "#role-#{role.id}")
  end

  test "does not create a role without permissions", %{
    conn: conn,
    organization: organization
  } do
    {:ok, view, _html} = live(conn, ~p"/org/roles/new")

    view |> form("#role-form", role: %{name: "Empty"}) |> render_submit()

    assert has_element?(view, "#role-capabilities-error")
    refute Enum.any?(Authorization.list_roles(organization.id), &(&1.name == "Empty"))
  end

  test "does not remove every permission from an existing role", %{
    conn: conn,
    organization: organization
  } do
    {:ok, new_view, _html} = live(conn, ~p"/org/roles/new")

    new_view
    |> form("#role-form", role: %{name: "Viewer", capabilities: ["mfg.view"]})
    |> render_submit()

    role = Enum.find(Authorization.list_roles(organization.id), &(&1.name == "Viewer"))
    {:ok, view, _html} = live(conn, ~p"/org/roles/#{role.id}/edit")

    view |> form("#role-form", role: %{capabilities: [""]}) |> render_submit()

    assert has_element?(view, "#role-capabilities-error")
    assert Authorization.get_role!(organization.id, role.id).capabilities == ["mfg.view"]
  end

  test "redirects non-admins", %{organization: organization} do
    staff = staff_fixture(%{organization_id: organization.id, role: :pharmacist})

    assert {:error, {:redirect, _}} =
             build_conn() |> log_in_user(staff) |> live(~p"/org/roles")
  end
end
