defmodule ThamaniDawa.Manufacturing.BatchLifecycleTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias Ecto.UUID
  alias ThamaniDawa.AuditLog
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.AggregationSession
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.GenerationOperation
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Manufacturing.SerialDeclaration
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Manufacturing.SsccBatch
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  @gs <<29>>
  @destination_gln "0614141000784"
  @allocated_at ~U[2026-01-02 03:04:05Z]

  setup do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    operator = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    admin = staff_fixture(%{organization_id: organization.id, role: :admin, site_id: site.id})
    product = manufacturer_product_fixture(organization.id)

    batch =
      manufacturer_batch_fixture(organization.id, product.id, %{
        from_gln: site.gln,
        to_gln: @destination_gln,
        pack_quantity: 10,
        packs_per_shipper: 2
      })

    %{
      organization: organization,
      site: site,
      operator: operator,
      admin: admin,
      product: product,
      batch: batch
    }
  end

  test "reconciliation derives every figure from records", ctx do
    serials = serial_fixture(ctx, 10)
    _operation = operation_fixture(ctx, serials, @allocated_at)
    shipper = shipper_fixture(ctx, "completed")

    serials
    |> Enum.take(7)
    |> Enum.each(&pack!(&1, shipper))

    serials
    |> Enum.slice(7, 2)
    |> Enum.each(&set_status!/1)

    set_status(Enum.at(serials, 9), "unused")

    reconciliation = Manufacturing.batch_reconciliation(ctx.organization.id, ctx.batch)

    assert reconciliation.generated == 10
    assert reconciliation.packed == 7
    assert reconciliation.damaged == 2
    assert reconciliation.unused == 1
    assert reconciliation.outstanding == 0
    assert reconciliation.completed_shippers == 1
    assert reconciliation.allocated_unused_shippers == 0
    assert reconciliation.awaiting_verification == 0
    assert Manufacturing.batch_lifecycle(ctx.batch) == :ready_to_complete
  end

  test "reconciliation still counts serials as packed after their shipper ships", ctx do
    serials = serial_fixture(ctx, 4)
    _operation = operation_fixture(ctx, serials, @allocated_at)
    shipped = shipper_fixture(ctx, "in_transit")

    Enum.each(serials, &pack!(&1, shipped))

    reconciliation = Manufacturing.batch_reconciliation(ctx.organization.id, ctx.batch)

    assert reconciliation.packed == 4
    assert reconciliation.outstanding == 0
    assert reconciliation.completed_shippers == 1
  end

  test "large reconciliation uses records rather than stored counters", ctx do
    now = DateTime.utc_now(:second)

    Repo.insert_all(
      Serial,
      for n <- 1..1000 do
        %{
          organization_id: ctx.organization.id,
          manufacturer_product_id: ctx.product.id,
          manufacturer_batch_id: ctx.batch.id,
          serial: "BIG-#{ctx.batch.id}-#{n}",
          inserted_at: now,
          updated_at: now
        }
      end
    )

    _operation = operation_fixture(ctx, [], @allocated_at)
    shipper = shipper_fixture(ctx, "completed")

    ids =
      Repo.all(
        from s in Serial,
          where: s.manufacturer_batch_id == ^ctx.batch.id,
          order_by: [asc: s.serial],
          select: s.id
      )

    Repo.update_all(
      from(s in Serial, where: s.id in ^Enum.take(ids, 970)),
      set: [manufacturer_shipper_sscc_id: shipper.id]
    )

    Repo.update_all(
      from(s in Serial, where: s.id in ^Enum.slice(ids, 970, 20)),
      set: [status: "damaged"]
    )

    Repo.update_all(
      from(s in Serial, where: s.id in ^Enum.slice(ids, 990, 10)),
      set: [status: "unused"]
    )

    Repo.update_all(
      from(b in Batch, where: b.id == ^ctx.batch.id),
      set: [issued_count: 1, packed_count: 2]
    )

    reconciliation = Manufacturing.batch_reconciliation(ctx.organization.id, ctx.batch)

    assert reconciliation.generated == 1000
    assert reconciliation.packed == 970
    assert reconciliation.damaged == 20
    assert reconciliation.unused == 10
    assert reconciliation.outstanding == 0
    assert Manufacturing.batch_lifecycle(ctx.batch) == :ready_to_complete
  end

  test "outstanding serials and open sessions produce structured completion blockers", ctx do
    serials = serial_fixture(ctx, 10)
    shipper = shipper_fixture(ctx, "completed")
    pack!(hd(serials), shipper)
    set_status(Enum.at(serials, 1), "damaged")
    set_status(Enum.at(serials, 2), "unused")
    session = session_fixture(ctx)

    assert {:error, {:not_ready, blockers}} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    kinds = Enum.map(blockers, & &1.kind)
    assert :outstanding_serials in kinds
    assert :open_sessions in kinds

    for blocker <- blockers do
      assert is_binary(blocker.message)
      assert String.starts_with?(blocker.path, "/manufacturer/")
    end

    assert Enum.find(blockers, &(&1.kind == :open_sessions)).path ==
             "/manufacturer/aggregations/#{session.id}"
  end

  test "shippers awaiting verification block completion with a link", ctx do
    serials = serial_fixture(ctx, 3)
    _operation = operation_fixture(ctx, serials, @allocated_at)
    shipper = shipper_fixture(ctx, "awaiting_verification")

    pack!(hd(serials), shipper)
    set_status(Enum.at(serials, 1), "damaged")
    set_status(Enum.at(serials, 2), "unused")

    reconciliation = Manufacturing.batch_reconciliation(ctx.organization.id, ctx.batch)
    assert reconciliation.awaiting_verification == 1
    assert reconciliation.outstanding == 1
    assert Manufacturing.batch_lifecycle(ctx.batch) == :ready_to_pack

    assert {:error, {:not_ready, blockers}} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    awaiting = Enum.find(blockers, &(&1.kind == :awaiting_verification))
    assert awaiting.path == "/manufacturer/aggregations/batches/#{ctx.batch.id}/prepare"
  end

  test "confirming packing packs awaiting shippers and records their aggregation", ctx do
    serials = serial_fixture(ctx, 3)
    _operation = operation_fixture(ctx, serials, @allocated_at)
    shipper = shipper_fixture(ctx, "awaiting_packing")
    Enum.each(serials, &pack!(&1, shipper))
    set_status(Enum.at(serials, 2), "damaged")

    batch =
      ctx.batch
      |> Ecto.Changeset.change(shipper_labels_requested: true, expected_shipper_count: 1)
      |> Repo.update!()

    scope = Authorization.scope_for_user(ctx.admin)

    assert Manufacturing.batch_stage(ctx.organization.id, batch.id) ==
             :ready_to_confirm_packing

    refute Repo.exists?(
             from e in OutboxEvent,
               where: e.event_type == "packing" and e.source_id == ^shipper.id
           )

    assert {:ok, _confirmed} =
             Manufacturing.confirm_packing(scope, ctx.organization.id, batch.id)

    packed = Repo.reload!(shipper)
    assert packed.status == "completed"
    assert packed.packed_by_id == ctx.admin.id
    assert packed.count_of_trade_items == 2

    assert packed.packed_serials ==
             serials |> Enum.take(2) |> Enum.map(& &1.serial) |> Enum.sort()

    assert Repo.exists?(
             from e in OutboxEvent,
               where:
                 e.event_type == "packing" and e.source_type == "manufacturer_shipper_sscc" and
                   e.source_id == ^shipper.id
           )
  end

  describe "declaring serials of a shipper awaiting packing" do
    setup ctx do
      serials = serial_fixture(ctx, 3)
      _operation = operation_fixture(ctx, serials, @allocated_at)

      shipper =
        ctx
        |> shipper_fixture("awaiting_packing")
        |> Ecto.Changeset.change(
          manufacturer_batch_id: ctx.batch.id,
          count_of_trade_items: 3,
          packed_serials: Enum.map(serials, & &1.serial)
        )
        |> Repo.update!()

      Enum.each(serials, &pack!(&1, shipper))

      batch =
        ctx.batch
        |> Ecto.Changeset.change(
          shipper_labels_requested: true,
          expected_shipper_count: 1,
          packed_count: 3
        )
        |> Repo.update!()

      %{
        serials: serials,
        shipper: shipper,
        batch: batch,
        scope: Authorization.scope_for_user(ctx.admin)
      }
    end

    test "removes the serials from the shipper and declares them", ctx do
      [first | _] = ctx.serials

      assert {:ok, declaration} =
               Manufacturing.declare_shipper_serials(
                 ctx.scope,
                 ctx.organization.id,
                 ctx.shipper.id,
                 "damaged",
                 [first.serial],
                 note: "crushed"
               )

      assert declaration.kind == "damaged"

      declared = Repo.reload!(first)
      assert declared.status == "damaged"
      assert is_nil(declared.manufacturer_shipper_sscc_id)

      shipper = Repo.reload!(ctx.shipper)
      assert shipper.status == "awaiting_packing"
      assert shipper.count_of_trade_items == 2
      refute first.serial in shipper.packed_serials
      assert Repo.reload!(ctx.batch).packed_count == 2

      assert {:ok, _} =
               Manufacturing.confirm_packing(ctx.scope, ctx.organization.id, ctx.batch.id)

      packed = Repo.reload!(ctx.shipper)
      assert packed.status == "completed"
      assert packed.count_of_trade_items == 2
    end

    test "refuses serials that are not in the shipper", ctx do
      other =
        %Serial{
          organization_id: ctx.organization.id,
          manufacturer_product_id: ctx.product.id,
          manufacturer_batch_id: ctx.batch.id
        }
        |> Serial.changeset(%{serial: "LOOSE#{ctx.batch.id}"})
        |> Repo.insert!()

      assert {:error, {:invalid_serials, [%{reason: :not_in_shipper}]}} =
               Manufacturing.declare_shipper_serials(
                 ctx.scope,
                 ctx.organization.id,
                 ctx.shipper.id,
                 "unused",
                 [other.serial],
                 []
               )
    end

    test "is locked once packing is confirmed", ctx do
      assert {:ok, _} =
               Manufacturing.confirm_packing(ctx.scope, ctx.organization.id, ctx.batch.id)

      assert {:error, :shipper_locked} =
               Manufacturing.declare_shipper_serials(
                 ctx.scope,
                 ctx.organization.id,
                 ctx.shipper.id,
                 "damaged",
                 [hd(ctx.serials).serial],
                 []
               )
    end
  end

  test "print-now batches require packing confirmation before completion", ctx do
    serials = serial_fixture(ctx, 2)
    _operation = operation_fixture(ctx, serials, @allocated_at)
    shipper = shipper_fixture(ctx, "completed")
    pack!(hd(serials), shipper)
    set_status(Enum.at(serials, 1), "damaged")

    batch =
      ctx.batch
      |> Ecto.Changeset.change(shipper_labels_requested: true, expected_shipper_count: 1)
      |> Repo.update!()

    ctx = %{ctx | batch: batch}
    scope = Authorization.scope_for_user(ctx.admin)

    assert Manufacturing.batch_stage(ctx.organization.id, batch.id) ==
             :ready_to_confirm_packing

    assert {:error, {:not_ready, blockers}} =
             Manufacturing.complete_batch(scope, ctx.organization.id, batch.id)

    assert Enum.find(blockers, &(&1.kind == :packing_not_confirmed))

    assert {:ok, confirmed} =
             Manufacturing.confirm_packing(scope, ctx.organization.id, batch.id)

    assert confirmed.packing_confirmed_by_id == ctx.admin.id

    assert {:ok, completed} =
             Manufacturing.complete_batch(scope, ctx.organization.id, batch.id)

    assert completed.manufacturing_completed_at
  end

  test "packing confirmation rechecks ownership, serials, shippers and lifecycle", ctx do
    batch =
      ctx.batch
      |> Ecto.Changeset.change(shipper_labels_requested: true, expected_shipper_count: 1)
      |> Repo.update!()

    ctx = %{ctx | batch: batch}
    serials = serial_fixture(ctx, 2)
    _operation = operation_fixture(ctx, serials, @allocated_at)
    shipper = shipper_fixture(ctx, "completed")
    pack!(hd(serials), shipper)
    scope = Authorization.scope_for_user(ctx.admin)

    assert {:error, {:not_ready, blockers}} =
             Manufacturing.confirm_packing(scope, ctx.organization.id, batch.id)

    assert Enum.find(blockers, &(&1.kind == :outstanding_serials))

    set_status(Enum.at(serials, 1), "damaged")

    batch
    |> Ecto.Changeset.change(expected_shipper_count: 2)
    |> Repo.update!()

    assert {:error, {:not_ready, blockers}} =
             Manufacturing.confirm_packing(scope, ctx.organization.id, batch.id)

    assert Enum.find(blockers, &(&1.kind == :print_now_shippers_incomplete))

    batch
    |> Repo.reload!()
    |> Ecto.Changeset.change(expected_shipper_count: 1)
    |> Repo.update!()

    other_organization = manufacturer_organization_fixture()
    other_site = manufacturing_site_fixture(other_organization.id)

    other_admin =
      staff_fixture(%{
        organization_id: other_organization.id,
        role: :admin,
        site_id: other_site.id
      })

    assert {:error, :unauthorized} =
             Manufacturing.confirm_packing(
               Authorization.scope_for_user(other_admin),
               ctx.organization.id,
               batch.id
             )

    assert {:ok, _confirmed} =
             Manufacturing.confirm_packing(scope, ctx.organization.id, batch.id)

    assert {:error, :already_confirmed} =
             Manufacturing.confirm_packing(scope, ctx.organization.id, batch.id)

    batch
    |> Ecto.Changeset.change(manufacturing_completed_at: DateTime.utc_now(:second))
    |> Repo.update!()

    assert {:error, :already_completed} =
             Manufacturing.confirm_packing(scope, ctx.organization.id, batch.id)
  end

  test "lifecycle covers generating, ready to pack, packing, completed and attention", ctx do
    %{batch: batch, operation: operation} =
      prepare_generation(ctx.product, %{
        "batch_no" => "GEN-#{System.unique_integer([:positive])}",
        "pack_quantity" => "4",
        "packs_per_shipper" => "2"
      })

    assert Manufacturing.batch_lifecycle(operation.organization_id, batch) == :generating

    assert {:ok, _} = Operations.allocate_identifiers(operation.id)
    assert Manufacturing.batch_lifecycle(operation.organization_id, batch) == :ready_to_pack

    operation
    |> Ecto.Changeset.change(status: "failed", serial_allocation_status: "failed")
    |> Repo.update!()

    assert Manufacturing.batch_needs_attention?(operation.organization_id, batch)

    operation
    |> Ecto.Changeset.change(status: "completed", serial_allocation_status: "completed")
    |> Repo.update!()

    _session = session_fixture(%{ctx | batch: batch})
    assert Manufacturing.batch_lifecycle(operation.organization_id, batch) == :packing

    batch
    |> Ecto.Changeset.change(
      manufacturing_completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
    )
    |> Repo.update!()

    assert Manufacturing.batch_lifecycle(Repo.reload!(batch)) == :completed

    assert %{
             lifecycle: :completed,
             needs_attention?: _attention,
             reconciliation: %{generated: generated}
           } =
             Manufacturing.batch_status(ctx.organization.id, batch.id)

    assert generated == 4
  end

  test "needs attention reflects rejected outbox events and a paused manufacturer tier", ctx do
    operation_fixture(ctx, [], @allocated_at)
    refute Manufacturing.batch_needs_attention?(ctx.batch)

    %OutboxEvent{}
    |> struct(%{
      organization_id: ctx.organization.id,
      manufacturer_batch_id: ctx.batch.id,
      event_id: UUID.generate(),
      event_type: "commissioning",
      participant_tier: "manufacturer",
      payload: %{},
      occurred_at: @allocated_at,
      source_type: "manufacturer_batch",
      source_id: ctx.batch.id,
      status: "rejected"
    })
    |> Repo.insert!()

    assert Manufacturing.batch_needs_attention?(ctx.batch)

    Repo.delete_all(from e in OutboxEvent, where: e.manufacturer_batch_id == ^ctx.batch.id)
    {:ok, _organization} = Organizations.pause_epcis_tier(ctx.organization, "manufacturer", "401")
    assert Manufacturing.batch_needs_attention?(ctx.organization.id, ctx.batch.id)
  end

  test "declarations de-duplicate, write an audit entry and time the damage event", ctx do
    [first, second | _] = serial_fixture(ctx, 4)

    declaration =
      declare!(ctx, "damaged", [first.serial, first.serial, second.serial],
        note: "  print flaw  "
      )

    assert declaration.kind == "damaged"
    assert declaration.note == "print flaw"
    assert Repo.aggregate(Serial, :count, :id) == 4

    assert Repo.aggregate(
             from(s in Serial, where: s.manufacturer_serial_declaration_id == ^declaration.id),
             :count,
             :id
           ) == 2

    assert Repo.exists?(
             from(a in AuditLog,
               where:
                 a.organization_id == ^ctx.organization.id and
                   a.action == "declare_serials" and a.record_id == ^declaration.id
             )
           )

    [damage] =
      Enum.filter(
        Outbox.list_events_for_batch(ctx.organization.id, ctx.batch.id),
        &(&1.event_type == "damaged")
      )

    assert damage.occurred_at == declaration.declared_at
    assert damage.source_type == "manufacturer_serial_declaration"
    assert damage.source_id == declaration.id
  end

  test "declarations accept an omitted note or a note supplied in a map", ctx do
    [first, second] = serial_fixture(ctx, 2)

    assert {:ok, %SerialDeclaration{note: nil}} =
             Manufacturing.declare_serials(
               ctx.organization.id,
               ctx.operator,
               ctx.batch.id,
               "unused",
               [first.serial]
             )

    assert %SerialDeclaration{note: "operator note"} =
             declare!(ctx, "unused", [second.serial], %{note: "  operator note  "})
  end

  test "declarations report a reason for every invalid serial without partial writes", ctx do
    [in_shipper, already_declared, valid | _] = serial_fixture(ctx, 5)
    shipper = shipper_fixture(ctx, "completed")
    pack!(in_shipper, shipper)
    set_status(already_declared, "damaged")
    other = manufacturer_batch_fixture(ctx.organization.id, ctx.product.id)
    other_serial = hd(serial_fixture(%{ctx | batch: other}, 1))

    assert {:error, {:invalid_serials, invalid}} =
             Manufacturing.declare_serials(
               ctx.organization.id,
               ctx.operator,
               ctx.batch.id,
               "unused",
               [
                 in_shipper.serial,
                 already_declared.serial,
                 other_serial.serial,
                 "MISSING",
                 valid.serial
               ]
             )

    assert Enum.map(invalid, & &1.reason) == [
             :in_shipper,
             :already_declared,
             :other_batch,
             :unknown
           ]

    assert Repo.aggregate(SerialDeclaration, :count, :id) == 0
    assert Repo.reload!(valid).status == "available"
  end

  test "declaration parsing checks GS1 fields and mismatches are distinct", ctx do
    gtin = ctx.product.gtin
    batch_no = ctx.batch.batch_no

    assert {:ok, ["SER-1"]} =
             Manufacturing.parse_declaration_scan("(01)#{gtin}(10)#{batch_no}(21)SER-1",
               product: ctx.product,
               batch: ctx.batch
             )

    assert {:error, {:mismatch, :gtin}} =
             Manufacturing.parse_declaration_scan("(01)00000000000000(21)SER-1",
               product: ctx.product,
               batch: ctx.batch
             )

    assert {:error, {:mismatch, :batch}} =
             Manufacturing.parse_declaration_scan("(01)#{gtin}(10)OTHER(21)SER-1",
               product: ctx.product,
               batch: ctx.batch
             )

    assert {:ok, ["SER-2"]} =
             Manufacturing.parse_declaration_scan("(21)SER-2",
               product: ctx.product,
               batch: ctx.batch
             )

    assert {:ok, ["SER-3"]} =
             Manufacturing.parse_declaration_scan("SER-3",
               product: ctx.product,
               batch: ctx.batch
             )

    assert {:error, :unreadable} =
             Manufacturing.parse_declaration_scan(String.duplicate("X", 21),
               product: ctx.product,
               batch: ctx.batch
             )
  end

  test "completion stores its summary and reports damaged but not unused serials", ctx do
    [packed, damaged, unused] = serial_fixture(ctx, 3)
    operation = operation_fixture(ctx, [packed, damaged, unused], @allocated_at)
    shipper = shipper_fixture(ctx, "completed")
    pack!(packed, shipper)
    set_status(damaged, "damaged")
    set_status(unused, "unused")

    packing_event = packing_event_fixture(ctx, shipper)
    original_event_id = packing_event.event_id

    assert {:ok, completed} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    assert %DateTime{} = completed.manufacturing_completed_at
    assert completed.completion_summary.generated == 3
    assert completed.completion_summary.packed == 1
    assert completed.completion_summary.damaged == 1
    assert completed.completion_summary.unused == 1
    assert completed.completion_summary.outstanding == 0

    assert {:error, :already_completed} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    events = Outbox.list_events_for_batch(ctx.organization.id, ctx.batch.id)
    commissioning = Enum.filter(events, &(&1.event_type == "commissioning"))
    assert length(commissioning) == 1
    assert hd(commissioning).occurred_at == @allocated_at

    epcs = hd(commissioning).payload["epcList"]
    assert Enum.any?(epcs, &String.contains?(&1, damaged.serial))
    refute Enum.any?(epcs, &String.contains?(&1, unused.serial))

    assert Repo.get!(OutboxEvent, packing_event.id).event_id == original_event_id
    assert operation.manufacturer_batch_id == ctx.batch.id
  end

  test "an unbuildable commission rolls back completion", ctx do
    [packed] = serial_fixture(ctx, 1)
    _operation = operation_fixture(ctx, [packed], @allocated_at)
    shipper = shipper_fixture(ctx, "completed")
    pack!(packed, shipper)

    ctx.organization.id
    |> Organizations.list_gs1_prefixes()
    |> Enum.each(&Organizations.delete_gs1_prefix/1)

    assert {:error, {:epcis_unbuildable, :missing_gs1_company_prefix}} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    refute Repo.reload!(ctx.batch).manufacturing_completed_at

    refute Repo.exists?(
             from a in AuditLog,
               where: a.organization_id == ^ctx.organization.id and a.action == "complete_batch"
           )
  end

  test "non admins cannot complete a batch", ctx do
    assert {:error, :forbidden} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.operator),
               ctx.organization.id,
               ctx.batch.id
             )
  end

  test "completed batches refuse declarations, sessions, scans and generation retries", ctx do
    serials = serial_fixture(ctx, 2)
    operation = operation_fixture(ctx, serials, @allocated_at)
    session = session_fixture(ctx)
    mark_completed!(ctx)

    assert {:error, :batch_completed} =
             Manufacturing.declare_serials(
               ctx.organization.id,
               ctx.operator,
               ctx.batch.id,
               "damaged",
               [hd(serials).serial]
             )

    assert {:error, :batch_completed} =
             Operations.prepare_shippers(ctx.organization.id, ctx.batch.id, "during_packing")

    assert {:error, :batch_completed} =
             Operations.start_shipper_session(ctx.organization.id, ctx.operator.id, ctx.batch.id)

    assert {:error, :batch_completed} =
             Operations.capture_product_scan(
               ctx.organization.id,
               session.id,
               product_scan(ctx.product, ctx.batch, hd(serials).serial)
             )

    assert {:error, :batch_completed} =
             Operations.remove_product_scan(
               ctx.organization.id,
               session.id,
               hd(serials).serial
             )

    assert {:error, :batch_completed} =
             Operations.allocate_identifiers(operation.id)

    assert {:error, :batch_completed} =
             Manufacturing.pack_serials_into_shipper(
               ctx.organization.id,
               ctx.product,
               ctx.batch,
               [hd(serials).serial],
               packing_attrs(ctx.site.gln)
             )

    assert {:error, :batch_completed} =
             Manufacturing.create_manual_serial(
               ctx.organization.id,
               ctx.batch,
               nil,
               %{serial: "MANUAL-#{System.unique_integer([:positive])}"}
             )

    {packer, _pin} = manufacturer_packer_fixture(ctx.organization.id, site_id: ctx.site.id)

    assert {:error, :batch_completed} =
             Manufacturing.Mobile.open_box(ctx.organization.id, ctx.batch.id, packer)
  end

  test "the mobile app neither lists nor packs a prepacked batch", ctx do
    batch =
      ctx.batch
      |> Ecto.Changeset.change(shipper_labels_requested: true)
      |> Repo.update!()

    {packer, _pin} = manufacturer_packer_fixture(ctx.organization.id, site_id: ctx.site.id)

    refute Enum.any?(
             Manufacturing.Mobile.list_batches(ctx.organization.id, packer),
             &(&1.id == to_string(batch.id))
           )

    assert {:error, :prepacked_batch} =
             Manufacturing.Mobile.open_box(ctx.organization.id, batch.id, packer)
  end

  test "unused serials are refused by the shipper scan path", ctx do
    [serial | _] = serial_fixture(ctx, 2)
    set_status(serial, "unused")
    session = session_fixture(ctx)

    assert {:error, :serial_not_available} =
             Operations.capture_product_scan(
               ctx.organization.id,
               session.id,
               product_scan(ctx.product, ctx.batch, serial.serial)
             )
  end

  test "pallet aggregation still accepts a shipper from a completed batch", ctx do
    shipper = pallet_ready_shipper_fixture(ctx.organization.id)

    batch = Repo.get_by!(Batch, organization_id: ctx.organization.id, batch_no: shipper.batch)

    batch
    |> Ecto.Changeset.change(
      manufacturing_completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
      manufacturing_completed_by_id: ctx.admin.id
    )
    |> Repo.update!()

    assert %{} = pallet_from_shippers_fixture(ctx.organization.id, ctx.admin, [shipper])
  end

  test "completion always records commissioning and enqueues a batch-scoped drain", ctx do
    [packed] = serial_fixture(ctx, 1)
    _operation = operation_fixture(ctx, [packed], @allocated_at)
    shipper = shipper_fixture(ctx, "completed")
    pack!(packed, shipper)

    assert {:ok, _completed} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    events = Outbox.pending_for_batch(ctx.organization.id, ctx.batch.id)
    commissioning = Enum.filter(events, &(&1.event_type == "commissioning"))

    assert length(commissioning) == 1
    assert hd(commissioning).occurred_at == @allocated_at

    jobs =
      Oban.Job
      |> Repo.all()
      |> Enum.filter(&(&1.args["batch_id"] == ctx.batch.id))

    assert [%Oban.Job{args: args}] = jobs
    assert args["organization_id"] == ctx.organization.id
    assert args["batch_id"] == ctx.batch.id
    assert args["forced"] == true
  end

  test "manual mode leaves commissioning for batch completion", ctx do
    serials = serial_fixture(ctx, 2)
    operation = operation_fixture(ctx, serials, @allocated_at)

    assert :ok = Manufacturing.commission_after_generation(operation)

    assert commissioning_events(ctx) == []
    assert Enum.all?(serials, &is_nil(Repo.reload!(&1).commissioned_at))
  end

  test "automatic mode commissions after generation and completion adds nothing", ctx do
    automatic!(ctx)
    [packed, other] = serial_fixture(ctx, 2)
    operation = operation_fixture(ctx, [packed, other], @allocated_at)

    assert :ok = Manufacturing.commission_after_generation(operation)
    assert [_commissioning] = commissioning_events(ctx)
    assert Repo.reload!(packed).commissioned_at

    shipper = shipper_fixture(ctx, "completed")
    pack!(packed, shipper)
    pack!(other, shipper)

    assert {:ok, _completed} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    assert [_commissioning] = commissioning_events(ctx)
  end

  test "serials declared unused after commissioning are decommissioned", ctx do
    automatic!(ctx)
    [commissioned, _other] = serials = serial_fixture(ctx, 2)
    operation = operation_fixture(ctx, serials, @allocated_at)
    :ok = Manufacturing.commission_after_generation(operation)

    declaration = declare!(ctx, "unused", [commissioned.serial], note: "spare label")

    assert [event] = events_of_type(ctx, "decommissioning")
    assert event.source_id == declaration.id
    assert event.payload["action"] == "DELETE"
    assert event.payload["bizStep"] == "decommissioning"
  end

  test "serials declared unused before commissioning send nothing", ctx do
    [unused | _] = serial_fixture(ctx, 2)

    declare!(ctx, "unused", [unused.serial], note: "spare label")

    assert events_of_type(ctx, "decommissioning") == []
  end

  test "switching to manual mid-batch commissions only the remaining serials at completion",
       ctx do
    automatic!(ctx)
    [early] = serial_fixture(ctx, 1)
    first = operation_fixture(ctx, [early], @allocated_at)
    :ok = Manufacturing.commission_after_generation(first)

    {:ok, _organization} =
      Organizations.update_manufacturer_epcis_mode(
        Repo.reload!(ctx.organization),
        "manual"
      )

    late =
      %Serial{
        organization_id: ctx.organization.id,
        manufacturer_product_id: ctx.product.id,
        manufacturer_batch_id: ctx.batch.id
      }
      |> Serial.changeset(%{serial: "LATE#{ctx.batch.id}"})
      |> Repo.insert!()

    _second = operation_fixture(ctx, [late], DateTime.add(@allocated_at, 60))
    shipper = shipper_fixture(ctx, "completed")
    pack!(early, shipper)
    pack!(late, shipper)

    assert {:ok, _completed} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    epcs =
      ctx
      |> commissioning_events()
      |> Enum.map(&length(&1.payload["epcList"]))

    assert Enum.sort(epcs) == [1, 1]
    assert Repo.reload!(late).commissioned_at
  end

  test "commissioning without an allocation time is dated when its serials were created",
       ctx do
    [serial] = serial_fixture(ctx, 1)
    created_at = ~U[2026-01-01 08:00:00Z]
    serial = serial |> Ecto.Changeset.change(inserted_at: created_at) |> Repo.update!()

    ctx
    |> operation_fixture([serial], @allocated_at)
    |> Ecto.Changeset.change(serials_allocated_at: nil)
    |> Repo.update!()

    shipper = shipper_fixture(ctx, "completed")
    pack!(serial, shipper)

    assert {:ok, _completed} =
             Manufacturing.complete_batch(
               Authorization.scope_for_user(ctx.admin),
               ctx.organization.id,
               ctx.batch.id
             )

    assert [commissioning] = commissioning_events(ctx)
    assert commissioning.occurred_at == created_at
  end

  test "switching to automatic commissions open batches and queues their events", ctx do
    serials = serial_fixture(ctx, 2)
    _operation = operation_fixture(ctx, serials, @allocated_at)

    assert commissioning_events(ctx) == []

    automatic!(ctx)

    assert [_commissioning] = commissioning_events(ctx)
    assert Enum.all?(serials, &Repo.reload!(&1).commissioned_at)

    assert Enum.any?(
             Repo.all(Oban.Job),
             &(&1.args["batch_id"] == ctx.batch.id and &1.args["forced"] == true)
           )
  end

  defp automatic!(ctx) do
    {:ok, _organization} =
      Organizations.update_manufacturer_epcis_mode(ctx.organization, "automatic")
  end

  defp commissioning_events(ctx), do: events_of_type(ctx, "commissioning")

  defp events_of_type(ctx, type) do
    ctx.organization.id
    |> Outbox.list_events_for_batch(ctx.batch.id)
    |> Enum.filter(&(&1.event_type == type))
  end

  defp prepare_generation(product, overrides) do
    attrs = %{
      "batch_no" => "B#{System.unique_integer([:positive])}",
      "production_date" => Date.to_iso8601(Date.utc_today()),
      "expiry_date" => Date.to_iso8601(Date.add(Date.utc_today(), 365)),
      "pack_quantity" => "4",
      "packs_per_shipper" => "2",
      "from_gln" => Gln.generate!(),
      "from_company_name" => "Factory",
      "from_address" => "Industrial Road"
    }

    {:ok, result} =
      Operations.prepare_generation(
        product.organization_id,
        product.id,
        Map.merge(attrs, overrides)
      )

    result
  end

  defp serial_fixture(ctx, count) do
    for n <- 1..count do
      %Serial{
        organization_id: ctx.organization.id,
        manufacturer_product_id: ctx.product.id,
        manufacturer_batch_id: ctx.batch.id
      }
      |> Serial.changeset(%{serial: "S#{ctx.batch.id}#{n}"})
      |> Repo.insert!()
    end
  end

  defp operation_fixture(ctx, serials, allocated_at) do
    values = Enum.map(serials, & &1.serial)

    operation =
      %GenerationOperation{
        organization_id: ctx.organization.id,
        manufacturer_product_id: ctx.product.id,
        manufacturer_batch_id: ctx.batch.id
      }
      |> GenerationOperation.changeset(%{
        operation_key: UUID.generate(),
        serial_quantity: max(length(values), 1),
        status: "completed",
        serial_allocation_status: "completed",
        sscc_allocation_status: "not_required",
        serial_response: %{"primary_datamatrices" => Enum.map(values, &%{"serial" => &1})}
      })
      |> Repo.insert!()

    operation
    |> Ecto.Changeset.change(serials_allocated_at: allocated_at)
    |> Repo.update!()
  end

  defp shipper_fixture(ctx, status) do
    body =
      "06160000" <>
        String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 9, "0")

    code = body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))

    {:ok, shipper} =
      %ShipperSscc{organization_id: ctx.organization.id}
      |> ShipperSscc.changeset(%{
        code: code,
        gtin: ctx.product.gtin,
        batch: ctx.batch.batch_no,
        count_of_trade_items: 1,
        status: status,
        from_gln: ctx.site.gln,
        to_gln: @destination_gln
      })
      |> Repo.insert()

    %SsccBatch{}
    |> SsccBatch.changeset(%{
      manufacturer_shipper_sscc_id: shipper.id,
      manufacturer_batch_id: ctx.batch.id
    })
    |> Repo.insert!()

    shipper
  end

  defp session_fixture(ctx) do
    %AggregationSession{
      organization_id: ctx.organization.id,
      manufacturer_batch_id: ctx.batch.id,
      created_by_id: ctx.operator.id
    }
    |> AggregationSession.changeset(%{
      session_type: "shipper",
      status: "scanning",
      preparation_method: "during_packing",
      expected_item_count: 2
    })
    |> Repo.insert!()
  end

  defp packing_event_fixture(ctx, shipper) do
    %OutboxEvent{}
    |> struct(%{
      organization_id: ctx.organization.id,
      manufacturer_batch_id: ctx.batch.id,
      event_id: UUID.generate(),
      event_type: "packing",
      participant_tier: "manufacturer",
      payload: %{},
      occurred_at: @allocated_at,
      source_type: "manufacturer_shipper_sscc",
      source_id: shipper.id,
      status: "pending"
    })
    |> Repo.insert!()
  end

  defp declare!(ctx, kind, serials, opts) do
    assert {:ok, declaration} =
             Manufacturing.declare_serials(
               ctx.organization.id,
               ctx.operator,
               ctx.batch.id,
               kind,
               serials,
               opts
             )

    declaration
  end

  defp pack!(serial, shipper) do
    serial
    |> Ecto.Changeset.change(manufacturer_shipper_sscc_id: shipper.id)
    |> Repo.update!()
  end

  defp set_status(serial, status) do
    serial
    |> Ecto.Changeset.change(status: status)
    |> Repo.update!()
  end

  defp set_status!(serial), do: set_status(serial, "damaged")

  defp mark_completed!(ctx) do
    ctx.batch
    |> Ecto.Changeset.change(
      manufacturing_completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
      manufacturing_completed_by_id: ctx.admin.id
    )
    |> Repo.update!()
  end

  defp product_scan(product, batch, serial) do
    "01" <> product.gtin <> "10" <> batch.batch_no <> @gs <> "21" <> serial
  end

  defp packing_attrs(from_gln) do
    %{
      "from_gln" => from_gln,
      "to_gln" => @destination_gln,
      "order_number" => "PO-LIFECYCLE"
    }
  end
end
