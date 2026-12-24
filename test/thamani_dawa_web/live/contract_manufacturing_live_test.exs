defmodule ThamaniDawaWeb.ContractManufacturingLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.ContractManufacturers
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Sites

  setup do
    organization = manufacturer_organization_fixture()
    {:ok, organization} = Organizations.set_gs1_api_key(organization, "owner-token")
    admin = user_fixture(%{organization_id: organization.id})
    body = "890123400000"
    gln = body <> Integer.to_string(Sscc.mod10_check_digit(body))
    %{organization: organization, admin: admin, gln: gln}
  end

  test "settings adds a manufacturer by GLN only", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/settings?tab=contract-manufacturers")

    view |> element("#open-add-contract-manufacturer") |> render_click()

    refute has_element?(
             view,
             "#contract-manufacturer-form input[name='contract_manufacturer[gcp]']"
           )

    view
    |> form("#contract-manufacturer-form", contract_manufacturer: %{gln: gln})
    |> render_submit()

    render_async(view)

    [manufacturer] = ContractManufacturers.list(organization.id)
    assert manufacturer.gln == gln
    assert manufacturer.name == "Test Licensee"
    assert has_element?(view, "#contract-manufacturer-#{manufacturer.id}", gln)
    refute has_element?(view, "#contract-glns-#{manufacturer.id}")

    assert has_element?(
             view,
             "a[href='/org/sites/new?contract_manufacturer_id=#{manufacturer.id}']"
           )
  end

  test "settings shows an error for a GLN GS1 does not know", %{conn: conn, admin: admin} do
    body = "000123400000"
    unknown = body <> Integer.to_string(Sscc.mod10_check_digit(body))

    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/settings?tab=contract-manufacturers")

    view |> element("#open-add-contract-manufacturer") |> render_click()

    view
    |> form("#contract-manufacturer-form", contract_manufacturer: %{gln: unknown})
    |> render_submit()

    render_async(view)
    assert has_element?(view, "#contract-manufacturer-error", "not found")
  end

  test "adding a site for the manufacturer uses its GLN", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, manufacturer} = ContractManufacturers.register(organization.id, %{gln: gln})

    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/sites/new?contract_manufacturer_id=#{manufacturer.id}")

    render_async(view)
    assert has_element?(view, "#site-gln[value='#{gln}']")

    view
    |> form("#site-form",
      site: %{
        gln: gln,
        name: "Pune plant",
        address: "Pune, India",
        activity_choice: "manufacturing"
      }
    )
    |> render_submit()

    assert_patch(view, "/org/sites")
    assert {:ok, site} = Sites.get_site_by_gln(organization.id, gln)
    assert site.contract_manufacturer_id == manufacturer.id
    assert site.activities == [:manufacturing]
  end

  test "staff at the contract site see the owner's GS1 product catalogue", %{
    conn: conn,
    organization: organization,
    gln: gln
  } do
    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{gln: gln})

    {:ok, site} =
      Sites.create_site(organization.id, %{
        name: "Mumbai plant",
        address: "India",
        gln: gln,
        activities: [:manufacturing],
        contract_manufacturer_id: manufacturer.id
      })

    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)

    MemberApiStub.put_products([
      %{"gtin" => product.gtin, "name" => product.name, "status" => "active"}
    ])

    {:ok, view, _html} = live(log_in_user(conn, user), "/manufacturer/products")
    render_async(view)
    assert has_element?(view, "#manufacturer-product-#{product.id}")
  end

  test "settings renames and removes a contract manufacturer", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{gln: gln})

    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/settings?tab=contract-manufacturers")

    view |> element("#contract-rename-#{manufacturer.id}") |> render_click()

    view
    |> form("#contract-rename-form", contract_manufacturer: %{name: "Mumbai Pharma"})
    |> render_submit()

    assert ContractManufacturers.get(organization.id, manufacturer.id).name == "Mumbai Pharma"

    {:ok, site} =
      Sites.create_site(organization.id, %{
        name: "Plant",
        address: "Mumbai",
        gln: gln,
        activities: [:manufacturing],
        contract_manufacturer_id: manufacturer.id
      })

    view |> element("#contract-remove-#{manufacturer.id}") |> render_click()
    view |> element("#contract-remove-confirmed") |> render_click()
    assert ContractManufacturers.get(organization.id, manufacturer.id)

    ThamaniDawa.Repo.delete!(site)
    view |> element("#contract-remove-#{manufacturer.id}") |> render_click()
    view |> element("#contract-remove-confirmed") |> render_click()
    refute ContractManufacturers.get(organization.id, manufacturer.id)
    refute has_element?(view, "#contract-manufacturer-#{manufacturer.id}")
  end

  test "the sites list marks contract sites", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{gln: gln})

    {:ok, _site} =
      Sites.create_site(organization.id, %{
        name: "Plant",
        address: "Mumbai",
        gln: gln,
        activities: [:manufacturing],
        contract_manufacturer_id: manufacturer.id
      })

    {:ok, _view, html} = live(log_in_user(conn, admin), "/org/sites")
    assert html =~ "Contract: Test Licensee"
  end

  test "an unregistered contract site can be registered with GS1 from its page", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, manufacturer} = ContractManufacturers.register(organization.id, %{gln: gln})

    # Fails only this process's next GS1 call: the registration on save.
    Process.put({MemberApiStub, :fail}, :unavailable)

    {:ok, site} =
      Sites.create_site(organization.id, %{
        name: "Mumbai plant",
        address: "Mumbai, India",
        gln: gln,
        activities: [:manufacturing],
        contract_manufacturer_id: manufacturer.id
      })

    assert is_nil(site.gs1_registered_at)

    {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/org/sites/#{site.id}")

    view |> element("#btn-register-site-gs1") |> render_click()

    refute has_element?(view, "#btn-register-site-gs1")
    assert Sites.get_site!(organization.id, site.id).gs1_registered_at
    assert MemberApiStub.registered_contract_locations()[gln]
  end
end
