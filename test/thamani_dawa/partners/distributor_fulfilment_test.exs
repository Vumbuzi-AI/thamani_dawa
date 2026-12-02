defmodule ThamaniDawa.Partners.DistributorFulfilmentTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures
  alias ThamaniDawa.{Distributor, Partners, Repo}
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Partners.{DistributorFulfilment, Job, Order, ParcelAllocationWorker, Shipment}

  setup do
    org = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: org.id})
    site = warehouse_fixture(org.id)
    dest = destination_fixture(org.id)
    item = received_unit_fixture(org.id, site.id, user.id)

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        namespace: "td-test",
        role: :distributor,
        site_ids: [site.id],
        grants: ["orders:write"]
      })

    {:ok, {201, %{"data" => %{"id" => id}}, _}} =
      Order.create(integration, "draft", %{
        "external_order_id" => "o1",
        "ship_from_gln" => site.gln,
        "destination_gln" => dest.gln,
        "lines" => [%{"gtin" => item.gtin, "quantity" => 2}]
      })

    params = %{
      "external_shipment_id" => "s1",
      "parcels" => [
        %{
          "external_parcel_id" => "p1",
          "items" => [%{"gtin" => item.gtin, "serial" => item.serial}]
        }
      ]
    }

    %{org: org, integration: integration, order_id: id, item: item, params: params}
  end

  test "reserves, allocates through a persisted job, and only explicit dispatch moves stock",
       ctx do
    original = Repo.get!(Batch, ctx.item.id).remaining_quantity
    assert {:ok, {202, %{"data" => %{"id" => id, "job_id" => job_id}}, location}} = create(ctx)
    assert location == "/partner/v1/jobs/" <> job_id
    assert {:ok, %Job{state: "queued"}} = Job.fetch(ctx.integration, job_id)
    assert Repo.get!(Batch, ctx.item.id).remaining_quantity == original

    duplicate = %{ctx.params | "external_shipment_id" => "s2"}

    assert {:error, {:invalid, _problems}} =
             DistributorFulfilment.create(ctx.integration, "second", ctx.order_id, duplicate)

    assert :ok = run(job_id)
    assert :ok = run(job_id)
    assert Repo.get!(Batch, ctx.item.id).remaining_quantity == original
    assert {:ok, shipment} = Shipment.fetch(ctx.integration, id)

    assert %{
             "allocation_state" => "confirmed",
             "epcis_state" => "not_started",
             "parcels" => [%{"sscc" => sscc}]
           } =
             DistributorFulfilment.public(shipment, ctx.integration)

    event_time = DateTime.utc_now(:second)
    params = %{"event_time" => DateTime.to_iso8601(event_time), "ssccs" => [sscc]}

    assert {:ok, {200, body, nil}} =
             DistributorFulfilment.dispatch(ctx.integration, "dispatch-1", id, params)

    assert %{"data" => %{"physical_state" => "dispatched", "epcis_state" => "queued"}} = body

    assert {:ok, {200, ^body, nil}} =
             DistributorFulfilment.dispatch(ctx.integration, "dispatch-1", id, params)

    assert Repo.get!(Batch, ctx.item.id).remaining_quantity == original - 1

    domain = Repo.get_by!(Distributor.Shipment, partner_shipment_id: id)
    events = Repo.all(from e in OutboxEvent, where: e.organization_id == ^ctx.org.id)
    assert Enum.frequencies_by(events, & &1.event_type) == %{"packing" => 1, "shipping" => 1}

    assert Enum.any?(
             events,
             &(&1.source_type == "shipment" and &1.source_id == domain.id and
                 &1.occurred_at == event_time)
           )
  end

  test "a lost create response needs review and never mints a second time", ctx do
    {:ok, {202, %{"data" => %{"id" => id, "job_id" => job_id}}, _location}} = create(ctx)
    ThamaniDawa.GS1.MemberApiStub.fail_next(:unavailable)
    assert :ok = run(job_id)
    assert :ok = run(job_id)
    assert {:ok, shipment} = Shipment.fetch(ctx.integration, id)
    assert shipment.allocation_state == "needs_review"
    assert Repo.get!(Batch, ctx.item.id).remaining_quantity == ctx.item.remaining_quantity
  end

  defp create(ctx),
    do: DistributorFulfilment.create(ctx.integration, "shipment", ctx.order_id, ctx.params)

  defp run(job_id), do: ParcelAllocationWorker.perform(%Oban.Job{args: %{"job_id" => job_id}})
end
