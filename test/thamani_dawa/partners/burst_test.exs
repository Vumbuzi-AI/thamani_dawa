defmodule ThamaniDawa.Partners.BurstTest do
  use ExUnit.Case, async: false

  import Ecto.Query
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.{Distributor, Partners, Repo}
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Distributor.{SerialReservation, Shipper}
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Partners.{DistributorFulfilment, Job, Order, ParcelAllocationWorker, Shipment}

  @moduletag :partner_burst
  @moduletag timeout: :infinity
  @order_count 5_000
  @items_per_order 10
  @orders_per_batch 10

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, ownership_timeout: :timer.minutes(15))
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "accepts 5,000 orders and 50,000 serialized items with traceable and unique effects" do
    org = distributor_organization_fixture()
    site = warehouse_fixture(org.id)
    destination = destination_fixture(org.id)
    user = distributor_user_fixture(%{organization_id: org.id, site_id: site.id})
    product = ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: org.id})

    original_limit = Application.fetch_env!(:thamani_dawa, :partner_write_limit)
    Application.put_env(:thamani_dawa, :partner_write_limit, 60_000)
    on_exit(fn -> Application.put_env(:thamani_dawa, :partner_write_limit, original_limit) end)

    {:ok, owner} =
      Partners.create_integration(org.id, %{
        namespace: "burst",
        role: :distributor,
        site_ids: [site.id],
        grants: ~w(orders:write shipments:write shipments:dispatch)
      })

    batch_ids = prepare_stock(org, site, user, product)
    started = System.monotonic_time(:millisecond)

    queued =
      for grouping <- 1..@order_count do
        reference = Integer.to_string(grouping)

        order_params = %{
          "external_order_id" => "order-" <> reference,
          "ship_from_gln" => site.gln,
          "destination_gln" => destination.gln,
          "lines" => [%{"gtin" => product.gtin, "quantity" => @items_per_order}]
        }

        {:ok, {201, %{"data" => %{"id" => order_id}}, _}} =
          Order.create(owner, "order-" <> reference, order_params)

        items = Enum.map(serials(grouping), &%{"gtin" => product.gtin, "serial" => &1})

        params = %{
          "external_shipment_id" => "shipment-" <> reference,
          "parcels" => [%{"external_parcel_id" => "case-" <> reference, "items" => items}]
        }

        {:ok, {202, %{"data" => %{"id" => id, "job_id" => job_id}}, _}} =
          DistributorFulfilment.create(owner, "manifest-" <> reference, order_id, params)

        {reference, id, job_id, System.monotonic_time(:millisecond)}
      end

    accepted = System.monotonic_time(:millisecond)

    assert Repo.aggregate(
             from(j in Job, where: j.integration_id == ^owner.id and j.state == "queued"),
             :count
           ) == @order_count

    oldest_age = accepted - elem(hd(queued), 3)

    labels =
      for {reference, id, job_id, intake_time} <- queued do
        assert :ok = ParcelAllocationWorker.perform(%Oban.Job{args: %{"job_id" => job_id}})
        {:ok, shipment} = Shipment.fetch(owner, id)

        assert %{"allocation_state" => "confirmed", "parcels" => [%{"sscc" => sscc}]} =
                 DistributorFulfilment.public(shipment, owner)

        {reference, id, sscc, System.monotonic_time(:millisecond) - intake_time}
      end

    allocated = System.monotonic_time(:millisecond)

    for {reference, id, sscc, _latency} <- labels do
      body = %{
        "event_time" => :second |> DateTime.utc_now() |> DateTime.to_iso8601(),
        "ssccs" => [sscc]
      }

      assert {:ok, {200, %{"data" => %{"physical_state" => "dispatched"}}, nil}} =
               DistributorFulfilment.dispatch(owner, "dispatch-" <> reference, id, body)

      assert {:ok, {200, _body, nil}} =
               DistributorFulfilment.dispatch(owner, "dispatch-" <> reference, id, body)
    end

    drained = System.monotonic_time(:millisecond)

    assert Repo.aggregate(from(o in Order, where: o.integration_id == ^owner.id), :count) ==
             @order_count

    assert Repo.aggregate(
             from(s in Shipment,
               where: s.integration_id == ^owner.id and s.physical_state == "dispatched"
             ),
             :count
           ) == @order_count

    assert Repo.aggregate(
             from(s in Shipper,
               where: s.organization_id == ^org.id and not is_nil(s.sscc),
               distinct: s.sscc
             ),
             :count
           ) == @order_count

    assert Repo.aggregate(
             from(r in SerialReservation,
               where: r.organization_id == ^org.id and not is_nil(r.committed_at)
             ),
             :count
           ) == @order_count * @items_per_order

    assert Repo.aggregate(from(b in Batch, where: b.id in ^batch_ids), :sum, :remaining_quantity) ==
             0

    assert Repo.aggregate(
             from(e in OutboxEvent,
               where: e.organization_id == ^org.id and e.event_type == "shipping"
             ),
             :count
           ) == @order_count

    assert Repo.aggregate(
             from(e in OutboxEvent,
               where: e.organization_id == ^org.id and e.event_type == "packing"
             ),
             :count
           ) == @order_count

    assert Repo.aggregate(
             from(s in Distributor.Shipment,
               where: s.organization_id == ^org.id and s.status == "approved"
             ),
             :count
           ) == @order_count

    latencies = labels |> Enum.map(&elem(&1, 3)) |> Enum.sort()
    p95 = Enum.at(latencies, div(@order_count * 95, 100) - 1)
    throughput = Float.round(@order_count * 1000 / max(drained - started, 1), 2)

    IO.puts(
      "Partner burst staging: orders=#{@order_count}, serialized_items=#{@order_count * @items_per_order}, acceptance_ms=#{accepted - started}, peak_queue=#{@order_count}, oldest_at_drain_start_ms=#{oldest_age}, time_to_label_p95_ms=#{p95}, allocation_drain_ms=#{allocated - accepted}, total_drain_ms=#{drained - accepted}, throughput_shipments_per_s=#{throughput}, unfinished=0"
    )
  end

  defp prepare_stock(org, site, user, product) do
    for orders <- Enum.chunk_every(1..@order_count, @orders_per_batch) do
      batch = received_unit_fixture(org.id, site.id, user.id, %{product: product})
      serials = Enum.flat_map(orders, &serials/1)

      change =
        Ecto.Changeset.change(batch,
          serial: nil,
          serials: serials,
          quantity: length(serials),
          remaining_quantity: length(serials)
        )

      Repo.update!(change).id
    end
  end

  defp serials(order), do: Enum.map(1..@items_per_order, &"TD#{order}-#{&1}")
end
