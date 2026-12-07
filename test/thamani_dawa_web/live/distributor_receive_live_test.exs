defmodule ThamaniDawaWeb.DistributorReceiveLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Repo

  import Ecto.Query

  defp shipper(maker_id, serials, to_gln) do
    maker_id
    |> pallet_ready_shipper_fixture()
    |> Ecto.Changeset.change(packed_serials: serials, to_gln: to_gln)
    |> Repo.update!()
  end

  defp scan(view, form, sscc) do
    view |> form(form, scan: %{sscc: sscc}) |> render_submit()
    render_async(view, 5_000)
  end

  setup %{conn: conn} do
    org = distributor_organization_fixture()
    warehouse = warehouse_fixture(org.id)
    user = distributor_user_fixture(%{organization_id: org.id, site_id: warehouse.id})
    maker = manufacturer_organization_fixture()
    first = shipper(maker.id, ["R1", "R2"], warehouse.gln)

    second =
      maker.id
      |> shipper(["R3"], warehouse.gln)
      |> Ecto.Changeset.change(
        from_gln: first.from_gln,
        from_company_name: first.from_company_name
      )
      |> Repo.update!()

    %{
      conn: log_in_user(conn, user),
      org: org,
      maker: maker,
      warehouse: warehouse,
      first: first,
      second: second
    }
  end

  test "scanning another SSCC adds it to the same delivery", %{conn: conn} = ctx do
    {:ok, view, _html} = live(conn, ~p"/distributor/receiving/new")

    scan(view, "#scan-form", ctx.first.code)
    assert has_element?(view, "#delivery-#{ctx.first.code}")

    view |> element("#scan-another") |> render_click()
    scan(view, "#add-scan-form", ctx.second.code)

    assert has_element?(view, "#delivery-#{ctx.first.code}")
    assert has_element?(view, "#delivery-#{ctx.second.code}")
    assert has_element?(view, "#receive-sscc", "Receive 3 units")

    view |> element("#scan-another") |> render_click()
    scan(view, "#add-scan-form", ctx.second.code)
    assert has_element?(view, "#add-scan-form .td-field-error")

    view |> element("#remove-#{ctx.second.code}") |> render_click()
    refute has_element?(view, "#delivery-#{ctx.second.code}")
    assert has_element?(view, "#receive-sscc", "Receive 2 units")
  end

  test "a shipper is counted as one shipper", %{conn: conn} = ctx do
    {:ok, view, _html} = live(conn, ~p"/distributor/receiving/new")
    scan(view, "#scan-form", ctx.first.code)

    assert view |> element("#receive-glance") |> render() =~
             ~r/Shippers<\/span>\s*<strong[^>]*>1</
  end

  test "both SSCCs post as one receipt", %{conn: conn} = ctx do
    {:ok, view, _html} = live(conn, ~p"/distributor/receiving/new")
    scan(view, "#scan-form", ctx.first.code)
    view |> element("#scan-another") |> render_click()
    scan(view, "#add-scan-form", ctx.second.code)

    render_async(view, 5_000)
    view |> element("#receive-sscc") |> render_click()

    assert [receipt] = Repo.all(from r in GoodsReceipt, where: r.organization_id == ^ctx.org.id)

    assert Repo.aggregate(
             from(s in StockSerial, where: s.goods_receipt_id == ^receipt.id),
             :count
           ) == 3
  end

  test "an SSCC from another sender is refused", %{conn: conn} = ctx do
    other = shipper(ctx.maker.id, ["X1"], ctx.warehouse.gln)
    {:ok, view, _html} = live(conn, ~p"/distributor/receiving/new")
    scan(view, "#scan-form", ctx.first.code)
    view |> element("#scan-another") |> render_click()
    scan(view, "#add-scan-form", other.code)

    refute has_element?(view, "#delivery-#{other.code}")
    assert has_element?(view, "#add-scan-form .td-field-error")
  end

  test "an SSCC addressed to another GLN is refused", %{conn: conn} = ctx do
    elsewhere = shipper(ctx.maker.id, ["Y1"], "6164003000024")
    {:ok, view, _html} = live(conn, ~p"/distributor/receiving/new")
    scan(view, "#scan-form", elsewhere.code)

    refute has_element?(view, "#delivery-#{elsewhere.code}")
    assert has_element?(view, "#scan-form .td-field-error")
  end
end
