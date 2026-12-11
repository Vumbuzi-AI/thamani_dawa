defmodule ThamaniDawaWeb.DistributorPortalPagesTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.BatchesFixtures
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawaWeb.UserAuth

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(distributor)
    %{conn: conn, distributor: distributor}
  end

  test "inventory lists with all three filters", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/inventory")
    assert has_element?(view, "#inventory-all")
    assert has_element?(view, "#inventory-empty")

    for filter <- ["near", "low"] do
      {:ok, view, _html} = live(conn, ~p"/distributor/inventory?#{%{filter: filter}}")
      assert has_element?(view, "#inventory-#{filter}")
    end
  end

  test "inventory shows only the current site's stock and omits the site column", %{
    conn: conn,
    distributor: distributor
  } do
    organization_id = distributor.organization_id
    current_site_id = distributor.current_site_id
    other_site = warehouse_fixture(organization_id)

    current_product =
      product_fixture(%{organization_id: organization_id, generic_name: "Current site stock"})

    other_product =
      product_fixture(%{organization_id: organization_id, generic_name: "Other site stock"})

    batch_fixture(%{
      organization_id: organization_id,
      product_id: current_product.id,
      site_id: current_site_id,
      batch_no: "CURRENTSITEBATCH"
    })

    batch_fixture(%{
      organization_id: organization_id,
      product_id: other_product.id,
      site_id: other_site.id,
      batch_no: "OTHERSITEBATCH"
    })

    {:ok, view, _html} = live(conn, ~p"/distributor/inventory")

    assert has_element?(view, "#inventory-table thead th:nth-child(1)", "Batch")
    assert has_element?(view, "#inventory-table thead th:nth-child(2)", "Product")
    refute has_element?(view, "#inventory-table thead th", "Site")
    refute has_element?(view, "#inventory-table thead th", "Packed as")
    assert has_element?(view, "#inventory-rows", "Current site stock")
    refute has_element?(view, "#inventory-rows", "Other site stock")
  end

  test "returns list and new return direction choice", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/returns")
    assert has_element?(view, "#returns-empty")
    assert has_element?(view, "#new-return")

    {:ok, view, _html} = live(conn, ~p"/distributor/returns/new")
    refute has_element?(view, "#supplier-return-form")
    view |> element("#return-to-supplier") |> render_click()
    assert has_element?(view, "#supplier-return-form")

    assert {:error, {:live_redirect, %{to: "/distributor/returns/customer/new"}}} =
             view |> element("#return-from-customer") |> render_click()
  end

  test "new shipment requires a GLN and has no address-only option", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/new")

    assert has_element?(view, ".td-detail-body #distributor-shipment-form")
    assert has_element?(view, "#destination-gln-input")
    assert has_element?(view, "#distributor-shipment-form", "A destination GLN is required")
    refute has_element?(view, "#shipment-address-toggle")
    refute has_element?(view, "#shipment-destination-address")
  end

  test "removed pages are gone", %{conn: conn} do
    for path <- ~w(/distributor/orders /distributor/customers /distributor/stock
                   /distributor/expiring /distributor/customer-returns
                   /distributor/billing /distributor/api-keys) do
      assert conn |> get(path) |> Map.fetch!(:status) == 404
    end
  end
end
