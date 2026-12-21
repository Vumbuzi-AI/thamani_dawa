defmodule ThamaniDawa.Partners.ManufacturerFulfilmentTest do
  use ThamaniDawa.DataCase, async: false

  import Ecto.Query
  import ThamaniDawa.ManufacturerFixtures
  alias ThamaniDawa.{Gln, Partners, Repo}
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing.{Generation, GenerationRequest, Operations, Serial}
  alias ThamaniDawa.Partners.{Job, JobWorker, ManufacturerFulfilment, Order, Shipment}

  setup do
    MemberApiStub.reset()
    org = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(org.id)
    product = manufacturer_product_fixture(org.id)

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        namespace: "td-erp",
        role: :manufacturer,
        site_ids: [site.id],
        grants: ~w(serial_batches:write serial_batches:read logistic_units:write jobs:read)
      })

    params = %{
      "external_batch_id" => "LOT01",
      "ship_from_gln" => site.gln,
      "lot" => "LOT01",
      "gtin" => product.gtin,
      "quantity" => 4,
      "production_date" => "2026-01-05",
      "expiry_date" => "2027-01-05"
    }

    %{org: org, site: site, product: product, integration: integration, params: params}
  end

  test "issues serials through the existing recoverable generation queue", ctx do
    {:ok, job} = accept_serials(ctx)
    assert ManufacturerFulfilment.job_data(job)["state"] == "queued"
    assert {:ok, %{data: []}} = ManufacturerFulfilment.serial_page(job, nil)

    MemberApiStub.lose_next_response(:unavailable)
    assert {:ok, _operation} = Operations.allocate_identifiers(job.generation_operation_id)

    assert %{status: "unknown"} =
             request =
             Repo.get_by!(GenerationRequest,
               manufacturer_generation_operation_id: job.generation_operation_id
             )

    assert {:ok, _reconciled} = Generation.reconcile_request_by_id(request.id)
    assert ManufacturerFulfilment.job_data(job)["state"] == "confirmed"

    assert {:ok, %{data: serials, next_cursor: nil}} =
             ManufacturerFulfilment.serial_page(job, nil)

    assert length(serials) == 4
    assert Enum.all?(serials, &(&1.state == "issued" and not &1.packed))
    assert length(MemberApiStub.serial_requests()) == 1
    assert {:ok, %{id: id}} = accept_serials(ctx)
    assert job.id == id
  end

  test "a serial batch lists only its own serials after the lot is topped up", ctx do
    {:ok, job} = accept_serials(ctx)
    assert {:ok, first_op} = Operations.allocate_identifiers(job.generation_operation_id)
    {:ok, %{data: before}} = ManufacturerFulfilment.serial_page(job, nil)

    batch = Repo.get!(ThamaniDawa.Manufacturing.Batch, first_op.manufacturer_batch_id)

    {top_up, _request} =
      Generation.prepare_operation(ctx.org.id, ctx.product, batch, %{
        "create_shippers" => false,
        "serial_quantity" => 3
      })

    assert {:ok, _operation} = Operations.allocate_identifiers(top_up.id)
    assert Repo.aggregate(where(Serial, manufacturer_batch_id: ^batch.id), :count) == 7

    {:ok, %{data: after_top_up}} = ManufacturerFulfilment.serial_page(job, nil)
    assert Enum.map(after_top_up, & &1.serial) == Enum.map(before, & &1.serial)
    assert length(after_top_up) == 4
  end

  test "a second lot that gets serials already used by the product needs review with a reason",
       ctx do
    {:ok, first} = accept_serials(ctx)
    assert {:ok, _operation} = Operations.allocate_identifiers(first.generation_operation_id)
    assert ManufacturerFulfilment.job_data(first)["state"] == "confirmed"

    second_params = %{ctx.params | "external_batch_id" => "LOT02", "lot" => "LOT02"}

    {:ok, {202, %{"data" => %{"id" => second_id}}, _location}} =
      ManufacturerFulfilment.create_serial_batch(ctx.integration, "lot-2", second_params)

    {:ok, second} = Job.fetch(ctx.integration, second_id)
    Operations.allocate_identifiers(second.generation_operation_id)

    assert %{"state" => "needs_review", "reason" => reason} =
             ManufacturerFulfilment.job_data(second)

    assert reason =~ "already used by another lot"
    assert reason =~ "0001"
  end

  test "packs serials, builds a pallet, and requires a separate dispatch", ctx do
    {:ok, batch_job} = accept_serials(ctx)
    assert {:ok, _operation} = Operations.allocate_identifiers(batch_job.generation_operation_id)
    {:ok, %{data: issued}} = ManufacturerFulfilment.serial_page(batch_job, nil)
    serials = issued |> Enum.take(2) |> Enum.map(& &1.serial)
    dest = manufacturing_site_fixture(ctx.org.id)

    assert {:ok, {202, %{"data" => %{"id" => shipper_id}}, _location}} =
             ManufacturerFulfilment.create_logistic_unit(ctx.integration, "pack", %{
               "kind" => "shipper",
               "external_unit_id" => "BOX-1",
               "ship_from_gln" => ctx.site.gln,
               "serial_batch_id" => batch_job.id,
               "serials" => serials,
               "destination_gln" => dest.gln
             })

    assert {:snooze, 5} = perform(shipper_id)
    assert {:ok, _operation} = Operations.allocate_identifiers(batch_job.generation_operation_id)
    assert :ok = perform(shipper_id)

    assert {:ok, %Job{state: "confirmed", result: %{"sscc" => shipper_sscc}}} =
             Job.fetch(ctx.integration, shipper_id)

    floor_user = ThamaniDawa.AccountsFixtures.user_fixture()
    assert {:ok, _floor_session} = Operations.start_pallet_session(ctx.org.id, floor_user.id)

    assert {:ok, {202, %{"data" => %{"id" => pallet_id}}, _location}} =
             ManufacturerFulfilment.create_logistic_unit(ctx.integration, "pallet", %{
               "kind" => "pallet",
               "external_unit_id" => "PALLET-1",
               "ship_from_gln" => ctx.site.gln,
               "ssccs" => [shipper_sscc],
               "order_number" => "PACKING-REF"
             })

    assert :ok = perform(pallet_id)

    assert {:ok, %Job{state: "confirmed", result: %{"sscc" => pallet_sscc}}} =
             Job.fetch(ctx.integration, pallet_id)

    assert {:error, :active_session_exists} =
             Operations.start_pallet_session(ctx.org.id, floor_user.id)

    assert Repo.aggregate(Shipment, :count) == 0

    assert {:ok, {201, %{"data" => %{"id" => order_id}}, _location}} =
             Order.create(ctx.integration, "order", %{
               "external_order_id" => "PO-01",
               "ship_from_gln" => ctx.site.gln,
               "destination_gln" => dest.gln,
               "lines" => [%{"gtin" => ctx.product.gtin, "quantity" => 2}]
             })

    order = Repo.get!(Order, order_id)
    assert Order.state(order) == "open"

    assert {:ok,
            {201, %{"data" => %{"id" => shipment_id, "physical_state" => "awaiting_dispatch"}},
             _location}} =
             ManufacturerFulfilment.create(ctx.integration, "manifest", order_id, %{
               "external_shipment_id" => "SHIP-1",
               "units" => [%{"kind" => "pallet", "id" => pallet_id}]
             })

    assert {:error, {:state_conflict, :unit_allocated, %{sscc: ^pallet_sscc}}} =
             ManufacturerFulfilment.create(ctx.integration, "manifest-2", order_id, %{
               "external_shipment_id" => "SHIP-2",
               "units" => [%{"kind" => "pallet", "id" => pallet_id}]
             })

    assert {:error, {:state_conflict, :unit_allocated, %{sscc: ^shipper_sscc}}} =
             ManufacturerFulfilment.create(ctx.integration, "manifest-3", order_id, %{
               "external_shipment_id" => "SHIP-3",
               "units" => [%{"kind" => "shipper", "id" => shipper_id}]
             })

    assert Order.state(order) == "in_progress"
    assert Repo.aggregate(from(e in OutboxEvent, where: e.event_type == "shipping"), :count) == 0

    for backdated <- [~U[2000-01-01 00:00:00Z], DateTime.add(DateTime.utc_now(:second), -3600)] do
      params = %{"ssccs" => [pallet_sscc], "event_time" => DateTime.to_iso8601(backdated)}

      assert {:error, {:validation, "event_time", _message}} =
               ManufacturerFulfilment.dispatch(ctx.integration, "early", shipment_id, params)
    end

    assert Repo.aggregate(from(e in OutboxEvent, where: e.event_type == "shipping"), :count) == 0
    time = DateTime.utc_now(:second)
    dispatch = %{"ssccs" => [pallet_sscc], "event_time" => DateTime.to_iso8601(time)}

    assert {:ok,
            {200, %{"data" => %{"physical_state" => "dispatched", "epcis_state" => "queued"}},
             nil}} =
             ManufacturerFulfilment.dispatch(ctx.integration, "dispatch", shipment_id, dispatch)

    assert Order.state(order) == "dispatched"
    assert %{"state" => "dispatched", "created_at" => created_at} = Order.public(order)
    assert {:ok, _time, 0} = DateTime.from_iso8601(created_at)

    event = Repo.get_by!(OutboxEvent, event_type: "shipping")
    assert event.occurred_at == time
    assert event.participant_tier == "manufacturer"

    {:ok, %{data: after_dispatch}} = ManufacturerFulfilment.serial_page(batch_job, nil)
    states = Map.new(after_dispatch, &{&1.serial, &1.state})
    assert Enum.all?(serials, &(states[&1] == "shipped"))
    assert Enum.all?(Map.drop(states, serials), fn {_serial, state} -> state != "shipped" end)
  end

  test "names each bad serial batch field, foreign site and unowned GTIN", ctx do
    assert {:error, {:validation, "ship_from_gln", _}} =
             ManufacturerFulfilment.create_serial_batch(
               ctx.integration,
               "foreign",
               %{ctx.params | "ship_from_gln" => Gln.generate!()}
             )

    assert {:error, {:validation, "gtin", _}} =
             ManufacturerFulfilment.create_serial_batch(
               ctx.integration,
               "foreign-gtin",
               %{ctx.params | "gtin" => "00012345600012"}
             )

    tomorrow = Date.utc_today() |> Date.add(1) |> Date.to_iso8601()

    assert {:error, {:validation, fields}} =
             ManufacturerFulfilment.create_serial_batch(ctx.integration, "bad", %{
               ctx.params
               | "lot" => "LOT-1",
                 "gtin" => "6164005056648",
                 "quantity" => 0,
                 "production_date" => tomorrow
             })

    assert fields |> Map.keys() |> Enum.sort() == ~w(gtin lot production_date quantity)

    assert {:error, {:validation, %{"expiry_date" => _}}} =
             ManufacturerFulfilment.create_serial_batch(ctx.integration, "order", %{
               ctx.params
               | "expiry_date" => ctx.params["production_date"]
             })
  end

  test "a new request for an existing lot is a named conflict", ctx do
    {:ok, _job} = accept_serials(ctx)

    assert {:error, {:state_conflict, :lot_exists}} =
             ManufacturerFulfilment.create_serial_batch(ctx.integration, "again", %{
               ctx.params
               | "external_batch_id" => "LOT01-B"
             })
  end

  test "the same serial text under two products does not block packing", ctx do
    other = manufacturer_product_fixture(ctx.org.id)
    dest = manufacturing_site_fixture(ctx.org.id)

    shipper = fn key, params ->
      {:ok, batch_job} =
        case ManufacturerFulfilment.create_serial_batch(ctx.integration, key, params) do
          {:ok, {202, %{"data" => %{"id" => id}}, _location}} -> Job.fetch(ctx.integration, id)
        end

      {:ok, _operation} = Operations.allocate_identifiers(batch_job.generation_operation_id)
      {:ok, %{data: [%{serial: serial} | _]}} = ManufacturerFulfilment.serial_page(batch_job, nil)

      {serial,
       ManufacturerFulfilment.create_logistic_unit(ctx.integration, key <> "-box", %{
         "kind" => "shipper",
         "external_unit_id" => key <> "-box",
         "ship_from_gln" => ctx.site.gln,
         "serial_batch_id" => batch_job.id,
         "serials" => [serial],
         "destination_gln" => dest.gln
       })}
    end

    {first, result} = shipper.("first", ctx.params)
    assert {:ok, {202, _body, _location}} = result

    {second, result} =
      shipper.("second", %{
        ctx.params
        | "gtin" => other.gtin,
          "external_batch_id" => "LOT02",
          "lot" => "LOT02"
      })

    assert first == second
    assert {:ok, {202, _body, _location}} = result
  end

  test "reports pallet input errors as validation and conflicts with their reason", ctx do
    pallet = fn key, ssccs ->
      ManufacturerFulfilment.create_logistic_unit(ctx.integration, key, %{
        "kind" => "pallet",
        "external_unit_id" => key,
        "ship_from_gln" => ctx.site.gln,
        "ssccs" => ssccs,
        "order_number" => "PACKING-REF"
      })
    end

    assert {:error, {:validation, "ssccs", _message}} =
             pallet.("bad-check", ["106141410000000018"])

    valid = "106141410000000019"

    assert {:error, {:validation, "ssccs", _message}} =
             pallet.("duplicate", [valid, valid])

    %ThamaniDawa.Manufacturing.AggregationSession{
      organization_id: ctx.org.id,
      partner_integration_id: ctx.integration.id
    }
    |> ThamaniDawa.Manufacturing.AggregationSession.changeset(%{
      session_type: "pallet",
      status: "awaiting_sscc"
    })
    |> Repo.insert!()

    assert {:error, {:state_conflict, :active_session_exists}} =
             pallet.("blocked", [valid])
  end

  test "accepts products stored as GTIN-13 or GTIN-8 in any GTIN form", ctx do
    for {stored, sent, key} <- [
          {"6164005056241", "6164005056241", "GTIN13"},
          {"6164005056258", "06164005056258", "GTIN13AS14"},
          {"96385074", "96385074", "GTIN8"}
        ] do
      manufacturer_product_fixture(ctx.org.id, %{gtin: stored})

      params = %{ctx.params | "gtin" => sent, "external_batch_id" => key, "lot" => key}

      assert {:ok, {202, %{"data" => %{"gtin" => ^sent}}, _location}} =
               ManufacturerFulfilment.create_serial_batch(ctx.integration, key, params)
    end
  end

  defp accept_serials(ctx) do
    assert {:ok, {202, %{"data" => %{"id" => id}}, _location}} =
             ManufacturerFulfilment.create_serial_batch(ctx.integration, "batch", ctx.params)

    Job.fetch(ctx.integration, id)
  end

  defp perform(id), do: JobWorker.perform(%Oban.Job{args: %{"job_id" => id}})
end
