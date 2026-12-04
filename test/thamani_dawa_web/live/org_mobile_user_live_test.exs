defmodule ThamaniDawaWeb.OrgMobileUserLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.UserAuth

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

  defp await_users(view) do
    render_async(view)
    view
  end

  defp with_gs1_key(admin) do
    {:ok, _organization} =
      admin.organization_id
      |> Organizations.get_organization!()
      |> Organizations.set_gs1_api_key("gs1-secret")

    admin
  end

  defp unique_username(prefix), do: "#{prefix}#{System.unique_integer([:positive])}"

  defp stub_user_by_username(username) do
    {:ok, body} = MemberApiStub.post_mobile_users("list", %{})
    users = body["mobile_users"]

    Enum.find(users, &(&1["username"] == username))
  end

  test "asks for a GS1 key when the organization has none", %{conn: conn} do
    {:ok, view, _html} = live(log_in(conn, user_fixture()), ~p"/org/mobile-users")

    assert has_element?(view, "#mobile-users-unconfigured")
    refute has_element?(view, "#new-mobile-user")
  end

  test "adds a manufacturing aggregation-only user through GS1", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("agg")

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users/new")

    view
    |> form("#mobile-user-modal-form",
      mobile_user: %{
        name: "Agg User",
        username: username,
        email: "#{username}@example.com",
        role: "manufacturing",
        access_scope: "aggregation_only"
      }
    )
    |> render_submit()

    user = stub_user_by_username(username)
    assert user["role"] == "manufacturing"
    assert user["access_scope"] == "aggregation_only"
    assert has_element?(view, "#mobile-user-#{user["id"]}")
  end

  test "a distribution user never gets aggregation-only access", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("dist")

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users/new")

    view
    |> form("#mobile-user-modal-form", mobile_user: %{role: "distribution"})
    |> render_change()

    refute has_element?(view, "#mobile-user-modal-form select[name='mobile_user[access_scope]']")

    view
    |> form("#mobile-user-modal-form",
      mobile_user: %{
        name: "Dist User",
        username: username,
        email: "#{username}@example.com",
        role: "distribution"
      }
    )
    |> render_submit()

    user = stub_user_by_username(username)
    assert user["role"] == "distribution"
    assert user["access_scope"] == "full"
  end

  test "shows GS1 validation errors on the form", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users/new")

    html =
      view
      |> form("#mobile-user-modal-form", mobile_user: %{name: "", username: "", email: ""})
      |> render_submit()

    assert html =~ "can&#39;t be blank"
    assert has_element?(view, "#mobile-user-modal-form")
  end

  test "resends a PIN and deactivates then reactivates a user", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("cycle")

    {:ok, %{"mobile_user" => %{"id" => id}}} =
      MemberApiStub.post_mobile_users("create", %{
        "name" => "Cycle User",
        "username" => username,
        "email" => "#{username}@example.com",
        "role" => "manufacturing"
      })

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users")

    view |> element("#resend-pin-#{id}") |> render_click()

    assert view |> element("#resend-pin-modal button", "Resend invite") |> render_click() =~
             "new PIN was emailed"

    view |> element("#deactivate-mobile-user-#{id}") |> render_click()
    view |> element("#deactivate-mobile-user-modal button", "Deactivate") |> render_click()
    assert has_element?(view, "#activate-mobile-user-#{id}")
    refute stub_user_by_username(username)["active"]

    view |> element("#activate-mobile-user-#{id}") |> render_click()
    assert has_element?(view, "#deactivate-mobile-user-#{id}")
  end

  test "shows a user who has not used their PIN as invite pending", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("pending")

    {:ok, %{"mobile_user" => %{"id" => id}}} =
      MemberApiStub.post_mobile_users("create", %{
        "name" => "Pending User",
        "username" => username,
        "email" => "#{username}@example.com",
        "role" => "manufacturing"
      })

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users")
    await_users(view)

    assert render(view) =~ "Invite pending"
    assert has_element?(view, "#mobile-user-#{id}", "Resend invite")
    refute has_element?(view, "#mobile-user-#{id}", "Resend PIN")
  end

  test "refresh reloads users created on GS1 after the page was loaded", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("late")

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users")

    {:ok, %{"mobile_user" => %{"id" => id}}} =
      MemberApiStub.post_mobile_users("create", %{
        "name" => "Late User",
        "username" => username,
        "email" => "#{username}@example.com",
        "role" => "manufacturing"
      })

    refute has_element?(view, "#mobile-user-#{id}")

    view |> element("#refresh-mobile-users") |> render_click()
    await_users(view)

    assert has_element?(view, "#mobile-user-#{id}")
    assert render(view) =~ "Mobile users refreshed."
  end

  test "search narrows the table to matching users", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()

    for {name, username} <- [{"Searchable Sam", "searchable.sam"}, {"Other Olive", "other.olive"}] do
      {:ok, _} =
        MemberApiStub.post_mobile_users("create", %{
          "name" => name,
          "username" => username,
          "email" => "#{username}@example.com",
          "role" => "manufacturing"
        })
    end

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users")

    assert has_element?(view, "#org-mobile-user-table-search")
    refute has_element?(view, "#td-global-search")

    html =
      view
      |> form("#org-mobile-user-table-search-form", search: "searchable")
      |> render_change()

    assert html =~ "Searchable Sam"
    refute html =~ "Other Olive"

    html =
      view
      |> form("#org-mobile-user-table-search-form", search: "nothing-matches-this")
      |> render_change()

    refute html =~ "Searchable Sam"
    assert html =~ "No mobile users match your search"

    html =
      view
      |> form("#org-mobile-user-table-search-form", search: "")
      |> render_change()

    assert html =~ "Searchable Sam"
    assert html =~ "Other Olive"
  end

  test "the static page shows a loading state when a GS1 key is set", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    conn = get(log_in(conn, admin), ~p"/org/mobile-users")
    html = html_response(conn, 200)

    assert html =~ "mobile-users-loading"
    refute html =~ "No mobile users yet"
  end

  test "a failed refresh keeps the users already on the page", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("keep")

    {:ok, %{"mobile_user" => %{"id" => id}}} =
      MemberApiStub.post_mobile_users("create", %{
        "name" => "Keep User",
        "username" => username,
        "email" => "#{username}@example.com",
        "role" => "manufacturing"
      })

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users")
    await_users(view)
    assert has_element?(view, "#mobile-user-#{id}")

    :ok = MemberApiStub.fail_next_mobile_user_list(:unavailable)
    view |> element("#refresh-mobile-users") |> render_click()
    await_users(view)

    assert has_element?(view, "#mobile-user-#{id}", "Keep User")
    assert has_element?(view, "#mobile-users-error", "Showing the last successfully loaded users")
  end

  test "a user just created stays on the page when the reload fails", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("created")

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users/new")
    await_users(view)

    :ok = MemberApiStub.fail_next_mobile_user_list(:unavailable)

    view
    |> form("#mobile-user-modal-form",
      mobile_user: %{
        name: "Created User",
        username: username,
        email: "#{username}@example.com",
        role: "manufacturing",
        access_scope: "full"
      }
    )
    |> render_submit()

    await_users(view)

    user = stub_user_by_username(username)
    assert has_element?(view, "#mobile-user-#{user["id"]}", "Created User")
    assert has_element?(view, "#mobile-users-error")
  end

  test "an edited name stays on the page when the reload fails", %{conn: conn} do
    admin = user_fixture() |> with_gs1_key()
    username = unique_username("rename")

    {:ok, %{"mobile_user" => %{"id" => id}}} =
      MemberApiStub.post_mobile_users("create", %{
        "name" => "Old Name",
        "username" => username,
        "email" => "#{username}@example.com",
        "role" => "manufacturing"
      })

    {:ok, view, _html} = live(log_in(conn, admin), ~p"/org/mobile-users")
    await_users(view)

    view |> element("#edit-mobile-user-#{id}") |> render_click()
    :ok = MemberApiStub.fail_next_mobile_user_list(:unavailable)

    view
    |> form("#mobile-user-modal-form",
      mobile_user: %{
        name: "Renamed User",
        username: username,
        email: "#{username}@example.com",
        role: "manufacturing"
      }
    )
    |> render_submit()

    await_users(view)

    assert has_element?(view, "#mobile-user-#{id}", "Renamed User")
    refute render(view) =~ "Old Name"
    assert has_element?(view, "#mobile-users-error")
  end

  test "merge_users keeps users added this session when GS1's list has not returned them" do
    listed = [%{"id" => "listed", "name" => "Listed"}]

    pending = [
      %{"id" => "listed", "name" => "Stale copy"},
      %{"id" => "new", "name" => "Just added"}
    ]

    merged = ThamaniDawaWeb.OrgMobileUserLive.Index.merge_users(listed, pending)

    assert Enum.map(merged, & &1["id"]) == ["listed", "new"]
    assert hd(merged)["name"] == "Listed"
  end
end
