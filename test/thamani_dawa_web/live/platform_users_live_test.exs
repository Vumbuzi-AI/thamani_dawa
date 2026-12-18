defmodule ThamaniDawaWeb.PlatformUsersLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures

  defp operator_fixture, do: user_fixture(%{email: "gs1@gs1kenya.org"})

  test "operator confirms account deletion", %{conn: conn} do
    operator = operator_fixture()
    target = staff_fixture()
    {:ok, view, _} = live(log_in_user(conn, operator), ~p"/admin/users")
    view |> element("#delete-user-#{target.id}") |> render_click()
    assert has_element?(view, "#delete-account-confirm")
    assert ThamaniDawa.Repo.get(ThamaniDawa.Accounts.User, target.id)
    view |> element("#confirm-delete-account") |> render_click()
    refute ThamaniDawa.Repo.get(ThamaniDawa.Accounts.User, target.id)
  end

  test "the GS1 operator sees every registered user", %{conn: conn} do
    operator = operator_fixture()
    other = user_fixture(%{name: "Wanjiku Pharmacy Admin"})

    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/users")

    assert has_element?(view, "#platform-users-overview")
    assert has_element?(view, "#platform-user-#{other.id}")
    assert has_element?(view, "#log-in-as-#{other.id}")
    refute has_element?(view, "#log-in-as-#{operator.id}")
  end

  test "seed demo accounts are hidden", %{conn: conn} do
    operator = operator_fixture()
    seed = user_fixture(%{email: "pharmacist@gmail.com"})

    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/users")

    refute has_element?(view, "#platform-user-#{seed.id}")
  end

  test "search narrows the list", %{conn: conn} do
    operator = operator_fixture()
    match = user_fixture(%{name: "Searchable Person"})
    miss = user_fixture(%{name: "Someone Else"})

    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/users?search=Searchable")

    assert has_element?(view, "#platform-user-#{match.id}")
    refute has_element?(view, "#platform-user-#{miss.id}")
  end

  test "other users cannot open the page", %{conn: conn} do
    admin = user_fixture()

    assert {:error, {:redirect, %{to: "/"}}} = live(log_in_user(conn, admin), ~p"/admin/users")
  end

  test "log in as switches the session and returning restores the operator", %{conn: conn} do
    operator = operator_fixture()
    target = user_fixture()

    conn = post(log_in_user(conn, operator), ~p"/admin/users/#{target.id}/impersonate")
    assert redirected_to(conn) =~ "/"

    conn = get(recycle_with_session(conn), ~p"/org/settings")
    assert conn.assigns.current_scope.user.id == target.id
    assert conn.assigns.impersonating_user.id == target.id
    assert html_response(conn, 200) =~ "impersonation-banner"

    # While viewing as someone else the operator page is off limits.
    conn = get(recycle_with_session(conn), ~p"/admin/users")
    assert redirected_to(conn) == "/"

    conn = delete(recycle_with_session(conn), ~p"/admin/impersonation")
    assert redirected_to(conn) == "/admin/users"

    conn = get(recycle_with_session(conn), ~p"/org/settings")
    assert conn.assigns.current_scope.user.id == operator.id
    assert is_nil(conn.assigns.impersonating_user)
  end

  test "non-operators cannot log in as someone", %{conn: conn} do
    admin = user_fixture()
    target = user_fixture()

    conn = post(log_in_user(conn, admin), ~p"/admin/users/#{target.id}/impersonate")
    assert redirected_to(conn) == "/"
  end

  test "superadmins cannot be impersonated", %{conn: conn} do
    operator = operator_fixture()
    superadmin = superadmin_fixture()

    conn = post(log_in_user(conn, operator), ~p"/admin/users/#{superadmin.id}/impersonate")
    assert redirected_to(conn) == "/admin/users"
  end

  test "the personal GS1 operator can edit their own organization and site here", %{conn: conn} do
    operator = operator_fixture()
    site = ThamaniDawa.ManufacturerFixtures.manufacturing_site_fixture(operator.organization_id)
    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/users")
    assert has_element?(view, "#edit-type-#{operator.id}")
    view |> element("#edit-type-#{operator.id}") |> render_click()
    assert has_element?(view, "#operator-healthcare-role-form")

    view
    |> form("#operator-healthcare-role-form",
      healthcare_role: %{site_id: site.id, role: "distributor"}
    )
    |> render_submit()

    assert ThamaniDawa.Organizations.get_organization!(operator.organization_id).operating_models ==
             [:distributor]

    assert ThamaniDawa.Repo.get!(ThamaniDawa.Sites.Site, site.id).activities == [:distribution]
  end

  test "the personal GS1 operator can edit another organization's site", %{conn: conn} do
    operator = operator_fixture()
    target = user_fixture()
    site = ThamaniDawa.ManufacturerFixtures.manufacturing_site_fixture(target.organization_id)
    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/users")
    view |> element("#edit-type-#{target.id}") |> render_click()

    view
    |> form("#operator-healthcare-role-form",
      healthcare_role: %{site_id: site.id, role: "distributor"}
    )
    |> render_submit()

    assert ThamaniDawa.Repo.get!(ThamaniDawa.Sites.Site, site.id).activities == [:distribution]

    audit =
      ThamaniDawa.Repo.get_by!(ThamaniDawa.AuditLog,
        table_name: "sites",
        record_id: site.id,
        action: "update"
      )

    assert audit.user_id == operator.id
    assert audit.organization_id == target.organization_id
  end

  test "other configured operators cannot edit organization types", %{conn: conn} do
    previous = Application.get_env(:thamani_dawa, :platform_operator_emails)

    Application.put_env(:thamani_dawa, :platform_operator_emails, [
      "other-operator@example.com" | previous
    ])

    on_exit(fn -> Application.put_env(:thamani_dawa, :platform_operator_emails, previous) end)
    operator = user_fixture(%{email: "other-operator@example.com"})
    target = user_fixture()
    site = ThamaniDawa.ManufacturerFixtures.manufacturing_site_fixture(target.organization_id)
    {:ok, view, _html} = live(log_in_user(conn, operator), ~p"/admin/users")
    refute has_element?(view, "#edit-type-#{target.id}")
    render_click(view, "edit_type", %{"id" => to_string(target.id)})
    refute has_element?(view, "#operator-healthcare-role-form")

    assert {:error, :unauthorized} =
             ThamaniDawa.Organizations.set_healthcare_role(
               ThamaniDawa.Accounts.Scope.for_user(operator),
               target.organization_id,
               site.id,
               "distributor"
             )

    assert ThamaniDawa.Repo.get!(ThamaniDawa.Sites.Site, site.id).activities == [:manufacturing]
  end

  defp recycle_with_session(conn) do
    session = Plug.Conn.get_session(conn)

    conn
    |> recycle()
    |> Plug.Test.init_test_session(session)
  end
end
