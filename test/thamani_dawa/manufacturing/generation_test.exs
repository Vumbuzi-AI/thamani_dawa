defmodule ThamaniDawa.Manufacturing.GenerationTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing.Generation
  alias ThamaniDawa.Manufacturing.GenerationOperation
  alias ThamaniDawa.Manufacturing.GenerationRequest
  alias ThamaniDawa.Manufacturing.IdentifierAllocationWorker
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Repo

  @destination_gln "0614141000784"

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    product = manufacturer_product_fixture(organization.id)

    %{organization: organization, site: site, product: product}
  end

  defp put_generation_config(overrides) do
    previous = Application.get_env(:thamani_dawa, Generation, [])
    Application.put_env(:thamani_dawa, Generation, Keyword.merge(previous, overrides))
    on_exit(fn -> Application.put_env(:thamani_dawa, Generation, previous) end)
  end

  defp prepare(ctx, overrides \\ %{}) do
    attrs =
      %{
        "batch_no" => "GEN#{System.unique_integer([:positive])}",
        "production_date" => "2026-01-05",
        "expiry_date" => "2027-01-05",
        "pack_quantity" => "4",
        "packs_per_shipper" => "2",
        "from_gln" => ctx.site.gln,
        "from_company_name" => "Test Origin Company",
        "from_address" => "Test Origin Address"
      }
      |> Map.merge(overrides)

    {:ok, result} =
      Operations.prepare_generation(ctx.product.organization_id, ctx.product.id, attrs)

    result
  end

  defp with_shippers(overrides \\ %{}) do
    Map.merge(
      %{
        "create_shippers" => true,
        "order_number" => "PO-#{System.unique_integer([:positive])}",
        "to_gln" => @destination_gln,
        "to_company_name" => "Afya Test Org",
        "to_address" => "Nairobi, Kenya"
      },
      overrides
    )
  end

  defp requests(operation) do
    Repo.all(
      from r in GenerationRequest,
        where: r.manufacturer_generation_operation_id == ^operation.id,
        order_by: [asc: r.chunk_index, asc: r.id]
    )
  end

  defp serial_count(batch),
    do: Repo.aggregate(from(s in Serial, where: s.manufacturer_batch_id == ^batch.id), :count)

  defp shippers(batch),
    do: Repo.all(from(s in ShipperSscc, where: s.manufacturer_batch_id == ^batch.id))

  defp packing_event_shipper_ids(batch) do
    Repo.all(
      from e in ThamaniDawa.Epcis.OutboxEvent,
        where:
          e.manufacturer_batch_id == ^batch.id and e.event_type == "packing" and
            e.source_type == "manufacturer_shipper_sscc",
        order_by: [asc: e.source_id],
        select: e.source_id
    )
  end

  defp packed_counts(batch) do
    batch
    |> shippers()
    |> Enum.map(fn shipper ->
      Repo.aggregate(
        from(s in Serial, where: s.manufacturer_shipper_sscc_id == ^shipper.id),
        :count
      )
    end)
    |> Enum.sort(:desc)
  end

  defp reconcile_unknown(operation) do
    for request <- requests(operation), request.status in ["unknown", "reconciling"] do
      Generation.reconcile_request_by_id(request.id)
    end
  end

  describe "serials only" do
    test "a lost response is imported from GS1 without a second create", ctx do
      %{batch: batch, operation: operation} = prepare(ctx)

      MemberApiStub.lose_next_response(:unavailable)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)
      assert [%{status: "unknown"}] = requests(operation)
      assert serial_count(batch) == 0

      reconcile_unknown(operation)

      assert serial_count(batch) == 4
      assert length(MemberApiStub.serial_requests()) == 1
      assert Repo.reload!(operation).status == "completed"
    end

    test "a request GS1 never received is sent again", ctx do
      %{batch: batch, operation: operation} = prepare(ctx)

      MemberApiStub.drop_next_request(:unavailable)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)
      assert serial_count(batch) == 0

      reconcile_unknown(operation)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert serial_count(batch) == 4
      assert [%{resend_count: 1}] = requests(operation)
      assert Repo.reload!(operation).status == "completed"
    end

    test "an operation awaiting a GS1 check is never sent again by allocation", ctx do
      %{operation: operation} = prepare(ctx)

      MemberApiStub.fail_next(:unavailable)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)
      assert Repo.reload!(operation).status == "needs_attention"

      assert {:ok, _} = Operations.allocate_identifiers(operation.id)
      assert length(MemberApiStub.serial_requests()) == 1
    end

    test "large batches are split into several requests", ctx do
      put_generation_config(serial_chunk_size: 4)
      %{batch: batch, operation: operation} = prepare(ctx, %{"pack_quantity" => "10"})

      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert Enum.map(requests(operation), & &1.serial_count) == [4, 4, 2]
      assert serial_count(batch) == 10
    end
  end

  describe "serials and shippers, created separately" do
    test "creates one shipper per case from the confirmed serials", ctx do
      %{batch: batch, operation: operation} = prepare(ctx, with_shippers())

      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert serial_count(batch) == 4
      assert length(shippers(batch)) == 2
      assert length(MemberApiStub.shipper_sscc_requests()) == 2
      assert Enum.all?(MemberApiStub.serial_requests(), &(&1["create_shippers"] == false))
      assert packing_event_shipper_ids(batch) == []
      assert Enum.all?(shippers(batch), &(&1.status == "awaiting_packing"))
    end

    test "an uneven batch puts the remainder in a partial last shipper", ctx do
      %{batch: batch, operation: operation} =
        prepare(ctx, with_shippers(%{"pack_quantity" => "5"}))

      assert batch.expected_shipper_count == 3
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert serial_count(batch) == 5
      assert packed_counts(batch) == [2, 2, 1]
      assert Repo.reload!(operation).status == "completed"
    end

    test "a lost shipper response is recovered from GS1's serial-to-shipper data", ctx do
      MemberApiStub.report_shipper_ssccs()
      %{batch: batch, operation: operation} = prepare(ctx, with_shippers())

      MemberApiStub.lose_next_shipper_response(:unavailable)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)
      assert shippers(batch) == []

      reconcile_unknown(operation)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert serial_count(batch) == 4
      assert length(shippers(batch)) == 2
      assert length(MemberApiStub.shipper_sscc_requests()) == 2
      assert Repo.reload!(operation).status == "completed"
    end
  end

  describe "serials and shippers in one GS1 call" do
    setup do
      put_generation_config(combined_shipper_creation: true)
      :ok
    end

    test "sends one combined request and maps serials by primary_serials", ctx do
      %{batch: batch, operation: operation} = prepare(ctx, with_shippers())

      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert [request] = MemberApiStub.serial_requests()
      assert request["create_shippers"] == true
      assert request["shipper_qty"] == "2"
      assert MemberApiStub.shipper_sscc_requests() == []

      assert serial_count(batch) == 4
      assert [_, _] = batch_shippers = shippers(batch)

      for shipper <- batch_shippers do
        packed =
          Repo.aggregate(
            from(s in Serial, where: s.manufacturer_shipper_sscc_id == ^shipper.id),
            :count
          )

        assert packed == 2
      end

      assert packing_event_shipper_ids(batch) == []
      assert Enum.all?(batch_shippers, &(&1.status == "awaiting_packing"))
    end

    test "an uneven batch sends full shippers combined and packs the remainder separately",
         ctx do
      %{batch: batch, operation: operation} =
        prepare(ctx, with_shippers(%{"pack_quantity" => "5"}))

      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert [combined, remainder] =
               Enum.sort_by(MemberApiStub.serial_requests(), & &1["create_shippers"], :desc)

      assert combined["trade_item_qty"] == "4"
      assert remainder["trade_item_qty"] == "1"
      assert remainder["create_shippers"] == false
      assert length(MemberApiStub.shipper_sscc_requests()) == 1

      assert serial_count(batch) == 5
      assert packed_counts(batch) == [2, 2, 1]
      assert Repo.reload!(operation).status == "completed"
    end
  end

  describe "GS1 idempotency keys" do
    test "with keys enabled, an unknown request is still looked up before any resend", ctx do
      put_generation_config(gs1_idempotency: true)
      %{batch: batch, operation: operation} = prepare(ctx)

      MemberApiStub.lose_next_response(:unavailable)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)
      assert [%{status: "unknown", idempotency_key: key}] = requests(operation)
      assert is_binary(key)

      reconcile_unknown(operation)

      assert serial_count(batch) == 4
      assert length(MemberApiStub.serial_requests()) == 1
      assert [%{resend_count: 0}] = requests(operation)
    end
  end

  describe "progress" do
    test "has no estimate before anything is sent", ctx do
      %{operation: operation} = prepare(ctx)

      assert %{done: 0, total: 4, seconds_left: nil} =
               Generation.progress(Repo.reload!(operation))
    end

    test "uses the running speed once some serials are in", ctx do
      %{operation: operation} = prepare(ctx)
      started = DateTime.utc_now() |> DateTime.add(-20) |> DateTime.truncate(:second)

      Generation.ensure_requests!(
        operation,
        Repo.get!(ThamaniDawa.Manufacturing.Batch, operation.manufacturer_batch_id),
        ctx.product
      )

      Repo.update_all(
        from(r in GenerationRequest,
          where: r.manufacturer_generation_operation_id == ^operation.id
        ),
        set: [sent_at: started]
      )

      operation =
        operation
        |> Repo.reload!()
        |> Ecto.Changeset.change(serials_confirmed_count: 2)
        |> Repo.update!()

      assert %{done: 2, total: 4, seconds_left: left} = Generation.progress(operation)
      assert left in 19..21
    end

    test "reports nothing left once complete", ctx do
      %{operation: operation} = prepare(ctx)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert %{done: 4, total: 4, seconds_left: 0} =
               Generation.progress(Repo.reload!(operation))
    end
  end

  describe "waiting for GS1 to catch up" do
    test "an empty lookup right after an unclear reply does not resend", ctx do
      put_generation_config(reconcile_settle_seconds: 600)
      %{batch: batch, operation: operation} = prepare(ctx)

      MemberApiStub.drop_next_request(:unavailable)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      assert [{:ok, %{result: :awaiting_gs1}}] = reconcile_unknown(operation)
      assert [%{status: "unknown", resend_count: 0}] = requests(operation)
      assert serial_count(batch) == 0
      assert MemberApiStub.serial_requests() == []
    end

    test "once the wait has passed, an empty lookup resends", ctx do
      put_generation_config(reconcile_settle_seconds: 600)
      %{operation: operation} = prepare(ctx)

      MemberApiStub.drop_next_request(:unavailable)
      assert {:ok, _} = Operations.allocate_identifiers(operation.id)

      long_ago = DateTime.utc_now() |> DateTime.add(-601) |> DateTime.truncate(:second)

      Repo.update_all(
        from(r in GenerationRequest,
          where: r.manufacturer_generation_operation_id == ^operation.id
        ),
        set: [last_attempted_at: long_ago]
      )

      reconcile_unknown(operation)
      assert [%{status: "pending", resend_count: 1}] = requests(operation)
    end
  end

  describe "interrupted work" do
    test "the sweep moves a stuck request to unknown", ctx do
      %{operation: operation} = prepare(ctx)

      [request] =
        Generation.ensure_requests!(
          operation,
          Repo.get!(ThamaniDawa.Manufacturing.Batch, operation.manufacturer_batch_id),
          ctx.product
        )

      stale = DateTime.utc_now() |> DateTime.add(-3_600) |> DateTime.truncate(:second)

      Repo.update_all(from(r in GenerationRequest, where: r.id == ^request.id),
        set: [status: "in_flight", updated_at: stale]
      )

      assert :ok = Generation.sweep_stuck_requests()
      assert Repo.get!(GenerationRequest, request.id).status == "unknown"
    end

    test "the worker cancels generation for a completed batch", ctx do
      %{batch: batch, operation: operation} = prepare(ctx)

      batch
      |> Ecto.Changeset.change(
        manufacturing_completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
      )
      |> Repo.update!()

      assert {:cancel, :batch_completed} =
               IdentifierAllocationWorker.perform(%Oban.Job{
                 args: %{"operation_id" => operation.id}
               })

      assert MemberApiStub.serial_requests() == []
      assert %GenerationOperation{} = Repo.reload!(operation)
    end
  end
end
