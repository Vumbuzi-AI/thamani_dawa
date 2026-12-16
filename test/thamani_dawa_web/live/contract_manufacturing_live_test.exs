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

  test "settings adds a verified manufacturer and shows its GLNs", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    MemberApiStub.put_glns([
      %{"gln" => gln, "description" => "Mumbai plant", "address" => "Mumbai, India"}
    ])

    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/settings?tab=contract-manufacturers")

    view |> element("#open-add-contract-manufacturer") |> render_click()

    view
    |> form("#contract-manufacturer-form",
      contract_manufacturer: %{gcp: "8901234"}
    )
    |> render_submit()

    render_async(view)
    render_async(view)
    [manufacturer] = ContractManufacturers.list(organization.id)
    assert manufacturer.name == "India Pharma"

    refute has_element?(
             view,
             "#contract-manufacturer-form input[name='contract_manufacturer[name]']"
           )

    assert has_element?(view, "#contract-manufacturer-#{manufacturer.id}")
    assert has_element?(view, "#contract-gln-#{gln}")
    assert has_element?(view, "#contract-gln-source", "GS1 Kenya registry")

    assert has_element?(
             view,
             "a[href='/org/sites/new?contract_manufacturer_id=#{manufacturer.id}']"
           )
  end

  test "adding the screenshot's GCP fills the GS1 name and opens its GLN", %{
    conn: conn,
    organization: organization,
    admin: admin
  } do
    MemberApiStub.put_glns([
      %{
        "gln" => "6164005409009",
        "description" => "Universal Corporation Limited",
        "address" => "Club Road, Kikuyu"
      }
    ])

    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/settings?tab=contract-manufacturers")

    view |> element("#open-add-contract-manufacturer") |> render_click()

    view
    |> form("#contract-manufacturer-form", contract_manufacturer: %{gcp: "6164005409"})
    |> render_submit()

    render_async(view)
    render_async(view)

    [manufacturer] = ContractManufacturers.list(organization.id)
    assert manufacturer.name == "UCL BRANDS LIMITED"
    assert has_element?(view, "#contract-manufacturer-#{manufacturer.id}", "UCL BRANDS LIMITED")
    assert has_element?(view, "#contract-gln-6164005409009")
    assert has_element?(view, "#contract-gln-source", "GS1 Kenya registry")
  end

  test "settings adds inactive manufacturers without displaying GS1 status", %{
    conn: conn,
    organization: organization,
    admin: admin
  } do
    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/settings?tab=contract-manufacturers")

    view |> element("#open-add-contract-manufacturer") |> render_click()

    view
    |> form("#contract-manufacturer-form", contract_manufacturer: %{gcp: "9991234"})
    |> render_submit()

    render_async(view)
    render_async(view)

    [manufacturer] = ContractManufacturers.list(organization.id)
    assert manufacturer.verification_status == :inactive
    assert has_element?(view, "#contract-manufacturer-#{manufacturer.id}")
    refute has_element?(view, "#contract-manufacturer-#{manufacturer.id}", "Inactive with GS1")
    refute has_element?(view, "#contract-reverify-#{manufacturer.id}")
    assert has_element?(view, "#contract-manufacturer-directory")
  end

  test "contract GLN picker creates a manufacturing site using the partner GCP", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{name: "India Pharma", gcp: "8901234"})

    MemberApiStub.put_glns([
      %{"gln" => gln, "description" => "Mumbai plant", "address" => "Mumbai, India"}
    ])

    {:ok, view, _html} =
      live(
        log_in_user(conn, admin),
        "/org/sites/new?contract_manufacturer_id=#{manufacturer.id}&gln=#{gln}"
      )

    render_async(view)

    assert has_element?(
             view,
             "#site-contract-manufacturer option[value='#{manufacturer.id}'][selected]"
           )

    render_async(view)
    assert has_element?(view, "#gln-picker-selected")
    refute has_element?(view, "#site-gln-prefix-mismatch")
    view |> form("#site-form") |> render_submit()
    assert_patch(view, "/org/sites")
    assert {:ok, site} = Sites.get_site_by_gln(organization.id, gln)
    assert site.contract_manufacturer_id == manufacturer.id
    assert site.activities == [:manufacturing]
    assert site.address == "Mumbai, India"
  end

  test "saves an inactive API-listed contract GLN without the GRP check", %{
    conn: conn,
    organization: organization,
    admin: admin
  } do
    {:ok, manufacturer} = ContractManufacturers.register(organization.id, %{gcp: "9995555"})
    body = "999555500000"
    gln = body <> Integer.to_string(Sscc.mod10_check_digit(body))

    MemberApiStub.put_glns([
      %{"gln" => gln, "description" => "Factory", "address" => "Factory Road", "active" => false}
    ])

    {:ok, view, _html} =
      live(
        log_in_user(conn, admin),
        "/org/sites/new?contract_manufacturer_id=#{manufacturer.id}&gln=#{gln}"
      )

    render_async(view)
    render_async(view)
    assert has_element?(view, "#gln-picker-selected")
    view |> form("#site-form") |> render_submit()
    assert_patch(view, "/org/sites")
    assert {:ok, site} = Sites.get_site_by_gln(organization.id, gln)
    assert site.contract_manufacturer_id == manufacturer.id
    assert site.gln_verification_source == "gs1_api"
  end

  test "staff at the contract site see the owner's GS1 product catalogue", %{
    conn: conn,
    organization: organization,
    gln: gln
  } do
    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{name: "India Pharma", gcp: "8901234"})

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

  test "a known overseas GLN can be entered when directory discovery has no results", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{name: "India Pharma", gcp: "8901234"})

    MemberApiStub.put_glns([])

    {:ok, view, _html} =
      live(log_in_user(conn, admin), "/org/sites/new?contract_manufacturer_id=#{manufacturer.id}")

    render_async(view)
    assert has_element?(view, "#site-gln")
    view |> form("#site-form", site: %{gln: gln}) |> render_submit()
    render_async(view)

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
    assert site.address == "Pune, India"
    assert site.contract_manufacturer_id == manufacturer.id
  end

  test "settings renames and removes a contract manufacturer", %{
    conn: conn,
    organization: organization,
    admin: admin,
    gln: gln
  } do
    {:ok, manufacturer} =
      ContractManufacturers.register(organization.id, %{name: "India Pharma", gcp: "8901234"})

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
      ContractManufacturers.register(organization.id, %{name: "India Pharma", gcp: "8901234"})

    {:ok, _site} =
      Sites.create_site(organization.id, %{
        name: "Plant",
        address: "Mumbai",
        gln: gln,
        activities: [:manufacturing],
        contract_manufacturer_id: manufacturer.id
      })

    {:ok, _view, html} = live(log_in_user(conn, admin), "/org/sites")
    assert html =~ "Contract: India Pharma"
  end
end
