defmodule ThamaniDawaWeb.ManufacturerBatchIndexLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)
    %{conn: log_in_user(conn, user), organization: organization, product: product}
  end

  defp issue_serials(organization, product, batch, count) do
    for n <- 1..count do
      %Serial{
        organization_id: organization.id,
        manufacturer_product_id: product.id,
        manufacturer_batch_id: batch.id
      }
      |> Serial.changeset(%{serial: "S#{batch.id}N#{n}"})
      |> Repo.insert!()
    end
  end

  test "shows an empty state when nothing has been serialised", %{conn: conn} = ctx do
    manufacturer_batch_fixture(ctx.organization.id, ctx.product.id)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches")

    assert has_element?(view, "#manufacturer-batches-empty")
    refute has_element?(view, "#manufacturer-batches")
  end

  test "lists only serialised batches and opens the batch page", %{conn: conn} = ctx do
    serialised = manufacturer_batch_fixture(ctx.organization.id, ctx.product.id)
    empty = manufacturer_batch_fixture(ctx.organization.id, ctx.product.id)
    issue_serials(ctx.organization, ctx.product, serialised, 3)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches")

    assert has_element?(view, "#manufacturer-batch-#{serialised.id}", serialised.batch_no)
    assert has_element?(view, "#manufacturer-batch-#{serialised.id}", "Not packed")
    refute has_element?(view, "#manufacturer-batch-#{empty.id}")
    assert has_element?(view, "#manufacturer-batch-result-count", "1 batch")

    view |> element("#manufacturer-batch-#{serialised.id}-open") |> render_click()

    assert_redirect(
      view,
      ~p"/manufacturer/batches/#{serialised.id}?#{%{return_to: "/manufacturer/batches"}}"
    )
  end

  test "searches, filters by expiry and paginates", %{conn: conn} = ctx do
    today = Date.utc_today()

    expired =
      manufacturer_batch_fixture(ctx.organization.id, ctx.product.id, %{
        batch_no: "OLDLOT",
        production_date: Date.add(today, -400),
        expiry_date: Date.add(today, -5)
      })

    fresh = manufacturer_batch_fixture(ctx.organization.id, ctx.product.id, %{batch_no: "NEWLOT"})
    issue_serials(ctx.organization, ctx.product, expired, 1)
    issue_serials(ctx.organization, ctx.product, fresh, 2)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches?search=newlot")
    assert has_element?(view, "#manufacturer-batch-#{fresh.id}")
    refute has_element?(view, "#manufacturer-batch-#{expired.id}")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches?expiry=expired")
    assert has_element?(view, "#manufacturer-batch-#{expired.id}")
    refute has_element?(view, "#manufacturer-batch-#{fresh.id}")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches?per=10&search=nomatch")
    assert has_element?(view, "#batches-clear-filters")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches?sort=serials")
    assert has_element?(view, "#manufacturer-batches-pagination")
  end

  test "dashboard links to the batches page", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/manufacturer")

    view |> element("#manufacturer-view-all-batches") |> render_click()
    assert_redirect(view, ~p"/manufacturer/batches")
  end
end
