defmodule ThamaniDawa.Partners.ManufacturerFulfilment do
  import Ecto.Query

  alias ThamaniDawa.{Gtin, Manufacturing, Partners, Repo}
  alias ThamaniDawa.GS1.Sscc

  alias ThamaniDawa.Manufacturing.{
    Generation,
    GenerationOperation,
    Operations,
    Pallet,
    Product,
    Serial,
    ShipperSscc
  }

  alias ThamaniDawa.Partners.{Idempotency, Job, JobWorker, Order, Shipment}

  @max_serials 75_000
  @max_units 100

  def create_serial_batch(integration, key, params) do
    with {:ok, attrs} <- serial_params(params),
         {:ok, site} <- Partners.fetch_site(integration, attrs.gln),
         %Product{} = product <-
           Repo.get_by(Product,
             organization_id: integration.organization_id,
             gtin: attrs.gtin,
             status: "active"
           ) do
      Idempotency.execute(integration, site, "serial_batch.create", key, params, fn ->
        create_job(integration, site, "serial_batch", attrs.reference, params, fn ->
          prepare_generation(integration, site, product, attrs)
        end)
      end)
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  def create_logistic_unit(
        integration,
        key,
        %{"kind" => kind, "ship_from_gln" => gln, "external_unit_id" => reference} = params
      )
      when kind in ["shipper", "pallet"] do
    with true <-
           reference?(reference) ||
             invalid("external_unit_id", "Provide a stable logistics unit reference."),
         {:ok, site} <- Partners.fetch_site(integration, gln) do
      Idempotency.execute(integration, site, "logistic_unit.create", key, params, fn ->
        create_job(integration, site, kind, reference, params, fn ->
          prepare_logistic_unit(integration, site, kind, params)
        end)
      end)
    end
  end

  def create_logistic_unit(_integration, _key, _params),
    do: invalid("kind", "Provide a shipper or pallet request with a site and external reference.")

  def fetch_serial_batch(integration, id) do
    with {:ok, %Job{kind: "serial_batch"} = job} <- Job.fetch(integration, id) do
      {:ok, job}
    else
      _ -> {:error, :not_found}
    end
  end

  def fetch_logistic_unit(integration, id) do
    with {:ok, %Job{kind: kind} = job} when kind in ["shipper", "pallet"] <-
           Job.fetch(integration, id) do
      {:ok, job}
    else
      _ -> {:error, :not_found}
    end
  end

  def serial_page(job, cursor) do
    with {:ok, after_id} <- decode_cursor(cursor) do
      operation = Repo.get!(GenerationOperation, job.generation_operation_id)

      serials =
        Repo.all(
          from s in Serial,
            where:
              s.organization_id == ^operation.organization_id and
                s.manufacturer_batch_id == ^operation.manufacturer_batch_id and s.id > ^after_id,
            order_by: s.id,
            limit: 101
        )

      page = Enum.take(serials, 100)
      next_cursor = if length(serials) > 100, do: encode_cursor(List.last(page).id)

      {:ok,
       %{
         data:
           Enum.map(
             page,
             &%{
               serial: &1.serial,
               state: "issued",
               packed: not is_nil(&1.manufacturer_shipper_sscc_id)
             }
           ),
         next_cursor: next_cursor
       }}
    end
  end

  def job_data(%Job{kind: "serial_batch"} = job) do
    op = Repo.get!(GenerationOperation, job.generation_operation_id)

    state =
      case op.serial_allocation_status do
        "completed" -> "confirmed"
        status when status in ["pending", "allocating"] -> "queued"
        "failed" -> "rejected"
        _ -> "unknown"
      end

    job
    |> Job.public()
    |> Map.merge(%{
      "state" => state,
      "quantity" => op.serial_quantity,
      "lot" => job.input["lot"],
      "gtin" => job.input["gtin"]
    })
  end

  def job_data(%Job{} = job), do: Map.merge(Job.public(job), job.result || %{})

  def create(integration, key, order_id, params) do
    with {:ok, order} <- Order.fetch(integration, order_id),
         {:ok, site} <- Partners.fetch_site(integration, order.ship_from_gln),
         {:ok, reference, units} <- shipment_params(params) do
      Idempotency.execute(integration, site, "shipment.create", key, {order.id, params}, fn ->
        insert_shipment(integration, site, order, reference, units)
      end)
    end
  end

  def dispatch(integration, key, id, params) do
    with {:ok, shipment} <- Shipment.fetch(integration, id),
         order <- Repo.get!(Order, shipment.order_id),
         {:ok, site} <- Partners.fetch_site(integration, order.ship_from_gln),
         {:ok, timestamp, ssccs} <- dispatch_params(params) do
      Idempotency.execute(integration, site, "shipment.dispatch", key, {id, params}, fn ->
        ship(Shipment.lock!(shipment.id), integration, ssccs, timestamp)
      end)
    end
  end

  def public(shipment, integration) do
    domain =
      Repo.get_by!(Manufacturing.Shipment,
        organization_id: integration.organization_id,
        partner_shipment_id: shipment.id
      )

    %{
      "id" => shipment.id,
      "order_id" => shipment.order_id,
      "external_shipment_id" => shipment.external_shipment_id,
      "allocation_state" => shipment.allocation_state,
      "physical_state" => shipment.physical_state,
      "event_time" => shipment.event_time && DateTime.to_iso8601(shipment.event_time),
      "ssccs" => shipment.manifest["ssccs"],
      "epcis_state" =>
        ThamaniDawa.Partners.Reporting.shipment_state(
          integration.organization_id,
          "manufacturer",
          domain.id
        )
    }
  end

  defp insert_shipment(integration, site, order, reference, inputs) do
    order = Repo.one!(from o in Order, where: o.id == ^order.id, lock: "FOR UPDATE")

    existing =
      Repo.get_by(Shipment,
        integration_id: integration.id,
        site_id: site.id,
        external_shipment_id: reference
      )

    case existing do
      %Shipment{manifest: %{"units" => ^inputs}, order_id: order_id} when order_id == order.id ->
        shipment_response(existing, integration, 200)

      %Shipment{} ->
        {:error, :reference_conflict}

      nil ->
        with {:ok, units} <- resolve_units(integration, site, inputs),
             quantities <-
               Enum.reduce(units, %{}, fn {_kind, unit}, acc ->
                 Map.merge(acc, unit_counts(unit), fn _gtin, a, b -> a + b end)
               end),
             :ok <- check_order(order, quantities) do
          manifest = %{
            "units" => inputs,
            "ssccs" => Enum.sort(Enum.map(units, fn {_kind, unit} -> unit.code end)),
            "quantities" => quantities
          }

          shipment =
            Repo.insert!(%Shipment{
              order_id: order.id,
              integration_id: integration.id,
              site_id: site.id,
              external_shipment_id: reference,
              manifest: manifest,
              allocation_state: "confirmed",
              physical_state: "awaiting_dispatch"
            })

          selections = Enum.map(units, fn {kind, unit} -> {kind, unit.id} end)

          case Manufacturing.prepare_partner_shipment(
                 integration,
                 site,
                 order,
                 shipment.id,
                 selections
               ) do
            {:ok, _domain} -> shipment_response(shipment, integration, 201)
            {:error, reason} -> domain_error(reason)
          end
        end
    end
  end

  defp shipment_response(shipment, integration, status),
    do:
      {:ok, status, %{"data" => public(shipment, integration)},
       "/partner/v1/shipments/" <> shipment.id}

  defp ship(shipment, integration, ssccs, timestamp) do
    cond do
      ssccs != shipment.manifest["ssccs"] ->
        {:error, :state_conflict}

      shipment.physical_state == "dispatched" ->
        if DateTime.compare(timestamp, shipment.event_time) == :eq,
          do: {:ok, 200, %{"data" => public(shipment, integration)}, nil},
          else: {:error, :state_conflict}

      true ->
        case Manufacturing.dispatch_partner_shipment(integration, shipment.id, timestamp) do
          {:ok, _domain} ->
            updated =
              shipment
              |> Ecto.Changeset.change(physical_state: "dispatched", event_time: timestamp)
              |> Repo.update!()

            {:ok, 200, %{"data" => public(updated, integration)}, nil}

          {:error, reason} ->
            domain_error(reason)
        end
    end
  end

  defp serial_params(
         %{
           "external_batch_id" => reference,
           "ship_from_gln" => gln,
           "lot" => lot,
           "gtin" => gtin,
           "quantity" => quantity,
           "production_date" => production,
           "expiry_date" => expiry
         } = params
       )
       when map_size(params) == 7 and is_integer(quantity) and quantity in 1..@max_serials and
              is_binary(production) and is_binary(expiry) do
    with true <- reference?(reference),
         true <- reference?(lot),
         {:ok, gtin} <- Gtin.normalize(gtin),
         {:ok, production} <- Date.from_iso8601(production),
         {:ok, expiry} <- Date.from_iso8601(expiry),
         true <- Date.compare(expiry, production) == :gt do
      {:ok,
       %{
         reference: reference,
         gln: gln,
         gtin: gtin,
         lot: lot,
         quantity: quantity,
         production_date: production,
         expiry_date: expiry
       }}
    else
      _ -> invalid("serial_batch", "Check the GTIN, lot, reference, quantity and dates.")
    end
  end

  defp serial_params(_params),
    do: invalid("serial_batch", "Provide a valid serial batch request.")

  defp prepare_generation(integration, site, product, attrs) do
    params = %{
      batch_no: attrs.lot,
      production_date: attrs.production_date,
      expiry_date: attrs.expiry_date,
      pack_quantity: attrs.quantity,
      packs_per_shipper: 1,
      from_gln: site.gln,
      from_company_name: site.name
    }

    with {:ok, %{operation: op}} <-
           Operations.prepare_generation(integration.organization_id, product.id, params),
         {:ok, _queued} <- Generation.enqueue(op, []) do
      {:ok, %{generation_operation_id: op.id}}
    else
      {:error, reason} -> domain_error(reason)
    end
  end

  defp create_job(integration, site, kind, reference, params, prepare) do
    job =
      Repo.get_by(Job,
        integration_id: integration.id,
        site_id: site.id,
        kind: kind,
        external_reference: reference
      )

    case job do
      %Job{input: ^params} ->
        job_response(job)

      %Job{} ->
        {:error, :reference_conflict}

      nil ->
        with {:ok, links} <- prepare.() do
          fields =
            Map.merge(links, %{
              integration_id: integration.id,
              site_id: site.id,
              kind: kind,
              external_reference: reference,
              input: params,
              state: "queued"
            })

          job = Repo.insert!(struct!(Job, fields))
          if kind != "serial_batch", do: Oban.insert!(JobWorker.new(%{job_id: job.id}))
          job_response(job)
        end
    end
  end

  defp job_response(job), do: {:ok, 202, %{"data" => job_data(job)}, Job.location(job)}

  defp prepare_logistic_unit(
         integration,
         site,
         "shipper",
         %{"serial_batch_id" => batch_id, "serials" => serials, "destination_gln" => destination} =
           params
       )
       when map_size(params) == 6 and is_list(serials) and length(serials) in 1..1_000 do
    with true <-
           (Enum.all?(serials, &serial?/1) and serials == Enum.uniq(serials)) ||
             invalid("serials", "Provide distinct actual serials."),
         true <-
           (gln?(destination) and destination != site.gln) ||
             invalid("destination_gln", "Use a valid destination GLN."),
         {:ok, %Job{site_id: site_id} = batch_job} when site_id == site.id <-
           fetch_serial_batch(integration, batch_id),
         %GenerationOperation{serial_allocation_status: "completed"} = operation <-
           Repo.get!(GenerationOperation, batch_job.generation_operation_id) do
      case Operations.prepare_partner_shipper(
             integration,
             operation.manufacturer_batch_id,
             site.gln,
             destination,
             serials
           ) do
        {:ok, session} -> {:ok, %{aggregation_session_id: session.id}}
        {:error, reason} -> domain_error(reason)
      end
    else
      {:ok, %Job{}} -> {:error, :not_found}
      %GenerationOperation{} -> {:error, :state_conflict}
      {:error, reason} -> {:error, reason}
    end
  end

  defp prepare_logistic_unit(
         integration,
         site,
         "pallet",
         %{"ssccs" => ssccs, "order_number" => order_number} = params
       )
       when map_size(params) == 5 and is_list(ssccs) and length(ssccs) in 1..@max_units do
    with true <-
           (Enum.all?(ssccs, &Sscc.valid?/1) and ssccs == Enum.uniq(ssccs)) ||
             invalid("ssccs", "Provide distinct shipper SSCCs."),
         true <-
           reference?(order_number) ||
             invalid("order_number", "Provide the GS1 packing order reference."),
         {:ok, session} <- Operations.prepare_partner_pallet(integration, site.gln, ssccs) do
      {:ok, %{aggregation_session_id: session.id}}
    else
      {:error, reason} -> domain_error(reason)
    end
  end

  defp prepare_logistic_unit(_integration, _site, _kind, _params),
    do:
      invalid(
        "unit",
        "Provide serials and destination for a shipper, or shipper SSCCs and a packing order reference for a pallet."
      )

  defp shipment_params(%{"external_shipment_id" => reference, "units" => units} = params)
       when map_size(params) == 2 and is_list(units) and length(units) in 1..@max_units do
    if reference?(reference) and Enum.all?(units, &unit_ref?/1) and units == Enum.uniq(units),
      do: {:ok, reference, Enum.sort(units)},
      else: invalid("units", "Provide a stable shipment reference and distinct unit identifiers.")
  end

  defp shipment_params(_params),
    do: invalid("units", "Provide one or more eligible shippers or pallets.")

  defp unit_ref?(%{"kind" => kind, "sscc" => sscc} = unit)
       when kind in ["shipper", "pallet"] and map_size(unit) == 2,
       do: Sscc.valid?(sscc)

  defp unit_ref?(%{"kind" => kind, "id" => id} = unit)
       when kind in ["shipper", "pallet"] and map_size(unit) == 2,
       do: match?({:ok, _id}, Ecto.UUID.cast(id))

  defp unit_ref?(_unit), do: false

  defp resolve_units(integration, site, units) do
    Enum.reduce_while(units, {:ok, []}, fn unit, {:ok, acc} ->
      kind = if unit["kind"] == "shipper", do: :shipper, else: :pallet
      schema = if kind == :shipper, do: ShipperSscc, else: Pallet
      code = resolve_unit_code(integration, site, unit)

      case Repo.get_by(schema,
             organization_id: integration.organization_id,
             from_gln: site.gln,
             code: code || ""
           ) do
        nil ->
          {:halt, {:error, :not_found}}

        record ->
          if kind == :pallet and
               Enum.any?(
                 Repo.preload(record, :shipper_ssccs).shipper_ssccs,
                 &(&1.from_gln != site.gln)
               ) do
            {:halt, {:error, :not_found}}
          else
            if Enum.any?(acc, fn {existing_kind, existing} ->
                 existing_kind == kind and existing.id == record.id
               end),
               do: {:halt, invalid("units", "The same unit was selected twice.")},
               else: {:cont, {:ok, [{kind, record} | acc]}}
          end
      end
    end)
  end

  defp resolve_unit_code(_integration, _site, %{"sscc" => code}), do: code

  defp resolve_unit_code(integration, site, %{"kind" => kind, "id" => id}) do
    case fetch_logistic_unit(integration, id) do
      {:ok, %Job{state: "confirmed", kind: ^kind, site_id: site_id, result: %{"sscc" => code}}}
      when site_id == site.id ->
        code

      _ ->
        nil
    end
  end

  defp unit_counts(%ShipperSscc{gtin: gtin, count_of_trade_items: amount})
       when is_binary(gtin) and is_integer(amount) and amount > 0 do
    case Gtin.normalize(gtin) do
      {:ok, canonical} -> %{canonical => amount}
      {:error, _reason} -> %{}
    end
  end

  defp unit_counts(%Pallet{} = pallet) do
    pallet
    |> Repo.preload(:shipper_ssccs)
    |> Map.fetch!(:shipper_ssccs)
    |> Enum.reduce(%{}, &Map.merge(&2, unit_counts(&1), fn _gtin, a, b -> a + b end))
  end

  defp unit_counts(_unit), do: %{}

  defp check_order(order, quantities) when map_size(quantities) > 0 do
    expected = Map.new(order.lines, &{&1["gtin"], &1["quantity"]})

    accumulated =
      Repo.all(from s in Shipment, where: s.order_id == ^order.id, select: s.manifest)
      |> Enum.reduce(quantities, fn manifest, acc ->
        Map.merge(acc, manifest["quantities"] || %{}, fn _gtin, a, b -> a + b end)
      end)

    if Enum.all?(accumulated, fn {gtin, amount} -> amount <= Map.get(expected, gtin, 0) end),
      do: :ok,
      else: invalid("units", "Shipment contents exceed the order's GTIN quantities.")
  end

  defp check_order(_order, _quantities),
    do: invalid("units", "Selected units have no confirmed trade items.")

  defp dispatch_params(%{"event_time" => time, "ssccs" => ssccs} = params)
       when map_size(params) == 2 and is_binary(time) and is_list(ssccs) and
              length(ssccs) in 1..@max_units do
    with {:ok, timestamp, _offset} <- DateTime.from_iso8601(time),
         true <- elem(timestamp.microsecond, 0) == 0,
         true <- DateTime.compare(timestamp, DateTime.utc_now()) != :gt,
         true <- Enum.all?(ssccs, &Sscc.valid?/1) and ssccs == Enum.uniq(ssccs) do
      {:ok, %{timestamp | microsecond: {0, 6}}, Enum.sort(ssccs)}
    else
      _ ->
        invalid(
          "event_time",
          "Provide a past or current event time in whole seconds and distinct SSCCs."
        )
    end
  end

  defp dispatch_params(_params),
    do: invalid("dispatch", "Provide event_time and confirmed SSCCs.")

  defp encode_cursor(id), do: Base.url_encode64(Integer.to_string(id), padding: false)
  defp decode_cursor(nil), do: {:ok, 0}

  defp decode_cursor(value) when is_binary(value) and byte_size(value) <= 26 do
    with {:ok, integer} <- Base.url_decode64(value, padding: false),
         {id, ""} when id in 1..9_223_372_036_854_775_807 <- Integer.parse(integer) do
      {:ok, id}
    else
      _ -> invalid("cursor", "Use the cursor from the previous page.")
    end
  end

  defp decode_cursor(_value), do: invalid("cursor", "Use the cursor from the previous page.")

  defp reference?(value) when is_binary(value) and byte_size(value) in 1..128,
    do: String.trim(value) == value and not String.contains?(value, <<0>>)

  defp reference?(_value), do: false

  defp serial?(value) when is_binary(value), do: Regex.match?(~r/\A[!-~]{1,20}\z/, value)
  defp serial?(_value), do: false

  defp gln?(<<body::binary-size(12), digit::binary-size(1)>> = gln),
    do:
      Regex.match?(~r/\A[0-9]{13}\z/, gln) and
        Integer.to_string(Sscc.mod10_check_digit(body)) == digit

  defp gln?(_value), do: false

  defp domain_error({:error, reason}), do: domain_error(reason)
  defp domain_error(:forbidden), do: {:error, :forbidden}

  defp domain_error(%Ecto.Changeset{}),
    do: invalid("request", "The domain record failed validation.")

  defp domain_error(_reason), do: {:error, :state_conflict}
  defp invalid(field, message), do: {:error, {:validation, field, message}}
end
