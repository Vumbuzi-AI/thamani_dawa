defmodule ThamaniDawaWeb.ManufacturerMobileUserRefreshTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor

  test "resend PIN requires an in-app confirmation and cancellation changes nothing", %{
    conn: conn
  } do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        roles: [:admin, :manufacturer]
      })

    conn = log_in_user(conn, user)
    mobile_user = mobile_user_fixture(organization.id)
    original_hash = mobile_user.pin_hash
    {:ok, view, _} = live(conn, ~p"/manufacturer/mobile-users")
    refute has_element?(view, "[data-confirm]")
    render_click(view, "confirm_resend")

    assert Distributor.get_mobile_user!(mobile_user.organization_id, mobile_user.id).pin_hash ==
             original_hash

    view |> element("#resend-pin-#{mobile_user.id}") |> render_click()
    assert has_element?(view, "#resend-manufacturer-mobile-user-pin", mobile_user.email)
    assert has_element?(view, "#resend-manufacturer-mobile-user-pin", "signed out")

    assert Distributor.get_mobile_user!(mobile_user.organization_id, mobile_user.id).pin_hash ==
             original_hash

    view |> element("#resend-manufacturer-mobile-user-pin button", "Cancel") |> render_click()
    refute has_element?(view, "#resend-manufacturer-mobile-user-pin")

    assert Distributor.get_mobile_user!(mobile_user.organization_id, mobile_user.id).pin_hash ==
             original_hash

    view |> element("#resend-pin-#{mobile_user.id}") |> render_click()
    view |> element("#confirm-resend-manufacturer-mobile-user-pin") |> render_click()
    refute has_element?(view, "#resend-manufacturer-mobile-user-pin")
    assert render(view) =~ "A new PIN was emailed"

    refute Distributor.get_mobile_user!(mobile_user.organization_id, mobile_user.id).pin_hash ==
             original_hash
  end

  test "refresh reloads the mobile users table", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        roles: [:admin, :manufacturer]
      })

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/mobile-users")

    mobile_user = mobile_user_fixture(organization.id)
    refute has_element?(view, "#deactivate-mobile-user-#{mobile_user.id}")

    html = view |> element("#refresh-manufacturer-mobile-users") |> render_click()

    assert has_element?(view, "#deactivate-mobile-user-#{mobile_user.id}")
    assert html =~ "Mobile users refreshed."
  end

  test "lists manufacturing packers but not distributor-only accounts", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        roles: [:admin, :manufacturer]
      })

    packer =
      mobile_user_fixture(organization.id, %{
        "name" => "Plant Packer",
        "username" => "plant.packer"
      })

    _warehouse =
      mobile_user_fixture(organization.id, %{
        "name" => "Warehouse Receiver",
        "username" => "warehouse.recv",
        "capabilities" => ["dist.view", "dist.receive"]
      })

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/mobile-users")

    assert has_element?(view, "#deactivate-mobile-user-#{packer.id}")
    refute render(view) =~ "Warehouse Receiver"
    refute render(view) =~ "warehouse.recv"
  end

  test "permissions are summarised in the row and listed in a modal", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        roles: [:admin, :manufacturer]
      })

    packer =
      mobile_user_fixture(organization.id, %{
        "capabilities" => Catalog.default_mobile_capabilities(:manufacturer)
      })

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/mobile-users")

    count = length(packer.capabilities)
    assert has_element?(view, "#show-permissions-#{packer.id}", "#{count} permissions")
    refute has_element?(view, "#manufacturer-mobile-users", "Confirm dispatch")

    view |> element("#show-permissions-#{packer.id}") |> render_click()
    assert has_element?(view, "#mobile-user-permission-mfg_shipment_dispatch", "Confirm dispatch")

    view |> element("#edit-mobile-user-permissions") |> render_click()
    assert_patch(view, ~p"/manufacturer/mobile-users/#{packer.id}/edit")
    refute has_element?(view, "#mobile-user-permissions-modal")
    assert has_element?(view, "#manufacturer-mobile-user-modal-form")
  end

  test "search narrows the table to matching users", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        roles: [:admin, :manufacturer]
      })

    searchable =
      mobile_user_fixture(organization.id, %{
        "name" => "Searchable Sam",
        "username" => "searchable.sam",
        "email" => "searchable.sam@example.com",
        "phone" => "0712000111"
      })

    other =
      mobile_user_fixture(organization.id, %{
        "name" => "Other Olive",
        "username" => "other.olive",
        "email" => "other.olive@example.com",
        "phone" => "0712000222"
      })

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/mobile-users")

    assert has_element?(view, "#manufacturer-mobile-user-table-search")
    assert has_element?(view, "#manufacturer-mobile-user-table-search-form.is-full")
    refute has_element?(view, "#td-global-search")
    assert has_element?(view, "#deactivate-mobile-user-#{searchable.id}")
    assert has_element?(view, "#deactivate-mobile-user-#{other.id}")

    html =
      view
      |> form("#manufacturer-mobile-user-table-search-form", search: "0712000111")
      |> render_change()

    assert html =~ "Searchable Sam"
    refute has_element?(view, "#deactivate-mobile-user-#{other.id}")

    html =
      view
      |> form("#manufacturer-mobile-user-table-search-form", search: "zzz-no-match")
      |> render_change()

    refute html =~ "Searchable Sam"
    assert html =~ "No mobile users match your search"
    refute has_element?(view, "#empty-add-manufacturer-mobile-user")

    view
    |> form("#manufacturer-mobile-user-table-search-form", search: "")
    |> render_change()

    assert has_element?(view, "#deactivate-mobile-user-#{searchable.id}")
    assert has_element?(view, "#deactivate-mobile-user-#{other.id}")
  end

  test "create assigns every manufacturing mobile permission", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: site.id,
        roles: [:admin, :manufacturer]
      })

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/mobile-users/new")

    view
    |> form("#manufacturer-mobile-user-modal-form",
      mobile_user: %{
        name: "Full Caps Packer",
        username: "full.caps",
        email: "full-caps@example.com",
        phone: "0712000999"
      }
    )
    |> render_submit()

    mobile_user =
      organization.id
      |> Distributor.list_mobile_users(module: :manufacturer)
      |> Enum.find(&(&1.username == "full.caps"))

    assert mobile_user

    assert Enum.sort(mobile_user.capabilities) ==
             Catalog.default_mobile_capabilities(:manufacturer)
  end

  test "home site options include each site GLN", %{conn: conn} do
    organization = manufacturer_organization_fixture()
    plant = manufacturing_site_fixture(organization.id, %{name: "North Plant"})
    other = manufacturing_site_fixture(organization.id, %{name: "South Plant"})

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: plant.id,
        roles: [:admin, :manufacturer]
      })

    {:ok, _view, html} = live(log_in_user(conn, user), ~p"/manufacturer/mobile-users/new")

    options = home_site_options(html)

    assert [plant.name, to_string(plant.id), plant.gln] in options
    assert [other.name, to_string(other.id), other.gln] in options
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
