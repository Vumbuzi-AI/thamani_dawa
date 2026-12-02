defmodule ThamaniDawaWeb.ManufacturerBatchPackLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Ecto.Query
  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias Ecto.UUID
  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.GenerationOperation
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    product = manufacturer_product_fixture(organization.id, %{name: "Amoxicillin 500mg"})

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        batch_no: "BATCH-1",
        from_gln: site.gln,
        pack_quantity: 4,
        packs_per_shipper: 2
      })
      |> Ecto.Changeset.change(shipper_labels_requested: true, expected_shipper_count: 2)
      |> Repo.update!()

    operation = operation(organization, product, batch)
    first = registered_shipper(organization, product, batch, operation, 1, ["S1", "S2"])
    second = registered_shipper(organization, product, batch, operation, 2, ["S3", "S4"])

    user =
      AccountsFixtures.staff_fixture(%{
        organization_id: organization.id,
        site_ids: [site.id],
        roles: [:admin, :manufacturer]
      })

    %{
      conn: conn |> init_test_session(%{}) |> log_in_user(user),
      user: user,
      organization: organization,
      batch: batch,
      first: first,
      second: second
    }
  end

  test "batch overview sends combined batches to the scan check", %{conn: conn, batch: batch} do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")

    assert has_element?(view, "#batch-lifecycle", "Awaiting packing")
    assert has_element?(view, "#batch-progress-packed", "0 of 2 shippers checked")
    assert has_element?(view, "#batch-primary-action", "Scan shippers")
    assert has_element?(view, "#batch-mark-packing-done")
  end

  test "rejects serials before a shipper and serials from another shipper", %{
    conn: conn,
    batch: batch,
    first: first
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}/pack")

    scan(view, "S1")
    assert has_element?(view, "#pack-feedback-error", "Scan a shipper label first")

    scan(view, first.code)
    assert has_element?(view, "#pack-shipper-state-#{first.id}", "Scanning")

    scan(view, "S3")
    assert has_element?(view, "#pack-feedback-error", "Belongs in shipper")

    scan(view, "NOPE")
    assert has_element?(view, "#pack-feedback-error", "Not a serial registered")
  end

  test "checks each shipper and confirms packing when all are checked", %{
    conn: conn,
    organization: organization,
    batch: batch,
    first: first,
    second: second
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}/pack")

    scan(view, first.code)
    scan(view, "S1")
    scan(view, "S1")
    assert has_element?(view, "#pack-feedback-error", "Already scanned")
    scan(view, "S2")

    assert has_element?(view, "#pack-shipper-state-#{first.id}", "Checked")
    assert has_element?(view, "#pack-progress-badge", "1 of 2 checked")
    assert Repo.get!(ShipperSscc, first.id).packed_at
    refute Manufacturing.get_batch!(organization.id, batch.id).packing_confirmed_at

    scan(view, second.code)
    scan(view, "S3")

    assert {:error, {:live_redirect, %{to: to}}} =
             view |> form("#pack-scan-form", scan: %{code: "S4"}) |> render_submit()

    assert to == ~p"/manufacturer/batches/#{batch.id}"
    assert Manufacturing.get_batch!(organization.id, batch.id).packing_confirmed_at
  end

  test "mark_shipper_packed refuses a serial set that does not match", %{
    user: user,
    organization: organization,
    batch: batch,
    first: first
  } do
    scope = %ThamaniDawa.Accounts.Scope{user: user, organization_id: organization.id}

    assert {:error, :serials_mismatch} =
             Manufacturing.mark_shipper_packed(scope, organization.id, batch.id, first.id, ["S1"])

    refute Repo.get!(ShipperSscc, first.id).packed_at
  end

  test "the aggregation page sends a prepacked batch to the packing check", %{
    conn: conn,
    batch: batch
  } do
    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare")

    assert to == ~p"/manufacturer/batches/#{batch.id}/pack"
    assert Repo.reload!(batch).shipper_preparation_method == nil
  end

  test "aggregation operations refuse a prepacked batch", %{
    user: user,
    organization: organization,
    batch: batch
  } do
    assert {:error, :prepacked_batch} =
             ThamaniDawa.Manufacturing.Operations.prepare_shippers(
               organization.id,
               batch.id,
               "during_packing"
             )

    assert {:error, :prepacked_batch} =
             ThamaniDawa.Manufacturing.Operations.start_shipper_session(
               organization.id,
               user.id,
               batch.id
             )
  end

  test "a prepacked batch stays generating until its shippers are confirmed", %{
    conn: conn,
    organization: organization,
    batch: batch
  } do
    Repo.update_all(
      from(o in GenerationOperation, where: o.manufacturer_batch_id == ^batch.id),
      set: [sscc_allocation_status: "allocating"]
    )

    assert Manufacturing.batch_lifecycle(organization.id, batch.id) == :generating

    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}")
    refute has_element?(view, "#batch-primary-action", "Create shippers")
  end

  defp scan(view, code),
    do: view |> form("#pack-scan-form", scan: %{code: code}) |> render_submit()

  defp operation(organization, product, batch) do
    %GenerationOperation{
      organization_id: organization.id,
      manufacturer_product_id: product.id,
      manufacturer_batch_id: batch.id,
      operation_key: UUID.generate(),
      serial_quantity: 4,
      sscc_quantity: 2,
      status: "completed",
      serial_allocation_status: "completed",
      sscc_allocation_status: "completed",
      create_shippers: true,
      serials_allocated_at: DateTime.utc_now(:second)
    }
    |> Repo.insert!()
  end

  defp registered_shipper(organization, product, batch, operation, index, serials) do
    body =
      "06160000" <>
        String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 9, "0")

    {:ok, shipper} =
      Manufacturing.create_manual_sscc(organization.id, nil, %{
        code: body <> Integer.to_string(Sscc.mod10_check_digit(body)),
        gtin: product.gtin,
        batch: batch.batch_no,
        count_of_trade_items: length(serials),
        packed_serials: serials,
        status: "completed"
      })

    shipper =
      shipper
      |> Ecto.Changeset.change(generation_operation_id: operation.id, shipper_index: index)
      |> Repo.update!()

    {:ok, _link} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    Enum.each(serials, fn value ->
      %Serial{
        organization_id: organization.id,
        manufacturer_product_id: product.id,
        manufacturer_batch_id: batch.id,
        manufacturer_shipper_sscc_id: shipper.id,
        serial: value,
        status: "available"
      }
      |> Repo.insert!()
    end)

    shipper
  end
end
