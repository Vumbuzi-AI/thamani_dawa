defmodule ThamaniDawaWeb.DistributorProductLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawa.Products

  setup %{conn: conn} do
    org = distributor_organization_fixture()
    site = warehouse_fixture(org.id)
    distributor = distributor_user_fixture(%{organization_id: org.id, site_id: site.id})

    %{conn: log_in_user(conn, distributor), org: org}
  end

  test "adds a product without a price", %{conn: conn, org: org} do
    gtin = ThamaniDawa.BatchesFixtures.unique_gtin()
    {:ok, view, _html} = live(conn, ~p"/distributor/products/new")

    view
    |> form("#distributor-product-form",
      product: %{generic_name: "Unpriced Tabs", gtin: gtin, price: ""}
    )
    |> render_submit()

    product = Products.get_product_by_gtin(org.id, gtin)
    assert product.generic_name == "Unpriced Tabs"
    assert product.price == 0
  end

  test "edits a product's details", %{conn: conn, org: org} do
    product = product_fixture(%{organization_id: org.id, generic_name: "Old Name"})

    {:ok, view, _html} = live(conn, ~p"/distributor/products/#{product.id}")

    view |> element("#edit-distributor-product") |> render_click()
    assert has_element?(view, "#distributor-product-edit-form")

    view
    |> form("#distributor-product-edit-form",
      product: %{generic_name: "New Name", category: "antibiotics", price: "250"}
    )
    |> render_submit()

    refute has_element?(view, "#distributor-product-edit-form")

    product = Products.get_product!(org.id, product.id)
    assert product.generic_name == "New Name"
    assert product.category == "Antibiotics"
    assert product.price == 250
  end
end
