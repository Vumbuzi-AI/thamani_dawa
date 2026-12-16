defmodule ThamaniDawaWeb.ManufacturerScanShipperTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Manufacturing.{PackBoxScan, Serial}
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    admin =
      staff_fixture(%{organization_id: organization.id, role: :admin, site_id: site.id})

    product = manufacturer_product_fixture(organization.id)

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        from_gln: site.gln,
        to_gln: "0614141000784",
        pack_quantity: 4,
        packs_per_shipper: 2
      })

    now = DateTime.utc_now(:second)

    Repo.insert_all(
      Serial,
      for n <- 1..4 do
        %{
          organization_id: organization.id,
          manufacturer_product_id: product.id,
          manufacturer_batch_id: batch.id,
          serial: "SCAN#{n}",
          inserted_at: now,
          updated_at: now
        }
      end
    )

    path = ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare"
    %{conn: log_in_user(conn, admin), batch: batch, product: product, path: path}
  end

  defp pack_code(product, batch, serial) do
    "01" <>
      String.pad_leading(product.gtin, 14, "0") <>
      "10" <>
      batch.batch_no <>
      <<29>> <>
      "21" <> serial
  end

  defp scan(view, raw), do: render_hook(view, "scan_pack", %{"raw_gs1" => raw})

  test "scanning packs fills the shipper and closes it at full count", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path)

    assert has_element?(view, "#scan-station")
    assert has_element?(view, "#scan-pack-input[phx-hook='ScanCapture'][data-scan-global]")

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN1"))
    assert has_element?(view, "#scan-row-SCAN1")
    assert has_element?(view, "#scan-feedback.is-success")
    refute has_element?(view, "#scan-full-prompt")

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN1"))
    assert has_element?(view, "#scan-feedback.is-danger")

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN2"))
    render_async(view)

    assert_push_event(view, "print_scan_label", %{selector: "#scan-print-label-content-" <> _})
    assert has_element?(view, "#scan-last-shipper")
    assert has_element?(view, "#scan-ship-last[href*='shipper_id=']")
    assert has_element?(view, "#scan-print-sheet .printable-sscc-label")
    refute has_element?(view, "#scan-row-SCAN1")

    assert has_element?(view, "#scan-label-modal #scan-label-printing")

    render_hook(view, "scan_label_print_result", %{"ok" => true, "printer" => "ZD421"})
    assert has_element?(view, "#scan-label-sent")
    refute has_element?(view, "#scan-label-printed")
    assert has_element?(view, "#scan-label-confirm")
    assert has_element?(view, "#scan-label-continue")
    refute has_element?(view, "#scan-label-skip")

    serial = Repo.get_by!(Serial, serial: "SCAN1")

    shipper =
      Repo.get!(ThamaniDawa.Manufacturing.ShipperSscc, serial.manufacturer_shipper_sscc_id)

    assert shipper.label_print_requested_at

    view |> element("#scan-label-continue") |> render_click()

    refute has_element?(view, "#scan-label-modal")
    assert Repo.reload!(shipper).label_confirmed_at

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN3"))
    assert has_element?(view, "#scan-row-SCAN3")
  end

  test "scanning the next pack after the label prints continues without a label scan", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path)

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN1"))
    scan(view, pack_code(ctx.product, ctx.batch, "SCAN2"))
    render_async(view)

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN3"))
    assert has_element?(view, "#scan-label-wrong")
    refute has_element?(view, "#scan-row-SCAN3")

    render_hook(view, "scan_label_print_result", %{"ok" => true, "printer" => "ZD421"})
    scan(view, pack_code(ctx.product, ctx.batch, "SCAN3"))

    refute has_element?(view, "#scan-label-modal")
    assert has_element?(view, "#scan-row-SCAN3")
  end

  test "a failed label print keeps the modal open with retry", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path)

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN1"))
    scan(view, pack_code(ctx.product, ctx.batch, "SCAN2"))
    render_async(view)

    render_hook(view, "scan_label_print_result", %{"ok" => false, "reason" => "qz_unavailable"})
    assert has_element?(view, "#scan-label-failed")
    assert has_element?(view, "#scan-label-browser-print")

    view |> element("#scan-label-retry") |> render_click()
    assert has_element?(view, "#scan-label-printing")

    render_hook(view, "scan_label_print_result", %{"ok" => true, "printer" => "ZD421"})

    [shipper_id] =
      Regex.run(~r/scan-modal-label-content-(\d+)/, render(view), capture: :all_but_first)

    render_hook(view, "scan_label_job_status", %{
      "shipper_id" => shipper_id,
      "state" => "unconfirmed"
    })

    assert has_element?(view, "#scan-label-unconfirmed")

    view |> element("#scan-label-retry") |> render_click()
    render_hook(view, "scan_label_print_result", %{"ok" => true, "printer" => "ZD421"})

    render_hook(view, "scan_label_job_status", %{
      "shipper_id" => shipper_id,
      "state" => "stuck",
      "status" => "OFFLINE"
    })

    assert has_element?(view, "#scan-label-failed")

    view |> element("#scan-label-skip") |> render_click()
    refute has_element?(view, "#scan-label-modal")
  end

  test "a shipper label scan is rejected", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path)

    scan(view, "00106141412345678908")

    assert has_element?(view, "#scan-feedback.is-danger")
    refute has_element?(view, "#scan-box-serials")
  end

  test "manual adds are tagged and can be removed", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path)

    view |> element("#scan-toggle-manual") |> render_click()
    view |> element("#scan-manual-add-SCAN4") |> render_click()

    assert Repo.get_by!(PackBoxScan, serial: "SCAN4").source == "manual"
    assert has_element?(view, "#scan-row-SCAN4")

    view |> element("#scan-remove-SCAN4") |> render_click()

    refute has_element?(view, "#scan-row-SCAN4")
    refute Repo.get_by(PackBoxScan, serial: "SCAN4")
  end

  test "opening the shipper in a second tab pauses the first", ctx do
    {:ok, first, _html} = live(ctx.conn, ctx.path)
    {:ok, second, _html} = live(ctx.conn, ctx.path)

    assert has_element?(first, "#scan-readonly")
    refute has_element?(second, "#scan-readonly")

    scan(first, pack_code(ctx.product, ctx.batch, "SCAN1"))
    refute Repo.get_by(PackBoxScan, serial: "SCAN1")

    first |> element("#scan-take-over") |> render_click()

    refute has_element?(first, "#scan-readonly")
    assert has_element?(second, "#scan-readonly")
  end

  test "serials claimed by a scan are hidden from manual selection", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path)

    scan(view, pack_code(ctx.product, ctx.batch, "SCAN1"))

    view |> element("#prepare-tab-serials") |> render_click()

    refute has_element?(view, "#serial-row-SCAN1")
    assert has_element?(view, "#serial-row-SCAN2")
  end
end
