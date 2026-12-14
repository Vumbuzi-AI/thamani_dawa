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
    assert customer.site_id == user.current_site_id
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

  describe "site scoping" do
    setup %{user: user} do
      other = warehouse_fixture(user.organization_id)

      %{
        other: other,
        mine: save(user, "Mine", user.current_site_id),
        theirs: save(user, "Theirs", other.id)
      }
    end

    test "a site sees its own and unassigned customers only", ctx do
      shared = save(ctx.user, "Shared", nil)

      {:ok, view, _html} = live(ctx.conn, ~p"/distributor/customers")
      assert has_element?(view, "#customer-#{ctx.mine.id}")
      assert has_element?(view, "#customer-site-#{shared.id}", "All sites")
      refute has_element?(view, "#customer-#{ctx.theirs.id}")

      assert_raise Ecto.NoResultsError, fn ->
        live(ctx.conn, ~p"/distributor/customers/#{ctx.theirs.id}/edit")
      end

      {:ok, form, _html} = live(ctx.conn, ~p"/distributor/shipments/new")
      assert has_element?(form, "#shipment-customer option[value='#{ctx.mine.id}']")
      refute has_element?(form, "#shipment-customer option[value='#{ctx.theirs.id}']")
    end

    test "two sites can save the same GLN, one site can't twice", ctx do
      org_id = ctx.user.organization_id
      attrs = %{"name" => "Again", "gln" => ctx.mine.gln, "customer_type" => "other"}

      assert {:ok, copy} = Customers.create_customer(org_id, attrs, ctx.other.id)
      assert {:error, _changeset} = Customers.create_customer(org_id, attrs, ctx.other.id)
      assert Customers.get_by_gln(org_id, ctx.mine.gln, ctx.other.id).id == copy.id
      assert Customers.get_by_gln(org_id, ctx.mine.gln, ctx.mine.site_id).id == ctx.mine.id
    end

    test "the org-wide view lists every site's customers and must pick a site", ctx do
      {:ok, _user} =
        ctx.user |> Ecto.Changeset.change(current_site_id: nil) |> ThamaniDawa.Repo.update()

      gln = "6164005056753"
      MemberApiStub.put_glns([%{"gln" => gln, "description" => "Shop", "address" => "Nairobi"}])

      {:ok, view, _html} = live(ctx.conn, ~p"/distributor/customers/new")
      assert has_element?(view, "#customer-#{ctx.mine.id}")
      assert has_element?(view, "#customer-#{ctx.theirs.id}")

      view |> element("#customer-gln-input") |> render_keyup(%{"value" => gln})
      render_async(view)
      view |> element("#customer-gln-option-#{gln}") |> render_click()

      params = %{name: "Picked", customer_type: "other"}
      view |> form("#customer-form", customer: params) |> render_submit()
      assert has_element?(view, "#customer-form-modal .td-field-error", "Choose a site")

      view
      |> form("#customer-form", customer: Map.put(params, :site_id, ctx.other.id))
      |> render_submit()

      assert Customers.get_by_gln(ctx.user.organization_id, gln).site_id == ctx.other.id
    end

    test "a site can't duplicate an unassigned customer", ctx do
      shared = save(ctx.user, "Shared", nil)
      attrs = %{"name" => "Again", "gln" => shared.gln, "customer_type" => "other"}

      assert {:error, _changeset} =
               Customers.create_customer(ctx.user.organization_id, attrs, ctx.other.id)
    end
  end

  defp save(user, name, site_id) do
    {:ok, customer} =
      Customers.create_customer(
        user.organization_id,
        %{"name" => name, "gln" => destination_fixture().gln, "customer_type" => "pharmacy"},
        site_id
      )

    customer
  end
end
