defmodule ThamaniDawaWeb.ManufacturerBatchLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias Ecto.UUID
  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.GenerationOperation
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)

    product = manufacturer_product_fixture(organization.id, %{name: "Amoxicillin 500mg"})

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        batch_no: "BATCH1",
        from_gln: site.gln,
        pack_quantity: 2,
        packs_per_shipper: 2
      })

    %{
      conn: conn,
      organization: organization,
      site: site,
      product: product,
      batch: batch
    }
  end

  test "shows the lifecycle, figures and primary action", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    complete_operation(organization, product, batch)
    create_serials(organization, product, batch, [{"BATCHS1", "available"}])

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    assert has_element?(view, "#batch-step-packing.is-current")
    refute has_element?(view, "#batch-progress")
    assert has_element?(view, "#batch-tab-overview.is-active")
    refute has_element?(view, "#batch-more")
    assert has_element?(view, "#batch-next-title", "Pack into shippers")
    assert has_element?(view, "#batch-progress-packed", "0 of 1 serials packed")
    assert has_element?(view, "#batch-ppb-line", "Not reported yet")
    assert has_element?(view, "#batch-primary-action", "Create shippers")
    refute has_element?(view, "#batch-declare-damaged")
    refute has_element?(view, "#batch-outstanding")
    refute has_element?(view, "#batch-print-labels")
  end

  test "tabs switch through the URL and the More menu opens in place", %{
    conn: conn,
    organization: organization,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")
    return_to = URI.encode_www_form("/manufacturer/inventory?tab=batches")

    view |> element("#batch-tab-shippers") |> render_click()
    assert_patch(view, "/manufacturer/batches/#{batch.id}?tab=shippers&return_to=#{return_to}")
    assert has_element?(view, "#batch-tab-shippers.is-active")
    assert has_element?(view, "#batch-shippers")

    view |> element("#batch-tab-serials") |> render_click()
    assert_patch(view, "/manufacturer/batches/#{batch.id}?tab=serials&return_to=#{return_to}")
    assert has_element?(view, "#batch-tab-serials.is-active")
    assert has_element?(view, "#batch-serial-rows")

    view |> element("#batch-tab-pallets") |> render_click()
    assert_patch(view, "/manufacturer/batches/#{batch.id}?tab=pallets&return_to=#{return_to}")
    assert has_element?(view, "#batch-pallets-empty")

    view |> element("#batch-tab-reporting") |> render_click()
    assert_patch(view, "/manufacturer/batches/#{batch.id}?tab=reporting&return_to=#{return_to}")
    assert has_element?(view, "#batch-tab-reporting.is-active")
    assert has_element?(view, "#batch-reporting")
    assert has_element?(view, "#batch-reporting-status.is-before")
    assert has_element?(view, "#batch-reporting-preview")

    refute has_element?(view, "#batch-print-labels")
  end

  test "queues more serials for the existing batch", %{
    conn: conn,
    organization: organization,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    view |> element("#batch-add-serials") |> render_click()
    assert has_element?(view, "#batch-add-serials-modal")

    view
    |> form("#batch-add-serials-form", additional_serials: %{quantity: "3"})
    |> render_submit()

    updated_batch = Manufacturing.get_batch!(organization.id, batch.id)
    operation = Repo.get_by!(GenerationOperation, manufacturer_batch_id: batch.id)

    assert updated_batch.pack_quantity == 5
    assert operation.serial_quantity == 3
    assert operation.create_shippers == false
    refute has_element?(view, "#batch-add-serials-modal")
  end

  test "opens shipment details editing from the batch header", %{
    conn: conn,
    organization: organization,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    assert has_element?(view, "#batch-edit-shipment", "Edit shipment details")

    view |> element("#batch-edit-shipment") |> render_click()

    edit_path =
      ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare?#{[mode: "edit_shipment", return_to: ~p"/manufacturer/inventory?tab=batches"]}"

    assert_redirect(view, edit_path)

    {:ok, edit_view, _html} = live(conn, edit_path)
    assert has_element?(edit_view, "#registry-shipper-setup-modal")
    assert has_element?(edit_view, "#registry-shipper-setup-form")
  end

  test "serials tab lists every serial and filters by state", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    complete_operation(organization, product, batch)

    create_serials(organization, product, batch, [
      {"BATCHA1", "available"},
      {"BATCHD9", "damaged"}
    ])

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=serials")

    assert has_element?(view, "#batch-serial-rows tr", "BATCHA1")
    assert has_element?(view, "#batch-serial-rows tr", "BATCHD9")
    assert has_element?(view, "#batch-serial-filter-damaged")
    refute has_element?(view, "#batch-serial-filter-unused")

    view |> element("#batch-serial-filter-not_packed") |> render_click()
    assert has_element?(view, "#batch-serial-rows tr", "BATCHA1")
    refute has_element?(view, "#batch-serial-rows tr", "BATCHD9")

    view |> element("#batch-serial-filter-all") |> render_click()
    view |> element("#batch-serial-search") |> render_change(%{"search" => "d9"})
    assert has_element?(view, "#batch-serial-rows tr", "BATCHD9")
    refute has_element?(view, "#batch-serial-rows tr", "BATCHA1")
  end

  test "clicking a serial opens its label preview in a drawer", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    complete_operation(organization, product, batch)
    create_serials(organization, product, batch, [{"BATCHP1", "available"}])
    serial = Repo.get_by!(Serial, serial: "BATCHP1", manufacturer_batch_id: batch.id)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=serials")

    view |> element("#preview-serial-#{serial.id}") |> render_click()

    assert has_element?(view, "#serial-preview-drawer")
    assert has_element?(view, "#serial-preview-label-#{serial.id}", "SN BATCHP1")
    assert has_element?(view, "#serial-preview-shipper", "Not packed")

    view |> element("#serial-preview-drawer-close") |> render_click()
    refute has_element?(view, "#serial-preview-drawer")
  end

  test "serials tab pages through large batches", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    complete_operation(organization, product, batch)

    entries =
      for n <- 1..55,
          do: {"PAGE-#{String.pad_leading(Integer.to_string(n), 2, "0")}", "available"}

    create_serials(organization, product, batch, entries)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=serials")

    assert has_element?(view, "#batch-serials-pagination")
    assert has_element?(view, "#batch-serial-rows tr", "PAGE-01")
    refute has_element?(view, "#batch-serial-rows tr", "PAGE-55")

    view
    |> element("#batch-serials-pagination button[phx-value-to='2']")
    |> render_click()

    assert has_element?(view, "#batch-serial-rows tr", "PAGE-11")
    refute has_element?(view, "#batch-serial-rows tr", "PAGE-01")

    Enum.each(2..5, fn page ->
      view
      |> element("#batch-serials-pagination button[phx-value-to='#{page + 1}']")
      |> render_click()
    end)

    assert has_element?(view, "#batch-serial-rows tr", "PAGE-55")
  end

  test "an admin can review and complete a ready batch", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_admin(conn, organization, nil)
    complete_operation(organization, product, batch)

    create_serials(organization, product, batch, [
      {"BATCHD1", "damaged"},
      {"BATCHU1", "unused"}
    ])

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    view |> element("#batch-primary-action") |> render_click()

    assert has_element?(view, "#batch-complete-modal")
    assert has_element?(view, "#batch-complete-confirm")
    refute has_element?(view, "#batch-complete-blockers")

    view |> element("#batch-complete-confirm") |> render_click()

    assert has_element?(view, "#batch-step-complete.is-done")
    refute has_element?(view, "#batch-complete-modal")
  end

  test "print-now batch gates completion behind packing confirmation", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_admin(conn, organization, nil)
    complete_operation(organization, product, batch)
    create_serials(organization, product, batch, [{"BATCHP1", "damaged"}])
    _shipper = completed_shipper(organization, product, batch)
    batch = enable_print_now(batch, 1)

    assert Manufacturing.batch_stage(organization.id, batch.id) ==
             :ready_to_confirm_packing

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    assert has_element?(view, "#batch-step-packing.is-current")
    assert has_element?(view, "#batch-progress-packed", "shippers checked")
    assert has_element?(view, "#batch-primary-action", "Scan shippers")

    view |> element("#batch-mark-packing-done") |> render_click()

    assert has_element?(view, "#batch-packing-modal")
    assert has_element?(view, "#batch-packing-confirm")

    view |> element("#batch-packing-confirm") |> render_click()

    assert has_element?(view, "#batch-primary-action", "Complete batch")
    assert has_element?(view, "#batch-progress-packed", "packed")
    refute has_element?(view, "#batch-progress-packed", "shippers checked")
    assert Manufacturing.get_batch!(organization.id, batch.id).packing_confirmed_at
  end

  test "shows complete blockers when the batch changes before confirmation", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_admin(conn, organization, nil)
    complete_operation(organization, product, batch)
    create_serials(organization, product, batch, [{"BATCHD2", "damaged"}])

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    view |> element("#batch-primary-action") |> render_click()
    create_serials(organization, product, batch, [{"BATCHLATE", "available"}])

    view |> element("#batch-complete-confirm") |> render_click()

    assert has_element?(view, "#batch-complete-blockers")
    assert has_element?(view, "#batch-complete-blocker-1")
    refute has_element?(view, "#batch-complete-confirm")
  end

  test "operators do not see the complete batch action", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    complete_operation(organization, product, batch)
    create_serials(organization, product, batch, [{"BATCHD3", "damaged"}])

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    assert has_element?(view, "#batch-step-complete.is-current")
    refute has_element?(view, "#batch-primary-action")
  end

  test "shows the paused reporting banner without an API key link for operators", %{
    conn: conn,
    organization: organization,
    site: site,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, site)
    {:ok, _organization} = Organizations.pause_epcis_tier(organization, "manufacturer", "bad key")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")
    assert has_element?(view, "#batch-ppb-line", "Reporting paused")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=reporting")

    assert has_element?(view, "#batch-reporting-paused")
    refute has_element?(view, "#batch-reporting-paused a")
    assert has_element?(view, "#batch-reporting-status", "Reporting paused")
  end

  test "selects outstanding serials on the batch page and declares them damaged", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)

    create_serials(organization, product, batch, [
      {"DECLARE-1", "available"},
      {"DECLARE-2", "available"}
    ])

    {:ok, shipper} =
      manufacturer_shipper_fixture(organization.id, nil, %{
        "code" => "100000000000000001",
        "gtin" => product.gtin,
        "batch" => batch.batch_no,
        "count_of_trade_items" => 1,
        "status" => "available"
      })

    declare_2 =
      Repo.get_by!(Serial, organization_id: organization.id, serial: "DECLARE-2")

    {:ok, _serial} =
      declare_2
      |> Ecto.Changeset.change(manufacturer_shipper_sscc_id: shipper.id)
      |> Repo.update()

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    render_hook(view, "review_outstanding", %{})
    assert_patch(view)

    serial_1 = Repo.get_by!(Serial, organization_id: organization.id, serial: "DECLARE-1")
    refute has_element?(view, "#select-serial-#{declare_2.id}")

    view |> element("#select-serial-#{serial_1.id}") |> render_click()
    assert has_element?(view, "#batch-selection-count", "1 selected")

    view |> element("#batch-mark-damaged") |> render_click()
    assert has_element?(view, "#batch-declare-modal")
    assert has_element?(view, "#batch-declare-serials", "DECLARE-1")

    view
    |> form("#batch-declare-form", declaration: %{note: "broken"})
    |> render_submit()

    refute has_element?(view, "#batch-declare-modal")
    refute has_element?(view, "#batch-selection-bar")

    assert Repo.get_by!(Serial, organization_id: organization.id, serial: "DECLARE-1").status ==
             "damaged"
  end

  test "packs selected serials by opening the shipper builder with them ticked", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    create_serials(organization, product, batch, [{"PACK-1", "available"}])

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")
    render_hook(view, "review_outstanding", %{})

    serial = Repo.get_by!(Serial, organization_id: organization.id, serial: "PACK-1")
    view |> element("#select-serial-#{serial.id}") |> render_click()

    assert {:error, {:live_redirect, %{to: to}}} =
             view |> element("#batch-pack-selected") |> render_click()

    assert to =~ "/manufacturer/aggregations/batches/#{batch.id}/prepare"
    assert URI.decode_query(URI.parse(to).query)["serials"] == "PACK-1"
  end

  test "serials sealed from the GS1 service show on the batch page", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)

    shipper =
      Repo.insert!(%ThamaniDawa.Manufacturing.ShipperSscc{
        organization_id: organization.id,
        code: "100000000000000077",
        gtin: product.gtin,
        batch: batch.batch_no,
        count_of_trade_items: 2,
        packed_serials: ["EXT1", "EXT2"],
        status: "completed"
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=serials")

    refute has_element?(view, "#batch-step-serials.is-current")

    for code <- ["EXT1", "EXT2"] do
      serial = Repo.get_by!(Serial, organization_id: organization.id, serial: code)
      assert serial.manufacturer_batch_id == batch.id
      assert serial.manufacturer_shipper_sscc_id == shipper.id
    end
  end

  test "the shippers tab prints every shipper label and exports shippers with serials", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)

    for {code, serials} <- [
          {"100000000000000077", ["EXT1", "EXT2"]},
          {"100000000000000084", ["EXT3", "EXT4"]}
        ] do
      Repo.insert!(%ThamaniDawa.Manufacturing.ShipperSscc{
        organization_id: organization.id,
        code: code,
        gtin: product.gtin,
        batch: batch.batch_no,
        count_of_trade_items: 2,
        packed_serials: serials,
        status: "completed"
      })
    end

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=shippers")

    view |> element("#batch-shippers-print-all") |> render_click()

    assert has_element?(
             view,
             "#batch-print-all-shipper-labels[data-print-title='#{product.gtin}-BATCH1-shipper-labels']"
           )

    assert has_element?(
             view,
             "#batch-all-shipper-labels .printable-sscc-label",
             "100000000000000077"
           )

    assert has_element?(
             view,
             "#batch-all-shipper-labels .printable-sscc-label",
             "100000000000000084"
           )

    conn =
      get(conn, ~p"/manufacturer/products/#{product.gtin}/batches/BATCH1/shippers/export")

    assert response(conn, 200)

    assert get_resp_header(conn, "content-disposition") == [
             ~s(attachment; filename="#{product.gtin}-BATCH1-shippers-serials.xlsx")
           ]
  end

  test "a completed batch offers no serial selection", %{
    conn: conn,
    organization: organization,
    product: product,
    batch: batch
  } do
    conn = log_in_operator(conn, organization, nil)
    create_serials(organization, product, batch, [{"DECLARE-3", "available"}])

    {:ok, _batch} =
      batch
      |> Ecto.Changeset.change(manufacturing_completed_at: DateTime.utc_now(:second))
      |> Repo.update()

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=serials")

    refute has_element?(view, "#batch-serial-select-page")
    refute has_element?(view, "#batch-outstanding")
  end

  defp log_in_admin(conn, organization, site) do
    site = site || manufacturing_site_fixture(organization.id)
    site_id = if is_struct(site), do: site.id, else: site

    user =
      AccountsFixtures.staff_fixture(%{
        organization_id: organization.id,
        site_ids: [site_id],
        roles: [:admin, :manufacturer]
      })

    conn |> init_test_session(%{}) |> log_in_user(user)
  end

  defp log_in_operator(conn, organization, site) do
    site_id = site || manufacturing_site_fixture(organization.id)
    site_id = if is_struct(site_id), do: site_id.id, else: site_id

    user =
      manufacturer_user_fixture(%{
        organization_id: organization.id,
        site_id: site_id
      })

    conn |> init_test_session(%{}) |> log_in_user(user)
  end

  defp enable_print_now(batch, expected_shipper_count) do
    batch
    |> Ecto.Changeset.change(
      shipper_labels_requested: true,
      expected_shipper_count: expected_shipper_count
    )
    |> Repo.update!()
  end

  defp completed_shipper(organization, product, batch) do
    body =
      "06160000" <>
        String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 9, "0")

    code = body <> Integer.to_string(Sscc.mod10_check_digit(body))

    {:ok, shipper} =
      manufacturer_shipper_fixture(organization.id, nil, %{
        code: code,
        gtin: product.gtin,
        batch: batch.batch_no,
        count_of_trade_items: 1,
        status: "completed"
      })

    {:ok, _link} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)
    shipper
  end

  defp complete_operation(organization, product, batch) do
    %GenerationOperation{
      organization_id: organization.id,
      manufacturer_product_id: product.id,
      manufacturer_batch_id: batch.id,
      operation_key: UUID.generate(),
      serial_quantity: 2,
      sscc_quantity: 0,
      status: "completed",
      serial_allocation_status: "completed",
      sscc_allocation_status: "not_required",
      create_shippers: false,
      serials_allocated_at: DateTime.utc_now(:second)
    }
    |> Repo.insert!()
  end

  defp create_serials(organization, product, batch, entries) do
    Enum.each(entries, fn {value, status} ->
      %Serial{
        organization_id: organization.id,
        manufacturer_product_id: product.id,
        manufacturer_batch_id: batch.id,
        serial: value,
        status: status
      }
      |> Repo.insert!()
    end)
  end
end
