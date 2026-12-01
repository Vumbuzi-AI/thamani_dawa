defmodule ThamaniDawaWeb.ManufacturerProductShowTabsTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)

    batches =
      for _number <- 1..9 do
        manufacturer_batch_fixture(organization.id, product.id)
      end

    %{
      conn: log_in_user(conn, user),
      organization: organization,
      product: product,
      oldest: Enum.min_by(batches, & &1.id),
      newest: Enum.max_by(batches, & &1.id)
    }
  end

  test "paginates batches, newest first", context do
    {:ok, view, _html} = live(context.conn, ~p"/manufacturer/products/#{context.product.id}")

    assert has_element?(view, "#product-tab-batches.is-active")
    assert has_element?(view, "#manufacturer-batch-#{context.newest.id}")
    refute has_element?(view, "#manufacturer-batch-#{context.oldest.id}")
    refute has_element?(view, "#product-recent-shippers")

    view |> element("#product-batches-pagination a[aria-label='Next page']") |> render_click()

    assert_patch(view, ~p"/manufacturer/products/#{context.product.id}?page=2")
    assert has_element?(view, "#manufacturer-batch-#{context.oldest.id}")
    refute has_element?(view, "#manufacturer-batch-#{context.newest.id}")
  end

  test "keeps the page in batch links so going back returns to it", context do
    {:ok, view, _html} =
      live(context.conn, ~p"/manufacturer/products/#{context.product.id}?page=2")

    return_to = ~p"/manufacturer/products/#{context.product.id}?page=2"
    href = ~p"/manufacturer/batches/#{context.oldest.id}?#{%{return_to: return_to}}"

    assert has_element?(view, "#manufacturer-batch-#{context.oldest.id}-open[href='#{href}']")
  end

  test "switches to the shippers tab and keeps it in the address", context do
    {:ok, view, _html} = live(context.conn, ~p"/manufacturer/products/#{context.product.id}")

    view |> element("#product-tab-shippers") |> render_click()

    assert_patch(view, ~p"/manufacturer/products/#{context.product.id}?tab=shippers")
    assert has_element?(view, "#product-recent-shippers")
    refute has_element?(view, "#product-batches")
  end

  test "shows only the five newest shippers with the full total", context do
    shippers =
      for number <- 1..6 do
        Repo.insert!(%ShipperSscc{
          organization_id: context.organization.id,
          gtin: context.product.gtin,
          code: "00000000000000000#{number}"
        })
      end

    {:ok, view, _html} =
      live(context.conn, ~p"/manufacturer/products/#{context.product.id}?tab=shippers")

    assert has_element?(view, "#product-tab-shippers", "6")
    assert has_element?(view, "#product-shipper-#{List.last(shippers).id}")
    refute has_element?(view, "#product-shipper-#{hd(shippers).id}")
    assert has_element?(view, "#product-shippers-view-all", "View all 6 shippers")
  end

  test "keeps the column headers when there are no shippers", context do
    {:ok, view, _html} =
      live(context.conn, ~p"/manufacturer/products/#{context.product.id}?tab=shippers")

    for label <- ["SSCC", "Batch", "Units", "Pallet"] do
      assert has_element?(view, "#product-recent-shippers th", label)
    end

    assert has_element?(view, "#product-shippers-empty", "No SSCCs yet")
  end

  test "falls back to the first page for an invalid page number", context do
    {:ok, view, _html} =
      live(context.conn, ~p"/manufacturer/products/#{context.product.id}?page=nope")

    assert has_element?(view, "#manufacturer-batch-#{context.newest.id}")
  end

  test "pages through every batch exactly once", context do
    ids =
      for page <- 1..2,
          {batch, _count} <-
            Manufacturing.paginate_batches(
              context.organization.id,
              context.product.id,
              page
            ).entries do
        batch.id
      end

    assert length(Enum.uniq(ids)) == 9
  end
end
