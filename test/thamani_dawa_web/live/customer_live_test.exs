defmodule ThamaniDawaWeb.CustomerLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Customers
  alias ThamaniDawa.GS1.MemberApiStub

  setup %{conn: conn} do
    user = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(user)
    %{conn: conn, user: user}
  end

  test "adds a named customer after selecting a GLN verified by GS1", %{conn: conn, user: user} do
    party = %{
      "gln" => "6164005056753",
      "company_name" => "Test GS1 company Ltd",
      "description" => "Test Distributor Site",
      "address" => "Enterprise Road, Nairobi"
    }

    MemberApiStub.put_glns([party])

    {:ok, view, _html} = live(conn, ~p"/distributor/customers/new")
    assert has_element?(view, "#customer-form-modal .td-modal-bd #customer-form")
    assert has_element?(view, "#customer-form-modal .td-modal-ft #save-customer")

    view
    |> element("#customer-gln-input")
    |> render_keyup(%{"value" => party["gln"]})

    render_async(view)

    assert has_element?(
             view,
             "#customer-gln-option-#{party["gln"]}",
             "Test GS1 company Ltd · Test Distributor Site"
           )

    view
    |> element("#customer-gln-option-#{party["gln"]}")
    |> render_click()

    assert has_element?(view, "#customer-gln-selected", party["gln"])

    view
    |> form("#customer-form", %{
      customer: %{
        name: "My Nairobi Customer",
        customer_type: "wholesaler",
        address: party["address"]
      }
    })
    |> render_submit()

    assert_patch(view, ~p"/distributor/customers")
    assert has_element?(view, "#customers", "My Nairobi Customer")

    customer = Customers.get_by_gln(user.organization_id, party["gln"])
    assert customer.name == "My Nairobi Customer"
    assert customer.verification_status == :verified
    assert customer.verified_by_id == user.id
    assert customer.verified_at
  end

  test "saving without picking a GLN shows the error in the pop-up", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/customers/new")

    view |> form("#customer-form", %{customer: %{name: "No GLN"}}) |> render_submit()

    assert has_element?(view, "#customer-form-modal #customer-gln-error")
  end

  test "a GLN already saved as a customer shows the error in the pop-up", %{
    conn: conn,
    user: user
  } do
    gln = "6164005056753"

    {:ok, _customer} =
      Customers.create_customer(user.organization_id, %{
        "name" => "Existing",
        "gln" => gln,
        "customer_type" => "pharmacy"
      })

    MemberApiStub.put_glns([
      %{"gln" => gln, "description" => "Facility", "address" => "Nairobi"}
    ])

    {:ok, view, _html} = live(conn, ~p"/distributor/customers/new")
    view |> element("#customer-gln-input") |> render_keyup(%{"value" => gln})
    render_async(view)
    view |> element("#customer-gln-option-#{gln}") |> render_click()
    view |> form("#customer-form", %{customer: %{name: "Duplicate"}}) |> render_submit()

    assert has_element?(view, "#customer-gln-error")
  end

  test "customers render inside the distributor portal sidebar", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/customers")

    assert has_element?(view, "#customers-page")
    assert has_element?(view, "#sidebar-shell")
    assert has_element?(view, "#sidebar-nav")
  end

  test "shipment destination is chosen from saved customers", %{conn: conn, user: user} do
    destination = destination_fixture()

    {:ok, customer} =
      Customers.create_customer(user.organization_id, %{
        "name" => "Coast Chemist",
        "gln" => destination.gln,
        "customer_type" => "pharmacy"
      })

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/new")

    assert has_element?(view, "#shipment-customer option[value='#{customer.id}']")

    view
    |> element("#shipment-customer-input")
    |> render_change(%{"customer_id" => to_string(customer.id)})

    assert has_element?(
             view,
             "input[name='shipment[destination_gln]'][value='#{destination.gln}']"
           )
  end
end
