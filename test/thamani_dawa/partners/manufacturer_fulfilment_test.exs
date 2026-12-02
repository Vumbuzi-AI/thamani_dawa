defmodule ThamaniDawa.Partners.ManufacturerFulfilmentTest do
  use ThamaniDawa.DataCase, async: false

  import ThamaniDawa.ManufacturerFixtures
  alias ThamaniDawa.{Gln, Partners, Repo}
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing.{Generation, GenerationRequest, Operations}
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
      "external_batch_id" => "LOT-01",
      "ship_from_gln" => site.gln,
      "lot" => "LOT-01",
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

    assert Repo.aggregate(Shipment, :count) == 0

    assert {:ok, {201, %{"data" => %{"id" => order_id}}, _location}} =
             Order.create(ctx.integration, "order", %{
               "external_order_id" => "PO-01",
               "ship_from_gln" => ctx.site.gln,
               "destination_gln" => dest.gln,
               "lines" => [%{"gtin" => ctx.product.gtin, "quantity" => 2}]
             })

    assert {:ok,
            {201, %{"data" => %{"id" => shipment_id, "physical_state" => "awaiting_dispatch"}},
             _location}} =
             ManufacturerFulfilment.create(ctx.integration, "manifest", order_id, %{
               "external_shipment_id" => "SHIP-1",
               "units" => [%{"kind" => "pallet", "id" => pallet_id}]
             })

    assert Repo.aggregate(from(e in OutboxEvent, where: e.event_type == "shipping"), :count) == 0
    time = DateTime.utc_now(:second)
    dispatch = %{"ssccs" => [pallet_sscc], "event_time" => DateTime.to_iso8601(time)}

    assert {:ok,
            {200, %{"data" => %{"physical_state" => "dispatched", "epcis_state" => "queued"}},
             nil}} =
             ManufacturerFulfilment.dispatch(ctx.integration, "dispatch", shipment_id, dispatch)

    event = Repo.get_by!(OutboxEvent, event_type: "shipping")
    assert event.occurred_at == time
    assert event.participant_tier == "manufacturer"
  end

  test "rejects foreign sites and unowned GTINs", ctx do
    assert {:error, :not_found} =
             ManufacturerFulfilment.create_serial_batch(
               ctx.integration,
               "foreign",
               %{ctx.params | "ship_from_gln" => Gln.generate!()}
             )

    assert {:error, :not_found} =
             ManufacturerFulfilment.create_serial_batch(
               ctx.integration,
               "foreign-gtin",
               %{ctx.params | "gtin" => "00012345600012"}
             )
  end

  defp accept_serials(ctx) do
    assert {:ok, {202, %{"data" => %{"id" => id}}, _location}} =
             ManufacturerFulfilment.create_serial_batch(ctx.integration, "batch", ctx.params)

    Job.fetch(ctx.integration, id)
  end

  defp perform(id), do: JobWorker.perform(%Oban.Job{args: %{"job_id" => id}})
end
