defmodule ThamaniDawa.Partners.DistributorFulfilment do
  import Ecto.Query

  alias ThamaniDawa.{Distributor, Gtin, GS1Decoder, Partners, Repo}
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.GS1.Sscc

  alias ThamaniDawa.Partners.{
    EventTime,
    Idempotency,
    Job,
    Order,
    ParcelAllocation,
    ParcelAllocationWorker,
    Shipment
  }

  @max_parcels 100
  @max_items 2_000

  def create(integration, key, order_id, params) do
    with {:ok, order} <- Order.fetch(integration, order_id),
         {:ok, site} <- Partners.fetch_site(integration, order.ship_from_gln),
         {:ok, reference, parcels} <- validate(params) do
      Idempotency.execute(integration, site, "shipment.create", key, {order.id, params}, fn ->
        prepare(integration, site, order, reference, parcels)
      end)
    end
  end

  def validate(%{"external_shipment_id" => reference, "parcels" => parcels} = body)
      when map_size(body) == 2 and is_list(parcels) and length(parcels) in 1..@max_parcels do
    with true <-
           valid_reference?(reference) ||
             invalid("external_shipment_id", "Provide a stable external shipment reference."),
         {:ok, parcels} <- collect(parcels, &parcel/2),
         :ok <- check_manifest(parcels) do
      {:ok, reference, parcels}
    end
  end

  def validate(_body),
    do:
      invalid(
        "parcels",
        "Provide an external shipment reference and 1 to #{@max_parcels} parcels."
      )

  def preview(integration, site, reference, parcels) do
    existing =
      Repo.get_by(Shipment,
        integration_id: integration.id,
        site_id: site.id,
        external_shipment_id: reference
      )

    case existing do
      %Shipment{manifest: %{"parcels" => ^parcels}} -> :ok
      %Shipment{} -> {:error, :reference_conflict}
      nil -> Distributor.preview_partner_stock(integration.organization_id, site.id, parcels)
    end
  end

  def dispatch(integration, key, id, params) do
    with {:ok, shipment} <- Shipment.fetch(integration, id),
         order <- Repo.get!(Order, shipment.order_id),
         {:ok, site} <- Partners.fetch_site(integration, order.ship_from_gln),
         {:ok, timestamp, ssccs} <- dispatch_details(params) do
      Idempotency.execute(integration, site, "shipment.dispatch", key, {id, params}, fn ->
        dispatch_locked(Shipment.lock!(shipment.id), integration, timestamp, ssccs)
      end)
    end
  end

  def public(shipment, integration) do
    parcels = ParcelAllocation.for_shipment(shipment.id)

    domain =
      Repo.get_by(Distributor.Shipment,
        partner_shipment_id: shipment.id,
        organization_id: integration.organization_id
      )

    %{
      "id" => shipment.id,
      "order_id" => shipment.order_id,
      "external_shipment_id" => shipment.external_shipment_id,
      "allocation_state" => shipment.allocation_state,
      "physical_state" => shipment.physical_state,
      "event_time" => shipment.event_time && DateTime.to_iso8601(shipment.event_time),
      "epcis_state" => reporting_state(domain),
      "parcels" => Enum.map(parcels, &ParcelAllocation.public/1)
    }
    |> Map.merge(ThamaniDawa.Partners.stamps(shipment))
  end

  defp prepare(integration, site, order, reference, parcels) do
    order = Repo.one!(from o in Order, where: o.id == ^order.id, lock: "FOR UPDATE")
    manifest = %{"parcels" => parcels}

    existing =
      Repo.get_by(Shipment,
        integration_id: integration.id,
        site_id: site.id,
        external_shipment_id: reference
      )

    case existing do
      nil ->
        with :ok <- check_order_quantities(order, parcels) do
          insert_manifest(integration, site, order, reference, manifest)
        end

      %Shipment{order_id: order_id, manifest: ^manifest} when order_id == order.id ->
        job = Repo.get_by!(Job, shipment_id: existing.id, kind: "allocate_parcels")
        accepted(existing, job)

      %Shipment{} ->
        {:error, :reference_conflict}
    end
  end

  defp insert_manifest(integration, site, order, reference, manifest) do
    shipment =
      Repo.insert!(%Shipment{
        order_id: order.id,
        integration_id: integration.id,
        site_id: site.id,
        external_shipment_id: reference,
        manifest: manifest,
        allocation_state: "queued",
        physical_state: "awaiting_dispatch"
      })

    parcels = Enum.with_index(manifest["parcels"], 1)

    shippers =
      Distributor.prepare_partner_shipment!(integration, site, order, shipment.id, parcels)

    for {parcel, shipper} <- Enum.zip(manifest["parcels"], shippers) do
      Repo.insert!(%ParcelAllocation{
        shipment_id: shipment.id,
        shipper_id: shipper.id,
        external_parcel_id: parcel["external_parcel_id"],
        requested_sscc: parcel["sscc"]
      })
    end

    job =
      Repo.insert!(%Job{
        integration_id: integration.id,
        site_id: site.id,
        shipment_id: shipment.id,
        kind: "allocate_parcels",
        state: "queued"
      })

    %{job_id: job.id} |> ParcelAllocationWorker.new() |> Oban.insert!()

    {:ok, _} =
      ThamaniDawa.Partners.Webhooks.emit(integration, "shipment.created", fn ->
        public(shipment, integration)
      end)

    ThamaniDawa.Partners.Webhooks.Publisher.order_changed(order.id)
    accepted(shipment, job)
  end

  defp accepted(shipment, job) do
    {:ok, 202, %{"data" => %{"id" => shipment.id, "job_id" => job.id}}, Job.location(job)}
  end

  defp check_order_quantities(order, parcels) do
    existing =
      Repo.all(
        from s in Shipment,
          where: s.order_id == ^order.id and s.physical_state != "cancelled",
          select: s.manifest
      )
      |> Enum.flat_map(& &1["parcels"])

    requested =
      (existing ++ parcels)
      |> Enum.flat_map(& &1["items"])
      |> Enum.frequencies_by(& &1["gtin"])

    expected = Map.new(order.lines, &{&1["gtin"], &1["quantity"]})

    if Enum.all?(requested, fn {gtin, count} -> count <= Map.get(expected, gtin, 0) end),
      do: :ok,
      else: invalid("parcels", "Shipment contents exceed the order's GTIN quantities.")
  end

  defp parcel(%{"external_parcel_id" => reference, "items" => items} = parcel, index)
       when is_list(items) and length(items) in 1..@max_items do
    sscc = parcel["sscc"]

    with true <-
           Map.keys(parcel) -- ~w(external_parcel_id items sscc) == [] ||
             invalid("parcels.#{index}", "Contains unsupported fields."),
         true <-
           valid_reference?(reference) ||
             invalid("parcels.#{index}.external_parcel_id", "Provide a stable parcel reference."),
         true <-
           (is_nil(sscc) or Sscc.valid?(sscc)) ||
             invalid("parcels.#{index}.sscc", "Use a valid SSCC."),
         {:ok, items} <- collect(items, &item(&1, "parcels.#{index}.items.#{&2}")) do
      {:ok,
       %{
         "external_parcel_id" => reference,
         "sscc" => sscc,
         "items" => Enum.sort_by(items, &{&1["gtin"], &1["serial"]})
       }}
    end
  end

  defp parcel(_value, index),
    do: invalid("parcels.#{index}", "Provide actual serialized items and a parcel reference.")

  defp item(%{"scan" => raw} = item, field)
       when map_size(item) == 1 and is_binary(raw) and byte_size(raw) in 1..256 do
    with {:ok, %{gtin: gtin, serial: serial} = parsed} <- GS1Decoder.parse(raw),
         true <- valid_serial?(serial),
         {:ok, normalized} <- Gtin.normalize(gtin) do
      {:ok,
       %{
         "gtin" => normalized,
         "serial" => serial,
         "scan" => raw,
         "batch" => parsed.batch_no,
         "production_date" => parsed.production_date && Date.to_iso8601(parsed.production_date),
         "expiry_date" => parsed.expiry_date && Date.to_iso8601(parsed.expiry_date)
       }}
    else
      _ -> invalid(field, "Use a GS1 scan containing GTIN and serial.")
    end
  end

  defp item(%{"gtin" => gtin, "serial" => serial} = item, field) when map_size(item) == 2 do
    with {:ok, normalized} <- Gtin.normalize(gtin),
         true <- valid_serial?(serial) do
      {:ok, %{"gtin" => normalized, "serial" => serial}}
    else
      _ -> invalid(field, "Provide a valid GTIN and actual serial.")
    end
  end

  defp item(_value, field), do: invalid(field, "Provide a GS1 scan or a GTIN and serial.")

  defp collect(values, parse) do
    values
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {value, index}, {:ok, parsed} ->
      case parse.(value, index) do
        {:ok, item} -> {:cont, {:ok, [item | parsed]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, parsed} -> {:ok, Enum.reverse(parsed)}
      error -> error
    end
  end

  defp check_manifest(parcels) do
    items = Enum.flat_map(parcels, & &1["items"])
    ssccs = Enum.reject(Enum.map(parcels, & &1["sscc"]), &is_nil/1)

    cond do
      length(items) > @max_items ->
        {:error, :too_large}

      not unique?(items, &{&1["gtin"], &1["serial"]}) ->
        invalid("parcels", "A serialized item appears more than once.")

      not unique?(parcels, & &1["external_parcel_id"]) ->
        invalid("parcels", "Parcel references must be unique.")

      ssccs != Enum.uniq(ssccs) ->
        invalid("parcels", "An existing SSCC appears more than once.")

      true ->
        :ok
    end
  end

  defp unique?(values, key), do: length(values) == length(Enum.uniq_by(values, key))

  defp valid_reference?(value) when is_binary(value) and byte_size(value) in 1..128,
    do: String.trim(value) == value and not String.contains?(value, <<0>>)

  defp valid_reference?(_value), do: false

  defp valid_serial?(value) when is_binary(value), do: Regex.match?(~r/\A[!-~]{1,20}\z/, value)
  defp valid_serial?(_value), do: false

  defp dispatch_details(%{"event_time" => value, "ssccs" => ssccs} = params)
       when map_size(params) == 2 and is_binary(value) and is_list(ssccs) and
              length(ssccs) in 1..@max_parcels do
    with {:ok, event_time, _offset} <- DateTime.from_iso8601(value),
         true <- Enum.all?(ssccs, &Sscc.valid?/1) and ssccs == Enum.uniq(ssccs) do
      {:ok, event_time, Enum.sort(ssccs)}
    else
      _ ->
        invalid("dispatch", "Provide an event time with an offset and distinct confirmed SSCCs.")
    end
  end

  defp dispatch_details(_params),
    do: invalid("dispatch", "Provide event_time and confirmed SSCCs.")

  defp dispatch_locked(shipment, integration, timestamp, ssccs) do
    expected =
      shipment.id |> ParcelAllocation.for_shipment() |> Enum.map(& &1.sscc) |> Enum.sort()

    cond do
      shipment.physical_state == "cancelled" ->
        {:error, {:state_conflict, :shipment_cancelled}}

      shipment.allocation_state != "confirmed" ->
        {:error, {:state_conflict, :allocation_not_confirmed}}

      expected != ssccs ->
        {:error, {:state_conflict, :ssccs_mismatch}}

      shipment.physical_state == "dispatched" ->
        if DateTime.compare(shipment.event_time, timestamp) == :eq,
          do: {:ok, 200, %{"data" => public(shipment, integration)}, nil},
          else: {:error, {:state_conflict, :already_dispatched}}

      true ->
        with :ok <-
               EventTime.check(timestamp, EventTime.distributor_packed_at(shipment.id)) do
          dispatch_now(shipment, integration, timestamp)
        end
    end
  end

  defp dispatch_now(shipment, integration, timestamp) do
    Distributor.dispatch_partner_shipment!(integration, shipment.id, timestamp)

    dispatched =
      shipment
      |> Ecto.Changeset.change(
        physical_state: "dispatched",
        event_time: %{timestamp | microsecond: {elem(timestamp.microsecond, 0), 6}}
      )
      |> Repo.update!()

    data = public(dispatched, integration)
    {:ok, _} = ThamaniDawa.Partners.Webhooks.emit(integration, "shipment.dispatched", data)
    ThamaniDawa.Partners.Webhooks.Publisher.order_changed(dispatched.order_id)
    {:ok, 200, %{"data" => data}, nil}
  end

  defp reporting_state(nil), do: "not_started"

  defp reporting_state(domain) do
    case Repo.one(
           from e in OutboxEvent,
             where:
               e.organization_id == ^domain.organization_id and
                 e.participant_tier == "distributor",
             where:
               e.source_type == "shipment" and e.source_id == ^domain.id and
                 e.event_type == "shipping",
             order_by: [desc: e.id],
             limit: 1
         ) do
      event -> ThamaniDawa.Partners.Reporting.state(event)
    end
  end

  defp invalid(field, message), do: {:error, {:validation, field, message}}
end
