defmodule ThamaniDawaWeb.DistributorMobileUserPhoneTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawaWeb.UserAuth

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    prepay_allowance_fixture(distributor.organization_id, distributor, 100)
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(distributor)
    %{conn: conn, distributor: distributor}
  end

  test "create form shows an inline phone error and does not create an invalid user", %{
    conn: conn,
    distributor: distributor
  } do
    {:ok, view, _html} = live(conn, ~p"/distributor/mobile-users/new")

    assert has_element?(view, "#mobile_user_phone[type='tel']")

    html =
      view
      |> form("#distributor-mobile-user-form",
        mobile_user: %{
          name: "Bad Phone Packer",
          username: "bad.phone",
          email: "bad-phone@example.com",
          phone: "letters123"
        }
      )
      |> render_submit()

    assert html =~ "Enter a phone number using digits"

    refute Enum.any?(
             Distributor.list_mobile_users(distributor.organization_id),
             &(&1.name == "Bad Phone Packer")
           )
  end

  test "refresh reloads the mobile users table", %{conn: conn, distributor: distributor} do
    {:ok, view, _html} = live(conn, ~p"/distributor/mobile-users")

    mobile_user = mobile_user_fixture(distributor.organization_id)
    refute has_element?(view, "#mobile-user-actions-#{mobile_user.id}")

    html = view |> element("#refresh-distributor-mobile-users") |> render_click()

    assert has_element?(view, "#mobile-user-actions-#{mobile_user.id}")
    assert html =~ "Mobile users refreshed."
  end

  test "search narrows the table to matching users", %{conn: conn, distributor: distributor} do
    searchable = mobile_user_fixture(distributor.organization_id, %{"name" => "Searchable Sam"})
    other = mobile_user_fixture(distributor.organization_id, %{"name" => "Other Olive"})

    {:ok, view, _html} = live(conn, ~p"/distributor/mobile-users")

    assert has_element?(view, "#distributor-mobile-user-table-search")
    assert has_element?(view, "#distributor-mobile-user-table-search-form.is-full")
    refute has_element?(view, "#td-global-search")
    assert has_element?(view, "#mobile-user-actions-#{searchable.id}")
    assert has_element?(view, "#mobile-user-actions-#{other.id}")

    html =
      view
      |> form("#distributor-mobile-user-table-search-form", search: "searchable")
      |> render_change()

    assert html =~ "Searchable Sam"
    refute has_element?(view, "#mobile-user-actions-#{other.id}")

    html =
      view
      |> form("#distributor-mobile-user-table-search-form", search: "zzz-no-match")
      |> render_change()

    refute html =~ "Searchable Sam"
    assert html =~ "No mobile users match your search"

    view
    |> form("#distributor-mobile-user-table-search-form", search: "")
    |> render_change()

    assert has_element?(view, "#mobile-user-actions-#{searchable.id}")
    assert has_element?(view, "#mobile-user-actions-#{other.id}")
  end

  test "edit form rejects an invalid phone", %{conn: conn, distributor: distributor} do
    mobile_user = mobile_user_fixture(distributor.organization_id)
    {:ok, view, _html} = live(conn, ~p"/distributor/mobile-users/#{mobile_user.id}/edit")

    html =
      view
      |> form("#distributor-mobile-user-form",
        mobile_user: %{
          name: mobile_user.name,
          username: mobile_user.username,
          email: mobile_user.email,
          phone: "letters123"
        }
      )
      |> render_submit()

    assert html =~ "Enter a phone number using digits"

    assert Distributor.get_mobile_user!(distributor.organization_id, mobile_user.id).phone ==
             mobile_user.phone
  end

  test "home site options include each site GLN", %{conn: conn, distributor: distributor} do
    north = warehouse_fixture(distributor.organization_id, %{name: "North Warehouse"})

    {:ok, _view, html} = live(conn, ~p"/distributor/mobile-users/new")

    options = home_site_options(html)

    sites =
      distributor.organization_id
      |> Sites.list_sites()
      |> Enum.filter(&(Site.distribution?(&1) and &1.is_active))

    assert north.id in Enum.map(sites, & &1.id)
    assert length(sites) >= 2

    for site <- sites do
      assert [site.name, to_string(site.id), site.gln] in options
    end
  end

  defp home_site_options(html) do
    [json] =
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#mobile_user_site_id")
      |> LazyHTML.attribute("data-options")

    Jason.decode!(json)
  end
end
