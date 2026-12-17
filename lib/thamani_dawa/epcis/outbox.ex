defmodule ThamaniDawa.Epcis.Outbox do
  @moduledoc """
  Transactional outbox for EPCIS events (docs/PPB_TNT_INTEGRATION.md §4.2).

  `enqueue/1` must be called inside the caller's `Repo.transaction` so an
  event exists if and only if the business action committed. Enqueueing also
  inserts (or refreshes) the per-organization Oban submission job. The worker
  walks pending events oldest-first, but skips events whose prerequisite
  events are not accepted yet; one rejected event does not stop unrelated
  manufacturer-tier events. A batch-scoped drain uses the same dependency
  checks, so it still waits on prerequisites recorded for other batches.
  Manufacturer events always enqueue an automatic job; the Manual/Automatic
  mode applies only to distributor and facility events.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Epcis.SubmissionWorker
  alias ThamaniDawa.Repo

  @max_attempts 50

  def batch_topic(batch_id), do: "epcis:manufacturer_batch:#{batch_id}"

  @doc "Subscribes the caller to status changes of one manufacturer batch's outbox events."
  def subscribe_batch(batch_id) when is_integer(batch_id) do
    Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, batch_topic(batch_id))
  end

  defp broadcast_batch(%OutboxEvent{} = event) do
    event
    |> linked_batch_ids()
    |> Enum.each(fn batch_id ->
      Phoenix.PubSub.broadcast(
        ThamaniDawa.PubSub,
        batch_topic(batch_id),
        {:epcis_batch_updated, batch_id}
      )
    end)

    event
  end

  defp linked_batch_ids(%OutboxEvent{id: id, manufacturer_batch_id: primary}) do
    linked =
      Repo.all(
        from l in "epcis_outbox_event_batches",
          where: l.outbox_event_id == ^id,
          select: l.manufacturer_batch_id
      )

    Enum.uniq(Enum.reject([primary | linked], &is_nil/1))
  end

  @doc "Manufacturer batch ids of every unit in these shipper SSCCs."
  def batch_ids_for_shippers([]), do: []

  def batch_ids_for_shippers(shipper_ids) when is_list(shipper_ids) do
    direct =
      Repo.all(
        from s in ThamaniDawa.Manufacturing.ShipperSscc,
          where: s.id in ^shipper_ids and not is_nil(s.manufacturer_batch_id),
          select: s.manufacturer_batch_id
      )

    serials =
      Repo.all(
        from s in ThamaniDawa.Manufacturing.Serial,
          where: s.manufacturer_shipper_sscc_id in ^shipper_ids,
          where: not is_nil(s.manufacturer_batch_id),
          distinct: true,
          select: s.manufacturer_batch_id
      )

    lots =
      Repo.all(
        from sb in ThamaniDawa.Manufacturing.SsccBatch,
          where: sb.manufacturer_shipper_sscc_id in ^shipper_ids,
          where: not is_nil(sb.manufacturer_batch_id),
          select: sb.manufacturer_batch_id
      )

    (direct ++ serials ++ lots) |> Enum.uniq() |> Enum.sort()
  end

  defp event_batch_ids(attrs) do
    explicit = Map.get(attrs, :manufacturer_batch_ids, [])

    resolved =
      case {Map.get(attrs, :source_type), Map.get(attrs, :source_id)} do
        {"manufacturer_shipper_sscc", id} when is_integer(id) -> batch_ids_for_shippers([id])
        _other -> []
      end

    [Map.get(attrs, :manufacturer_batch_id) | explicit ++ resolved]
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp link_batches(_event, []), do: :ok

  defp link_batches(event, batch_ids) do
    rows = Enum.map(batch_ids, &%{outbox_event_id: event.id, manufacturer_batch_id: &1})
    Repo.insert_all("epcis_outbox_event_batches", rows, on_conflict: :nothing)
    :ok
  end

  def enqueue(attrs) when is_map(attrs) do
    batch_ids = event_batch_ids(attrs)

    event =
      Repo.insert!(%OutboxEvent{
        organization_id: Map.fetch!(attrs, :organization_id),
        event_id: Map.get_lazy(attrs, :event_id, &Ecto.UUID.generate/0),
        event_type: Map.fetch!(attrs, :event_type),
        participant_tier: Map.fetch!(attrs, :participant_tier),
        payload: Map.fetch!(attrs, :payload),
        occurred_at: Map.fetch!(attrs, :occurred_at),
        status: Map.get(attrs, :status, "pending"),
        blocked_reason: Map.get(attrs, :blocked_reason),
        source_type: Map.get(attrs, :source_type),
        source_id: Map.get(attrs, :source_id),
        manufacturer_batch_id:
          Map.get(attrs, :manufacturer_batch_id) || Enum.min(batch_ids, fn -> nil end)
      })

    link_batches(event, batch_ids)

    if event.status == "pending" do
      job_attrs = %{
        organization_id: event.organization_id,
        forced: event.participant_tier == "manufacturer"
      }

      job_attrs =
        if event.manufacturer_batch_id,
          do: Map.put(job_attrs, :batch_id, event.manufacturer_batch_id),
          else: job_attrs

      job_attrs
      |> SubmissionWorker.new()
      |> Oban.insert!()
    end

    broadcast_batch(event)
  end

  @doc "Records an unbuildable facility-tier event; manufacturer and distributor failures roll back instead."
  def block(attrs, reason) when is_map(attrs) and is_binary(reason) do
    attrs
    |> Map.merge(%{status: "blocked", blocked_reason: reason})
    |> enqueue()
  end

  @doc "Pending events for one organization, oldest first — the worker's base submission order."
  def pending_for_organization(organization_id, opts \\ []) do
    Repo.all(
      from e in OutboxEvent,
        where: e.organization_id == ^organization_id and e.status == "pending",
        where: ^tier_filter(opts),
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end

  @doc "Pending manufacturer events linked to no batch, oldest first."
  def pending_unbatched(organization_id) when is_integer(organization_id) do
    Repo.all(
      from e in OutboxEvent,
        as: :event,
        where: e.organization_id == ^organization_id and is_nil(e.manufacturer_batch_id),
        where:
          not exists(
            from l in "epcis_outbox_event_batches",
              where: l.outbox_event_id == parent_as(:event).id,
              select: 1
          ),
        where: e.participant_tier == "manufacturer" and e.status == "pending",
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end

  @doc "Pending events on one manufacturer batch's timeline, oldest first."
  def pending_for_batch(organization_id, batch_id)
      when is_integer(organization_id) and is_integer(batch_id) do
    Repo.all(
      from e in OutboxEvent,
        where: e.organization_id == ^organization_id,
        where: e.id in subquery(batch_event_ids(batch_id)),
        where: e.status == "pending",
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end

  @doc """
  Whether one participant tier has a hard-rejected or dead event waiting for
  a human to resubmit or discard it. Only the events that share goods with
  it are held (`holding_failures/1`). The manufacturer tier has explicit
  dependencies and never reports one here.
  """
  def halted?(_organization_id, "manufacturer"), do: false

  def halted?(organization_id, tier)
      when tier in ["distributor", "facility"] do
    Repo.exists?(
      from e in OutboxEvent,
        where: e.organization_id == ^organization_id,
        where: e.participant_tier == ^tier,
        where: e.status in ["rejected", "dead"]
    )
  end

  @doc """
  The earlier rejected or dead events of the same distributor or facility
  tier that hold this event back. Only failures that share an EPC with this
  event hold it, so one bad event stops the goods it is about and nothing
  else. An event, or a failure, that names no EPC is held conservatively
  behind every earlier failure of its tier. Manufacturer events are ordered
  by their explicit dependencies instead and are never held here.
  """
  def holding_failures(%OutboxEvent{participant_tier: "manufacturer"}), do: []

  def holding_failures(%OutboxEvent{} = event) do
    failures =
      Repo.all(
        from e in OutboxEvent,
          where: e.organization_id == ^event.organization_id,
          where: e.participant_tier == ^event.participant_tier,
          where: e.status in ["rejected", "dead"],
          where: e.id != ^event.id,
          where: e.occurred_at <= ^event.occurred_at
      )

    own = epcs(event.payload)
    Enum.filter(failures, &shares_goods?(own, epcs(&1.payload)))
  end

  defp shares_goods?(own, other) do
    MapSet.size(own) == 0 or MapSet.size(other) == 0 or not MapSet.disjoint?(own, other)
  end

  @epc_list_keys ~w(epcList childEPCs inputEPCList outputEPCList)
  @quantity_list_keys ~w(quantityList childQuantityList inputQuantityList outputQuantityList)

  @doc "Every EPC and EPC class an EPCIS event payload names."
  def epcs(payload), do: payload |> collect_epcs([]) |> MapSet.new()

  defp collect_epcs(%{} = map, acc) do
    Enum.reduce(map, acc, fn
      {key, list}, acc when key in @epc_list_keys and is_list(list) ->
        Enum.filter(list, &is_binary/1) ++ acc

      {key, list}, acc when key in @quantity_list_keys and is_list(list) ->
        for(%{"epcClass" => class} when is_binary(class) <- list, do: class) ++ acc

      {"parentID", parent}, acc when is_binary(parent) ->
        [parent | acc]

      {_key, value}, acc ->
        collect_epcs(value, acc)
    end)
  end

  defp collect_epcs(list, acc) when is_list(list), do: Enum.reduce(list, acc, &collect_epcs/2)
  defp collect_epcs(_value, acc), do: acc

  @doc "The prerequisite EPCIS events that must be accepted before this event can be submitted."
  def unsatisfied_dependencies(
        %OutboxEvent{event_type: "packing", source_type: "manufacturer_shipper_sscc"} = event
      ) do
    batch_ids = manufacturer_batch_ids_for_shipper(event.source_id)

    batches =
      Repo.all(
        from b in ThamaniDawa.Manufacturing.Batch,
          where: b.id in ^batch_ids,
          select: %{id: b.id, identifier: b.batch_no}
      )

    dependencies_for_sources(event, "commissioning", "manufacturer_batch", batches, "batch") ++
      uncommissioned_serials(
        event,
        from(s in ThamaniDawa.Manufacturing.Serial,
          where: s.manufacturer_shipper_sscc_id == ^event.source_id
        )
      )
  end

  def unsatisfied_dependencies(
        %OutboxEvent{event_type: "pallet_packing", source_type: "manufacturer_pallet"} = event
      ) do
    shippers =
      Repo.all(
        from s in ThamaniDawa.Manufacturing.ShipperSscc,
          where: s.manufacturer_pallet_id == ^event.source_id,
          select: %{id: s.id, identifier: s.code}
      )

    event
    |> dependencies_for_sources(
      "packing",
      "manufacturer_shipper_sscc",
      shippers,
      "shipper SSCC"
    )
    |> Enum.reject(&(&1.status == "missing"))
  end

  def unsatisfied_dependencies(
        %OutboxEvent{event_type: type, source_type: "manufacturer_serial_declaration"} = event
      )
      when type in ["damaged", "decommissioning"] do
    case Repo.get_by(ThamaniDawa.Manufacturing.SerialDeclaration,
           id: event.source_id,
           organization_id: event.organization_id
         ) do
      nil ->
        []

      declaration ->
        batch =
          Repo.get_by(ThamaniDawa.Manufacturing.Batch,
            id: declaration.manufacturer_batch_id,
            organization_id: event.organization_id
          )

        sources =
          case batch do
            nil -> []
            batch -> [%{id: batch.id, identifier: batch.batch_no}]
          end

        dependencies_for_sources(event, "commissioning", "manufacturer_batch", sources, "batch") ++
          declaration_uncommissioned(event, declaration)
    end
  end

  def unsatisfied_dependencies(
        %OutboxEvent{event_type: "shipping", source_type: "manufacturer_shipment"} = event
      ) do
    shippers =
      Repo.all(
        from s in ThamaniDawa.Manufacturing.ShipperSscc,
          join: i in ThamaniDawa.Manufacturing.ShipmentItem,
          on: i.manufacturer_shipper_sscc_id == s.id,
          where: i.manufacturer_shipment_id == ^event.source_id,
          where: s.organization_id == ^event.organization_id,
          select: %{id: s.id, code: s.code, pallet_id: s.manufacturer_pallet_id}
      )

    pallet_ids = shippers |> Enum.map(& &1.pallet_id) |> Enum.reject(&is_nil/1)

    pallets =
      if pallet_ids == [] do
        []
      else
        Repo.all(
          from p in ThamaniDawa.Manufacturing.Pallet,
            where: p.organization_id == ^event.organization_id,
            where: p.id in ^pallet_ids,
            select: %{id: p.id, identifier: p.code}
        )
      end

    loose_shippers =
      shippers
      |> Enum.reject(& &1.pallet_id)
      |> Enum.map(&%{id: &1.id, identifier: &1.code})

    packing_dependencies =
      if loose_shippers == [] do
        []
      else
        event
        |> dependencies_for_sources(
          "packing",
          "manufacturer_shipper_sscc",
          loose_shippers,
          "shipper SSCC"
        )
        |> Enum.reject(&(&1.status == "missing"))
      end

    pallet_dependencies =
      if pallets == [] do
        []
      else
        event
        |> dependencies_for_sources(
          "pallet_packing",
          "manufacturer_pallet",
          pallets,
          "pallet SSCC"
        )
        |> Enum.reject(&(&1.status == "missing"))
      end

    packing_dependencies ++ pallet_dependencies
  end

  def unsatisfied_dependencies(
        %OutboxEvent{
          event_type: "shipping",
          source_type: "shipment",
          participant_tier: "distributor"
        } = event
      ) do
    partner_shippers =
      Repo.all(
        from shipment in ThamaniDawa.Distributor.Shipment,
          join: shipper in assoc(shipment, :shippers),
          where:
            shipment.id == ^event.source_id and shipment.organization_id == ^event.organization_id,
          where: not is_nil(shipment.partner_shipment_id),
          select: %{id: shipper.id, identifier: shipper.sscc}
      )

    # A shipment packed here has no partner parcels. An empty source list must
    # not become a missing dependency, or automatic mode never sends shipping.
    if partner_shippers == [] do
      []
    else
      dependencies_for_sources(event, "packing", "shipper", partner_shippers, "parcel SSCC")
    end
  end

  def unsatisfied_dependencies(_event), do: []

  @doc "Whether a manufacturer aggregation event may be submitted to TrackIQ."
  def dependencies_satisfied?(event), do: unsatisfied_dependencies(event) == []

  defp declaration_uncommissioned(%OutboxEvent{event_type: "damaged"} = event, declaration) do
    uncommissioned_serials(
      event,
      from(s in ThamaniDawa.Manufacturing.Serial,
        where: s.manufacturer_serial_declaration_id == ^declaration.id
      )
    )
  end

  defp declaration_uncommissioned(_event, _declaration), do: []

  defp uncommissioned_serials(event, query) do
    pending =
      Repo.aggregate(
        from(s in query,
          where: s.organization_id == ^event.organization_id and is_nil(s.commissioned_at)
        ),
        :count
      )

    if pending == 0 do
      []
    else
      [
        %{
          event_type: "commissioning",
          event_id: nil,
          source_label: "serials",
          source_identifier: "#{pending} not yet commissioned",
          status: "missing"
        }
      ]
    end
  end

  defp manufacturer_batch_ids_for_shipper(shipper_id) do
    serial_ids =
      Repo.all(
        from s in ThamaniDawa.Manufacturing.Serial,
          where: s.manufacturer_shipper_sscc_id == ^shipper_id,
          where: not is_nil(s.manufacturer_batch_id),
          select: s.manufacturer_batch_id,
          distinct: true
      )

    if serial_ids == [] do
      Repo.all(
        from sb in ThamaniDawa.Manufacturing.SsccBatch,
          where: sb.manufacturer_shipper_sscc_id == ^shipper_id,
          where: not is_nil(sb.manufacturer_batch_id),
          select: sb.manufacturer_batch_id,
          distinct: true
      )
    else
      serial_ids
    end
  end

  defp dependencies_for_sources(event, event_type, source_type, sources, source_label) do
    source_ids = Enum.map(sources, & &1.id)

    event_rows =
      Repo.all(
        from e in OutboxEvent,
          where:
            e.organization_id == ^event.organization_id and
              e.participant_tier == ^event.participant_tier,
          where: e.event_type == ^event_type and e.source_type == ^source_type,
          where: e.source_id in ^source_ids,
          order_by: [desc: e.occurred_at, desc: e.id]
      )

    events = Enum.group_by(event_rows, & &1.source_id)

    sources
    |> Enum.flat_map(fn source ->
      source_events = Map.get(events, source.id, [])

      if Enum.any?(source_events, &(&1.status in ["accepted", "warning"])) do
        []
      else
        latest = List.first(source_events)

        [
          %{
            event_type: event_type,
            event_id: latest && latest.event_id,
            source_label: source_label,
            source_identifier: source.identifier,
            status: if(latest, do: latest.status, else: "missing")
          }
        ]
      end
    end)
    |> then(fn
      [] when sources == [] ->
        [
          %{
            event_type: event_type,
            event_id: nil,
            source_label: source_label,
            source_identifier: "unknown",
            status: "missing"
          }
        ]

      dependencies ->
        dependencies
    end)
  end

  def mark_accepted(%OutboxEvent{} = event, http_status, response) do
    status = if warnings?(response), do: "warning", else: "accepted"
    updated = update!(event, status: status, http_status: http_status, response: response)
    # Track & Trace is charged to the GS1 tokens once PPB has the event.
    ThamaniDawa.Epcis.TokenChargeWorker.enqueue(updated)
    updated
  end

  def mark_rejected(%OutboxEvent{} = event, http_status, response) do
    update!(event, status: "rejected", http_status: http_status, response: response)
  end

  def mark_retry(%OutboxEvent{} = event, reason) do
    attempts = event.attempts + 1

    if attempts >= @max_attempts do
      update!(event,
        status: "dead",
        attempts: attempts,
        response: %{"error" => inspect(reason)}
      )
    else
      update!(event,
        attempts: attempts,
        next_attempt_at:
          DateTime.utc_now()
          |> DateTime.add(backoff_seconds(attempts))
          |> DateTime.truncate(:second),
        response: %{"error" => inspect(reason)}
      )
    end
  end

  @doc "Returns a rejected, dead, or blocked event to the pending queue, keeping its event_id."
  def resubmit(%OutboxEvent{status: status} = event)
      when status in ["rejected", "dead", "blocked"] do
    event =
      update!(event,
        status: "pending",
        blocked_reason: nil,
        next_attempt_at: nil,
        attempts: 0
      )

    SubmissionWorker.enqueue_now(event.organization_id)
    event
  end

  @doc """
  Removes an event the Hub never stored, so later events can be sent.

  A hard rejection (400) and a locally blocked event both happen before PPB
  records anything, so no error declaration is needed — discarding is the
  honest resolution when the payload is wrong and cannot be edited here.
  `dead` is deliberately excluded: those events exhausted retries after a
  transient failure and may have reached the Hub.

  The worker's job completed when it hit the halt, so a forced drain is
  enqueued to pick up anything still pending after the delete.
  """
  def discard(%OutboxEvent{status: status} = event) when status in ["rejected", "blocked"] do
    organization_id = event.organization_id

    case Repo.delete(event) do
      {:ok, deleted} ->
        SubmissionWorker.enqueue_now(organization_id)
        {:ok, broadcast_batch(deleted)}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  def discard(%OutboxEvent{}), do: {:error, :not_discardable}

  @doc "Fetches one outbox event scoped to the organization. Raises if not found."
  def get_event!(organization_id, id) do
    Repo.get_by!(OutboxEvent, id: id, organization_id: organization_id)
  end

  @doc """
  Count of outbox events per status for an organization — the admin view's
  summary chips. Pass `:tier` to scope to one participant tier (e.g. the
  manufacturer portal's own queue, distinct from distributor/facility
  events reported by the same organization).
  """
  def count_by_status(organization_id, opts \\ []) do
    counts =
      Repo.all(
        from e in OutboxEvent,
          where: e.organization_id == ^organization_id,
          where: ^tier_filter(opts),
          group_by: e.status,
          select: {e.status, count(e.id)}
      )

    Map.new(counts)
  end

  def list_events(organization_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    Repo.all(
      from e in OutboxEvent,
        where: e.organization_id == ^organization_id,
        where: ^tier_filter(opts),
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: ^limit
    )
  end

  defp batch_event_ids(batch_id) do
    linked =
      from l in "epcis_outbox_event_batches",
        where: l.manufacturer_batch_id == ^batch_id,
        select: l.outbox_event_id

    from e in OutboxEvent,
      where: e.manufacturer_batch_id == ^batch_id,
      select: e.id,
      union: ^linked
  end

  @doc "Batch ids linked to each of these events, keyed by event id."
  def batch_ids_by_event(event_ids) when is_list(event_ids) do
    linked =
      Repo.all(
        from l in "epcis_outbox_event_batches",
          where: l.outbox_event_id in ^event_ids,
          select: {l.outbox_event_id, l.manufacturer_batch_id}
      )

    primary =
      Repo.all(
        from e in OutboxEvent,
          where: e.id in ^event_ids and not is_nil(e.manufacturer_batch_id),
          select: {e.id, e.manufacturer_batch_id}
      )

    (primary ++ linked)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, ids} -> {id, Enum.uniq(ids)} end)
  end

  defp tier_filter(opts) do
    case Keyword.get(opts, :tier) do
      nil -> dynamic(true)
      tier -> dynamic([e], e.participant_tier == ^tier)
    end
  end

  @doc "All manufacturer-tier events tied to one batch, oldest first."
  def list_events_for_batch(organization_id, batch_id)
      when is_integer(organization_id) and is_integer(batch_id) do
    Repo.all(
      from e in OutboxEvent,
        where: e.organization_id == ^organization_id,
        where: e.id in subquery(batch_event_ids(batch_id)),
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end

  @doc """
  Events reported for one source record (e.g. a `Batch`'s status-change
  history), oldest first — for the batch trail view.
  """
  def list_events_for_source(organization_id, source_type, source_id)
      when is_binary(source_type) and is_integer(source_id) do
    Repo.all(
      from e in OutboxEvent,
        where: e.organization_id == ^organization_id,
        where: e.source_type == ^source_type,
        where: e.source_id == ^source_id,
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end

  defp update!(event, changes) do
    {:ok, updated} =
      Repo.transact(fn ->
        updated = event |> Ecto.Changeset.change(changes) |> Repo.update!()
        ThamaniDawa.Partners.Events.notify_status_change(event, updated)
        {:ok, updated}
      end)

    broadcast_batch(updated)
  end

  defp warnings?(%{"warnings" => [_ | _]}), do: true
  defp warnings?(_response), do: false

  defp backoff_seconds(attempts), do: min(30 * Integer.pow(2, attempts - 1), 3600)
end
