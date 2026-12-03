defmodule ThamaniDawaWeb.ManufacturerMobileUserRefreshTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor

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
