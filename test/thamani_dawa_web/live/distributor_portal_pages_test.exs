defmodule ThamaniDawaWeb.DistributorPortalPagesTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawaWeb.UserAuth

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(distributor)
    %{conn: conn}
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

  test "new shipment can switch to an address destination", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/new")
    view |> element("#shipment-address-toggle") |> render_click()
    assert has_element?(view, "#shipment-destination-address")
  end

  test "removed pages are gone", %{conn: conn} do
    for path <- ~w(/distributor/orders /distributor/customers /distributor/stock
                   /distributor/expiring /distributor/customer-returns
                   /distributor/billing /distributor/api-keys) do
      assert conn |> get(path) |> Map.fetch!(:status) == 404
    end
  end
end
