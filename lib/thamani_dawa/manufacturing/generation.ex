defmodule ThamaniDawa.Manufacturing.Generation do
  @moduledoc false

  import Ecto.Query, warn: false

  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.GenerationOperation
  alias ThamaniDawa.Manufacturing.GenerationRequest
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Manufacturing.SsccBatch
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  @insert_chunk_size 1_000
  @default_chunk_size 5_000
  @default_max_resends 3
  @default_stuck_minutes 5
  @default_reconcile_settle_seconds 180

  def serial_chunk_size, do: config(:serial_chunk_size, @default_chunk_size)
  def combined_shipper_creation?, do: config(:combined_shipper_creation, false)
  def max_reconciliation_resends, do: config(:max_reconciliation_resends, @default_max_resends)
  def stuck_request_minutes, do: config(:stuck_request_minutes, @default_stuck_minutes)

  def reconcile_settle_seconds,
    do: config(:reconcile_settle_seconds, @default_reconcile_settle_seconds)

  def gs1_idempotency?, do: config(:gs1_idempotency, false)

  defp config(key, default),
    do: :thamani_dawa |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)

  @estimate_after_seconds 5
  @history_days 30

  def progress(%GenerationOperation{} = op) do
    total = op.serial_quantity || 0
    done = min(op.serials_confirmed_count || 0, total)
    %{done: done, total: total, seconds_left: seconds_left(op, done, total)}
  end

  defp seconds_left(_op, done, total) when total == 0 or done >= total, do: 0

  defp seconds_left(op, done, total) do
    with %DateTime{} = started <- first_sent_at(op.id),
         elapsed when elapsed >= @estimate_after_seconds <-
           DateTime.diff(DateTime.utc_now(), started, :second),
         rate when is_number(rate) and rate > 0 <- serial_rate(op, done, elapsed) do
      if done > 0,
        do: round((total - done) / rate),
        else: round(total / rate) - elapsed
    else
      _ -> nil
    end
  end

  defp serial_rate(_op, done, elapsed) when done > 0, do: done / elapsed
  defp serial_rate(op, _done, _elapsed), do: historical_rate(op.organization_id)

  defp first_sent_at(operation_id) do
    Repo.one(
      from r in GenerationRequest,
        where: r.manufacturer_generation_operation_id == ^operation_id,
        select: min(r.sent_at)
    )
  end

  defp historical_rate(organization_id) do
    since = DateTime.utc_now() |> DateTime.add(-@history_days, :day)

    {serials, seconds} =
      Repo.one(
        from r in GenerationRequest,
          where: r.organization_id == ^organization_id,
          where: r.status == "completed" and r.serial_count > 0,
          where: not is_nil(r.sent_at) and not is_nil(r.completed_at),
          where: r.completed_at >= ^since,
          select:
            {sum(r.serial_count),
             sum(fragment("GREATEST(EXTRACT(EPOCH FROM (? - ?)), 1)", r.completed_at, r.sent_at))}
      )

    if serials && seconds, do: to_float(serials) / to_float(seconds)
  end

  defp to_float(%Decimal{} = value), do: Decimal.to_float(value)
  defp to_float(value) when is_number(value), do: value / 1

  def prepare_operation(organization_id, product, batch, attrs) do
    create_shippers = truthy?(attrs["create_shippers"] || attrs[:create_shippers])
    serial_quantity = attrs["serial_quantity"] || attrs[:serial_quantity] || batch.pack_quantity
    mode = if create_shippers, do: "together", else: "serials_only"
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    operation =
      %GenerationOperation{
        organization_id: organization_id,
        manufacturer_product_id: product.id,
        manufacturer_batch_id: batch.id
      }
      |> GenerationOperation.changeset(%{
        operation_key: Ecto.UUID.generate(),
        serial_quantity: serial_quantity,
        status: "pending",
        serial_allocation_status: "pending",
        sscc_allocation_status: if(create_shippers, do: "pending", else: "not_required"),
        sscc_quantity: if(create_shippers, do: batch.expected_shipper_count || 0, else: 0),
        create_shippers: create_shippers,
        shipper_quantity: batch.packs_per_shipper,
        shipper_index: 0,
        mode: mode,
        request_status: "pending",
        serial_request_payload: serial_request_payload(product, batch, create_shippers),
        started_at: now
      })
      |> Repo.insert!()

    requests = ensure_requests!(operation, batch, product)
    {operation, List.first(requests)}
  end

  def ensure_requests!(%GenerationOperation{} = operation, %Batch{} = batch, product) do
    specs = request_specs(operation, batch, product)

    requests =
      Enum.map(specs, fn spec ->
        attrs = Map.merge(base_request_attrs(operation, batch, product, spec), spec)
        insert_request!(attrs)
      end)

    from(o in GenerationOperation, where: o.id == ^operation.id)
    |> Repo.update_all(set: [generation_request_count: length(requests)])

    requests
  end

  defp insert_request!(attrs) do
    %GenerationRequest{}
    |> GenerationRequest.changeset(attrs)
    |> Repo.insert(on_conflict: :nothing, conflict_target: :request_key, returning: true)
    |> case do
      {:ok, %{id: nil}} -> Repo.get_by!(GenerationRequest, request_key: attrs.request_key)
      {:ok, request} -> request
      {:error, changeset} -> raise "invalid generation request: #{inspect(changeset.errors)}"
    end
  end

  defp base_request_attrs(operation, batch, product, spec) do
    %{
      organization_id: operation.organization_id,
      manufacturer_generation_operation_id: operation.id,
      manufacturer_batch_id: batch.id,
      manufacturer_product_id: product.id,
      status: "pending",
      request_key: spec.request_key,
      idempotency_key: spec.request_key,
      chunk_index: spec.chunk_index,
      shipper_index: spec[:shipper_index],
      units_per_shipper: operation.shipper_quantity
    }
  end

  defp request_specs(operation, batch, product) do
    cond do
      operation.mode == "serials_only" or not operation.create_shippers ->
        serial_request_specs(operation, batch, product, "serials_only")

      combined_shipper_creation?() ->
        combined_request_specs(operation, batch, product)

      true ->
        serial_request_specs(operation, batch, product, "serials_only")
    end
  end

  defp serial_request_specs(operation, batch, product, kind) do
    total = operation.serial_quantity || batch.pack_quantity || 0
    chunk_size = serial_chunk_size()

    0
    |> Stream.iterate(&(&1 + 1))
    |> Enum.reduce_while({0, []}, fn chunk_index, {offset, acc} ->
      if offset >= total do
        {:halt, acc}
      else
        count = min(chunk_size, total - offset)

        spec = %{
          kind: kind,
          chunk_index: chunk_index,
          serial_count: count,
          shipper_count: 0,
          request_payload: serial_chunk_payload(batch, product, count, false)
        }

        spec = Map.put(spec, :request_key, request_key(operation, kind, chunk_index))
        {:cont, {offset + count, acc ++ [spec]}}
      end
    end)
  end

  defp combined_request_specs(operation, batch, product) do
    total_serials = operation.serial_quantity || batch.pack_quantity || 0
    per_shipper = operation.shipper_quantity || batch.packs_per_shipper
    full_shippers = div(total_serials, per_shipper)
    remainder = total_serials - full_shippers * per_shipper
    shipper_chunk = max(div(serial_chunk_size(), per_shipper), 1)

    together =
      0
      |> Stream.iterate(&(&1 + 1))
      |> Enum.reduce_while({0, []}, fn chunk_index, {shipper_offset, acc} ->
        if shipper_offset >= full_shippers do
          {:halt, acc}
        else
          shippers = min(shipper_chunk, full_shippers - shipper_offset)
          count = shippers * per_shipper

          spec = %{
            kind: "together",
            chunk_index: chunk_index,
            serial_count: count,
            shipper_count: shippers,
            request_payload: together_chunk_payload(operation, batch, product, count),
            request_key: request_key(operation, "together", chunk_index)
          }

          {:cont, {shipper_offset + shippers, acc ++ [spec]}}
        end
      end)

    if remainder > 0 do
      chunk_index = length(together)

      together ++
        [
          %{
            kind: "serials_only",
            chunk_index: chunk_index,
            serial_count: remainder,
            shipper_count: 0,
            request_payload: serial_chunk_payload(batch, product, remainder, false),
            request_key: request_key(operation, "serials_only", chunk_index)
          }
        ]
    else
      together
    end
  end

  defp serial_chunk_payload(batch, product, count, create_shippers) do
    %{
      "barcode" => product.gtin,
      "batch" => batch.batch_no,
      "production" => Date.to_iso8601(batch.production_date),
      "expiry" => Date.to_iso8601(batch.expiry_date),
      "trade_item_qty" => Integer.to_string(count),
      "create_shippers" => create_shippers
    }
  end

  defp together_chunk_payload(operation, batch, product, count) do
    batch
    |> serial_chunk_payload(product, count, true)
    |> Map.put("create_shippers", true)
    |> Map.put(
      "shipper_qty",
      Integer.to_string(operation.shipper_quantity || batch.packs_per_shipper)
    )
    |> Map.put("from", %{"gln" => batch.from_gln})
    |> Map.put("to", ThamaniDawa.Manufacturing.Destination.gs1_to(batch))
    |> maybe_put("order_number", batch.order_number)
  end

  def enqueue(operation_or_id, opts \\ [])
  def enqueue(%GenerationOperation{id: id}, opts), do: enqueue(id, opts)

  def enqueue(operation_id, opts) when is_integer(operation_id) do
    args = %{"operation_id" => operation_id}
    args = if opts[:request_id], do: Map.put(args, "request_id", opts[:request_id]), else: args
    unique_keys = if args["request_id"], do: [:operation_id, :request_id], else: [:operation_id]

    opts =
      [
        queue: :gs1_generation,
        max_attempts: 20,
        unique: [
          period: 300,
          keys: unique_keys,
          states: [:available, :scheduled, :executing, :retryable]
        ]
      ]
      |> Keyword.merge(Keyword.take(opts, [:schedule_in]))

    args |> ThamaniDawa.Manufacturing.IdentifierAllocationWorker.new(opts) |> Oban.insert()
  end

  def enqueue_reconcile(request_id) when is_integer(request_id) do
    %{request_id: request_id}
    |> ThamaniDawa.Manufacturing.GenerationReconcileWorker.new(
      queue: :gs1_generation,
      max_attempts: 20,
      unique: [
        period: 300,
        keys: [:request_id],
        states: [:available, :scheduled, :executing, :retryable]
      ]
    )
    |> Oban.insert()
  end

  def allocate(operation_id) when is_integer(operation_id) do
    operation = load_operation!(operation_id)

    cond do
      terminal?(operation) ->
        {:ok, operation}

      operation.status in ["reconciliation_required", "needs_attention"] ->
        {:ok, operation}

      legacy_shipper_allocation?(operation) ->
        ThamaniDawa.Manufacturing.Operations.allocate_legacy_shipper(operation_id)

      operation.mode in ["together", "serials_only"] ->
        allocate_generation(operation)

      true ->
        {:ok, operation}
    end
  end

  def legacy_shipper_allocation?(%GenerationOperation{} = operation) do
    operation.sscc_request_payload != nil and
      operation.sscc_allocation_status in ["pending", "allocating", "needs_attention"] and
      operation.mode not in ["together"]
  end

  def legacy_shipper_allocation?(_), do: false

  defp allocate_generation(operation, depth \\ 0) do
    if depth > 200,
      do: {:ok, load_operation!(operation.id)},
      else: do_allocate_generation(operation, depth)
  end

  defp do_allocate_generation(operation, depth) do
    request = current_request!(operation)

    cond do
      is_nil(request) ->
        finalize_operation_from_requests(operation.id)

      legacy_shipper_allocation?(operation) ->
        ThamaniDawa.Manufacturing.Operations.allocate_legacy_shipper(operation.id)

      true ->
        operation
        |> allocate_generation_request(request)
        |> continue_allocation(operation, depth)
    end
  end

  defp continue_allocation({:ok, %GenerationOperation{} = op}, _operation, depth),
    do: continue_or_stop(op.id, depth)

  defp continue_allocation({:ok, %{operation: %GenerationOperation{} = op}}, _operation, depth),
    do: continue_or_stop(op.id, depth)

  defp continue_allocation({:ok, %{result: _}}, operation, depth),
    do: continue_or_stop(operation.id, depth)

  defp continue_allocation(other, _operation, _depth), do: other

  defp continue_or_stop(operation_id, depth) do
    op = load_operation!(operation_id)

    if terminal?(op) or generation_blocked?(op),
      do: {:ok, op},
      else: allocate_generation(op, depth + 1)
  end

  defp generation_blocked?(operation) do
    requests =
      Repo.all(
        from r in GenerationRequest,
          where: r.manufacturer_generation_operation_id == ^operation.id
      )

    Enum.any?(
      requests,
      &(&1.status in [
          "failed",
          "needs_attention",
          "unknown",
          "reconciling",
          "sent",
          "in_flight",
          "partial"
        ])
    )
  end

  defp allocate_generation_request(operation, request) do
    case request.status do
      status when status in ["completed", "reconciled"] ->
        finalize_operation_from_requests(operation.id)

      status when status in ["failed", "needs_attention"] ->
        fail_operation_from_request(operation, request)

      status when status in ["unknown", "reconciling", "partial"] ->
        reconcile_request(request)

      status when status in ["pending", "sent", "in_flight"] ->
        send_or_reconcile_request(request)

      _ ->
        {:ok, load_operation!(operation.id)}
    end
  end

  defp send_or_reconcile_request(request) do
    request = Repo.preload(request, generation_operation: [:product, :batch])
    op = request.generation_operation

    case acquire_batch_in_flight(request) do
      :ok ->
        with {:ok, request} <- mark_sent(request) do
          send_request(request, op)
        end

      {:error, :batch_in_flight} ->
        {:ok, load_operation!(op.id)}
    end
  end

  defp send_request(request, op) do
    token = Organizations.gs1_api_key(op.organization_id)

    opts = [
      api_token: token,
      trade_item_qty: request.serial_count,
      shipper_count: request.shipper_count
    ]

    case dispatch_request(request, token, opts) do
      {:ok, response} ->
        Organizations.invalidate_serialisation_balance(op.organization_id)
        handle_create_success(request, response)

      {:error, reason} ->
        handle_create_error(request, reason)
    end
  end

  defp dispatch_request(%{kind: kind} = request, token, opts)
       when kind in ["shipper_pack", "shipper"] do
    MemberApi.create_shipper_sscc(
      request.request_payload,
      opts
      |> create_call_opts(request, token)
      |> Keyword.put(:trade_item_qty, request.serial_count)
    )
  end

  defp dispatch_request(request, token, opts) do
    MemberApi.create_serials(request.request_payload, create_call_opts(opts, request, token))
  end

  defp create_call_opts(opts, request, token) do
    opts =
      opts
      |> Keyword.put(:api_token, token)
      |> Keyword.put(:token_site, %{site_role: "manufacturer"})

    if is_binary(request.idempotency_key),
      do: Keyword.put(opts, :idempotency_key, request.idempotency_key),
      else: opts
  end

  defp acquire_batch_in_flight(request) do
    in_flight =
      Repo.exists?(
        from r in GenerationRequest,
          where: r.manufacturer_batch_id == ^request.manufacturer_batch_id,
          where: r.id != ^request.id,
          where: r.status in ["sent", "in_flight", "reconciling", "unknown"]
      )

    if in_flight, do: {:error, :batch_in_flight}, else: :ok
  end

  defp mark_sent(request) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    attempt = (request.attempt_count || 0) + 1
    local_count = local_serial_count(request.manufacturer_batch_id)

    result =
      Repo.transaction(fn ->
        req =
          request
          |> Ecto.Changeset.change(
            status: "in_flight",
            sent_at: request.sent_at || now,
            last_attempted_at: now,
            attempt_count: attempt,
            local_serial_count_at_send: local_count,
            error_message: nil,
            error_reason: nil
          )
          |> Repo.update!()

        op =
          GenerationOperation
          |> Repo.get!(req.manufacturer_generation_operation_id)
          |> Ecto.Changeset.change(
            status: "allocating",
            serial_allocation_status: "allocating",
            request_status: "in_flight",
            last_error: nil,
            last_error_reason: nil
          )
          |> Repo.update!()

        if req.kind == "together" and op.sscc_allocation_status == "pending" do
          op |> Ecto.Changeset.change(sscc_allocation_status: "allocating") |> Repo.update!()
        end

        touch_batch_status!(op.manufacturer_batch_id, "allocating")
        req
      end)

    case result do
      {:ok, req} -> {:ok, Repo.preload(req, generation_operation: [:product, :batch])}
      error -> error
    end
  end

  defp validate_create_response(op, request, response, serials) do
    with :ok <- validate_serial_response(request, serials),
         :ok <- validate_serials_unused(op, serials) do
      validate_shipper_response(op, request, response, serials)
    end
  end

  defp validate_serials_unused(op, serials) do
    taken =
      Repo.all(
        from s in Serial,
          where:
            s.manufacturer_product_id == ^op.manufacturer_product_id and s.serial in ^serials and
              s.manufacturer_batch_id != ^op.manufacturer_batch_id,
          order_by: s.serial,
          limit: 10,
          select: s.serial
      )

    case taken do
      [] ->
        :ok

      _ ->
        {:error,
         {:invalid_response,
          "GS1 returned serials already used by another lot of this product: " <>
            Enum.join(taken, ", ") <> "."}}
    end
  end

  defp validate_serial_response(request, serials) do
    cond do
      serials == [] ->
        {:error, {:invalid_response, "GS1 returned no serials for this request."}}

      length(serials) != (request.serial_count || 0) ->
        {:error,
         {:invalid_response, "GS1 returned a different number of serials than requested."}}

      length(Enum.uniq(serials)) != length(serials) ->
        {:error, {:invalid_response, "GS1 returned duplicate serials for this request."}}

      true ->
        :ok
    end
  end

  defp validate_shipper_response(op, request, response, serials) do
    shippers = Map.get(response, "shippers") || Map.get(response, "shipper_ssccs") || []

    cond do
      not combined_request?(op, request) ->
        :ok

      shippers == [] ->
        {:error, {:invalid_response, "GS1 did not return the shipper labels for this request."}}

      length(shippers) != expected_shipper_count(op, request) ->
        {:error,
         {:invalid_response, "GS1 returned a different number of shipper labels than requested."}}

      true ->
        validate_together_shippers(
          shippers,
          serials,
          request.units_per_shipper || op.shipper_quantity
        )
    end
  end

  defp combined_request?(op, request),
    do: request.kind == "together" and op.create_shippers and combined_shipper_creation?()

  defp expected_shipper_count(op, request), do: request.shipper_count || op.sscc_quantity || 0

  defp validate_together_shippers(shippers, serials, units_per_shipper) do
    codes = Enum.map(shippers, &shipper_code/1)
    serial_set = MapSet.new(serials)

    with :ok <- validate_shipper_codes(codes),
         {:ok, primary_lists} <- extract_primary_lists(shippers, serial_set, units_per_shipper) do
      validate_primary_lists(primary_lists, serial_set, units_per_shipper)
    end
  end

  defp validate_shipper_codes(codes) do
    cond do
      Enum.any?(codes, &is_nil/1) ->
        {:error, {:invalid_response, "GS1 returned a shipper without an SSCC."}}

      Enum.any?(codes, &(not ThamaniDawa.GS1.Sscc.valid?(&1))) ->
        {:error, {:invalid_response, "GS1 returned an invalid shipper SSCC."}}

      length(Enum.uniq(codes)) != length(codes) ->
        {:error, {:invalid_response, "GS1 returned duplicate shipper SSCCs."}}

      Enum.any?(codes, &sscc_exists?/1) ->
        {:error, {:invalid_response, "GS1 returned a shipper SSCC that already exists."}}

      true ->
        :ok
    end
  end

  defp extract_primary_lists(shippers, _serial_set, _units_per_shipper) do
    lists =
      Enum.map(shippers, fn shipper ->
        case Map.get(shipper, "primary_serials") || Map.get(shipper, "serials") do
          list when is_list(list) -> Enum.map(list, &to_string/1)
          _ -> nil
        end
      end)

    if Enum.any?(lists, &is_nil/1) do
      {:error,
       {:invalid_response, "GS1 returned shipper labels without primary serial contents."}}
    else
      {:ok, lists}
    end
  end

  defp validate_primary_lists(primary_lists, serial_set, units_per_shipper) do
    all = List.flatten(primary_lists)

    cond do
      Enum.any?(primary_lists, fn l -> length(l) != units_per_shipper end) ->
        {:error,
         {:invalid_response, "A shipper label did not contain the expected number of serials."}}

      length(Enum.uniq(all)) != length(all) ->
        {:error, {:invalid_response, "A serial appeared in more than one shipper label."}}

      not Enum.all?(all, &MapSet.member?(serial_set, &1)) ->
        {:error,
         {:invalid_response, "A shipper label contained a serial not in this GS1 response."}}

      MapSet.size(serial_set) != length(all) ->
        {:error,
         {:invalid_response, "GS1 shipper labels did not cover all serials in this response."}}

      true ->
        :ok
    end
  end

  defp sscc_exists?(code) do
    Repo.exists?(from s in ShipperSscc, where: s.code == ^code)
  end

  defp handle_create_success(request, response) do
    request = Repo.preload(request, generation_operation: [:product, :batch])
    op = request.generation_operation

    case request.kind do
      kind when kind in ["shipper_pack", "shipper"] ->
        handle_shipper_pack_success(request, op, response)

      _ ->
        with {:ok, serials} <- extract_serials(response),
             :ok <- validate_create_response(op, request, response, serials),
             {:ok, updated_request} <- persist_success(request, response, serials) do
          broadcast(
            updated_request.manufacturer_product_id,
            updated_request.manufacturer_generation_operation_id
          )

          finalize_operation_from_requests(updated_request.manufacturer_generation_operation_id)
        else
          {:error, {:invalid_response, message}} ->
            mark_request_needs_attention(request, message)

          {:error, reason} ->
            mark_request_unknown(
              request,
              "GS1 response could not be verified: #{inspect(reason)}"
            )
        end
    end
  end

  defp handle_shipper_pack_success(request, op, response) do
    code = shipper_code(response) || shipper_code(response["data"] || %{})
    serials = request.request_payload["serials"] || []

    case shipper_code_problem(code, request) do
      nil ->
        now = DateTime.utc_now() |> DateTime.truncate(:second)
        batch = Repo.get!(Batch, op.manufacturer_batch_id)
        persist_shipper!(op, batch, code, serials, request.shipper_index || 1, now, response)
        mark_request_reconciled!(request, %{sscc: code, serials: length(serials)})
        update_counts!(op.id, batch.id)
        broadcast(op.manufacturer_product_id, op.id)
        finalize_operation_from_requests(op.id)

      message ->
        mark_request_needs_attention(request, message)
    end
  end

  defp shipper_code_problem(code, request) do
    cond do
      is_nil(code) or not ThamaniDawa.GS1.Sscc.valid?(code) ->
        "GS1 returned an invalid shipper SSCC."

      sscc_exists?(code) and not shipper_matches_request?(code, request) ->
        "GS1 returned a shipper SSCC that already exists."

      true ->
        nil
    end
  end

  defp shipper_matches_request?(code, request) do
    case Repo.get_by(ShipperSscc, code: code) do
      nil -> false
      shipper -> shipper.manufacturer_batch_id == request.manufacturer_batch_id
    end
  end

  defp handle_create_error(request, reason) do
    if create_unknown?(reason) do
      mark_request_unknown(request, unknown_message(reason))
    else
      mark_request_failed(request, rejected_message(reason), reason_code(reason))
    end
  end

  defp persist_success(request, response, serials) do
    Repo.transaction(fn ->
      request = Repo.get!(GenerationRequest, request.id)

      if request.status == "completed",
        do: request,
        else: do_persist_success(request, response, serials)
    end)
  end

  defp do_persist_success(request, response, serials) do
    op =
      GenerationOperation
      |> Repo.get!(request.manufacturer_generation_operation_id)
      |> Repo.preload([:batch, :product])

    persist_serials!(op, serials)
    ssccs = persist_together_shippers!(op, op.batch, response, serials)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    request =
      request
      |> Ecto.Changeset.change(
        status: "completed",
        response_payload: response,
        allocated_serials: serials,
        allocated_ssccs: ssccs,
        completed_at: now,
        error_message: nil,
        error_reason: nil
      )
      |> Repo.update!()

    update_counts!(op.id, op.batch.id)
    request
  end

  defp persist_serials!(operation, serials) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    serials
    |> Enum.chunk_every(@insert_chunk_size)
    |> Enum.each(fn chunk ->
      rows =
        Enum.map(chunk, fn serial ->
          %{
            organization_id: operation.organization_id,
            manufacturer_product_id: operation.manufacturer_product_id,
            manufacturer_batch_id: operation.manufacturer_batch_id,
            serial: serial,
            status: "available",
            inserted_at: now,
            updated_at: now
          }
        end)

      {inserted, _} =
        Repo.insert_all(Serial, rows,
          on_conflict: :nothing,
          conflict_target: [:manufacturer_product_id, :serial]
        )

      if inserted > 0 do
        from(b in Batch, where: b.id == ^operation.manufacturer_batch_id)
        |> Repo.update_all(inc: [issued_count: inserted, serials_generated_count: inserted])
      end
    end)

    update_counts!(operation.id, operation.manufacturer_batch_id)
  end

  defp persist_together_shippers!(operation, batch, response, serials) do
    shippers = Map.get(response, "shippers") || Map.get(response, "shipper_ssccs") || []

    cond do
      operation.mode != "together" or not operation.create_shippers ->
        []

      shippers == [] ->
        []

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        mapping =
          together_shipper_mapping!(
            shippers,
            serials,
            operation.shipper_quantity || batch.packs_per_shipper
          )

        mapping
        |> Enum.with_index(1)
        |> Enum.map(fn {{code, packed_serials}, index} ->
          persist_shipper!(operation, batch, code, packed_serials, index, now, %{})
          code
        end)
    end
  end

  defp together_shipper_mapping!(shippers, serials, units_per_shipper) do
    Enum.map(shippers, fn shipper ->
      code = shipper_code(shipper)
      packed = shipper_primary_serials(shipper, serials, units_per_shipper)
      {code, packed}
    end)
  end

  defp shipper_primary_serials(shipper, serials, units_per_shipper) when is_map(shipper) do
    case Map.get(shipper, "primary_serials") || Map.get(shipper, "serials") do
      list when is_list(list) and list != [] -> Enum.map(list, &to_string/1)
      _ -> Enum.take(serials, units_per_shipper)
    end
  end

  defp shipper_primary_serials(_shipper, serials, units_per_shipper),
    do: Enum.take(serials, units_per_shipper)

  defp shipper_code(%{"sscc" => code}) when is_binary(code), do: code
  defp shipper_code(%{"code" => code}) when is_binary(code), do: code
  defp shipper_code(%{"shipper_sscc" => code}) when is_binary(code), do: code
  defp shipper_code(code) when is_binary(code), do: code
  defp shipper_code(_), do: nil

  defp persist_shipper!(_operation, _batch, nil, _serials, _index, _now, _raw), do: nil

  defp persist_shipper!(operation, batch, code, serials, index, now, _raw) do
    existing = Repo.get_by(ShipperSscc, code: code)

    cond do
      existing && existing.organization_id != operation.organization_id ->
        raise "shipper SSCC belongs to another organization"

      existing ->
        link_existing_shipper!(existing, operation, batch, serials, index, now)
        existing.code

      true ->
        shipper =
          %ShipperSscc{organization_id: operation.organization_id}
          |> ShipperSscc.changeset(%{
            code: code,
            manufacturer_batch_id: batch.id,
            gtin: operation.product.gtin,
            batch: batch.batch_no,
            production_date: batch.production_date,
            expiry_date: batch.expiry_date,
            count_of_trade_items: length(serials),
            packed_serials: serials,
            from_gln: batch.from_gln,
            from_company_name: batch.from_company_name,
            from_address: batch.from_address,
            to_gln: batch.to_gln,
            to_company_name: batch.to_company_name,
            to_address: batch.to_address,
            to_city: batch.to_city,
            to_country: batch.to_country,
            to_contact_name: batch.to_contact_name,
            to_contact_phone: batch.to_contact_phone,
            order_number: batch.order_number,
            status: "awaiting_packing",
            allocated_at: now,
            label_prepared_at: now,
            verified_at: now,
            trackiq_status: "pending",
            generation_operation_id: operation.id,
            shipper_index: index
          })
          |> Repo.insert!(
            on_conflict: :nothing,
            conflict_target: :code,
            returning: true
          )

        shipper = if shipper.id, do: shipper, else: Repo.get_by!(ShipperSscc, code: code)
        link_existing_shipper!(shipper, operation, batch, serials, index, now)
        shipper.code
    end
  end

  defp link_existing_shipper!(shipper, operation, batch, serials, index, now) do
    shipper
    |> Ecto.Changeset.change(%{
      manufacturer_batch_id: batch.id,
      generation_operation_id: shipper.generation_operation_id || operation.id,
      shipper_index: shipper.shipper_index || index,
      status:
        if(shipper.status in [nil, "available"], do: "awaiting_packing", else: shipper.status),
      packed_serials:
        if(shipper.packed_serials in [nil, []], do: serials, else: shipper.packed_serials)
    })
    |> Repo.update!()

    %SsccBatch{}
    |> SsccBatch.changeset(%{
      manufacturer_shipper_sscc_id: shipper.id,
      manufacturer_batch_id: batch.id
    })
    |> Repo.insert(
      on_conflict: :nothing,
      conflict_target: [:manufacturer_shipper_sscc_id, :manufacturer_batch_id]
    )

    link_shipper_serials(operation.organization_id, batch.id, shipper.id, serials, now)

    :ok
  end

  defp link_shipper_serials(_org_id, _batch_id, _shipper_id, [], _now), do: 0

  defp link_shipper_serials(org_id, batch_id, shipper_id, serials, now) do
    {linked, _} =
      from(s in Serial,
        where:
          s.organization_id == ^org_id and s.manufacturer_batch_id == ^batch_id and
            s.serial in ^serials and is_nil(s.manufacturer_shipper_sscc_id)
      )
      |> Repo.update_all(set: [manufacturer_shipper_sscc_id: shipper_id, updated_at: now])

    if linked > 0,
      do: Repo.update_all(from(b in Batch, where: b.id == ^batch_id), inc: [packed_count: linked])

    linked
  end

  defp update_counts!(operation_id, batch_id) do
    serials =
      Repo.aggregate(from(s in Serial, where: s.manufacturer_batch_id == ^batch_id), :count)

    shippers =
      Repo.aggregate(
        from(s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where: sb.manufacturer_batch_id == ^batch_id
        ),
        :count
      )

    op_shippers =
      Repo.aggregate(
        from(s in ShipperSscc, where: s.generation_operation_id == ^operation_id),
        :count
      )

    from(b in Batch, where: b.id == ^batch_id)
    |> Repo.update_all(
      set: [serials_generated_count: serials, shippers_generated_count: shippers]
    )

    from(o in GenerationOperation, where: o.id == ^operation_id)
    |> Repo.update_all(
      set: [serials_confirmed_count: serials, shippers_confirmed_count: op_shippers]
    )
  end

  defp finalize_operation_from_requests(operation_id) do
    requests =
      Repo.all(
        from r in GenerationRequest,
          where: r.manufacturer_generation_operation_id == ^operation_id
      )

    resume_after_recovery!(operation_id, requests)
    operation = load_operation!(operation_id)

    cond do
      requests == [] ->
        {:ok, operation}

      Enum.any?(requests, &(&1.status in ["failed", "needs_attention"])) ->
        {:ok, operation}

      Enum.any?(
        requests,
        &(&1.status in ["pending", "sent", "in_flight", "unknown", "reconciling", "partial"])
      ) ->
        {:ok, operation}

      Enum.all?(requests, &(&1.status in ["completed", "reconciled"])) ->
        do_finalize_operation(operation_id)

      true ->
        {:ok, operation}
    end
  end

  defp do_finalize_operation(operation_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    result =
      Repo.transaction(fn ->
        op = Repo.get!(GenerationOperation, operation_id)
        batch = Repo.get!(Batch, op.manufacturer_batch_id)
        update_counts!(op.id, batch.id)
        op = Repo.get!(GenerationOperation, operation_id)

        cond do
          generation_complete?(op) ->
            op = complete_generation!(op, batch, now)

            ThamaniDawa.Notifications.event(op.organization_id, "serials_created", %{
              "batch_id" => batch.id
            })

            op

          shippers_still_needed?(op) ->
            create_shipper_pack_requests!(op, loose_serials_for(op))
            op

          true ->
            op |> Ecto.Changeset.change(request_status: "completed") |> Repo.update!()
        end
      end)

    case result do
      {:ok, op} ->
        if op.status == "completed", do: ThamaniDawa.Manufacturing.commission_after_generation(op)
        broadcast(op.manufacturer_product_id, op.id)
        {:ok, load_operation!(op.id)}

      error ->
        error
    end
  end

  defp resume_after_recovery!(operation_id, requests) do
    unresolved? =
      Enum.any?(
        requests,
        &(&1.status in ["unknown", "reconciling", "partial", "needs_attention", "failed"])
      )

    op = Repo.get!(GenerationOperation, operation_id)

    if op.status == "needs_attention" and requests != [] and not unresolved? do
      op
      |> Ecto.Changeset.change(
        status: "allocating",
        serial_allocation_status:
          if(op.serial_allocation_status == "completed", do: "completed", else: "allocating"),
        sscc_allocation_status:
          if(op.create_shippers and op.sscc_allocation_status != "completed",
            do: "allocating",
            else: op.sscc_allocation_status
          ),
        reconciliation_note: nil,
        last_error: nil,
        last_error_reason: nil
      )
      |> Repo.update!()
    end

    :ok
  end

  defp broadcast_request_result({:ok, req}) do
    broadcast(req.manufacturer_product_id, req.manufacturer_generation_operation_id)
    {:ok, load_operation!(req.manufacturer_generation_operation_id)}
  end

  defp broadcast_request_result(error), do: error

  defp shippers_still_needed?(op) do
    op.create_shippers and serials_confirmed?(op) and not shippers_confirmed?(op) and
      not shipper_requests_exist?(op)
  end

  defp serials_confirmed?(op), do: (op.serials_confirmed_count || 0) >= (op.serial_quantity || 0)

  defp shippers_confirmed?(op),
    do: (op.shippers_confirmed_count || 0) >= (op.sscc_quantity || 0)

  defp shipper_requests_exist?(op) do
    Repo.exists?(
      from r in GenerationRequest,
        where:
          r.manufacturer_generation_operation_id == ^op.id and
            r.kind in ["shipper_pack", "shipper"]
    )
  end

  defp loose_serials_for(op) do
    Repo.all(
      from s in Serial,
        where:
          s.organization_id == ^op.organization_id and
            s.manufacturer_batch_id == ^op.manufacturer_batch_id and
            is_nil(s.manufacturer_shipper_sscc_id) and s.inserted_at >= ^op.inserted_at,
        order_by: [asc: s.id],
        select: s.serial
    )
  end

  defp generation_complete?(op) do
    serials_ok = (op.serials_confirmed_count || 0) >= (op.serial_quantity || 0)

    shippers_ok =
      not op.create_shippers or (op.shippers_confirmed_count || 0) >= (op.sscc_quantity || 0)

    serials_ok and shippers_ok
  end

  defp complete_generation!(op, batch, now) do
    op =
      op
      |> Ecto.Changeset.change(
        status: "completed",
        serial_allocation_status: "completed",
        sscc_allocation_status: if(op.create_shippers, do: "completed", else: "not_required"),
        request_status: "completed",
        completed_at: now,
        reconciled_at: op.reconciled_at || now,
        reconciliation_note: nil,
        last_error: nil,
        last_error_reason: nil
      )
      |> Repo.update!()

    batch_status = if(op.create_shippers, do: "completed", else: "prepared")

    batch
    |> Ecto.Changeset.change(
      status: batch_status,
      completed_at: if(batch_status == "completed", do: now, else: batch.completed_at)
    )
    |> Repo.update!()

    op
  end

  defp mark_request_needs_attention(request, message) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    result =
      Repo.transaction(fn ->
        req = Repo.get!(GenerationRequest, request.id)

        req =
          req
          |> Ecto.Changeset.change(
            status: "needs_attention",
            error_message: truncate(message),
            error_reason: "needs_attention",
            last_attempted_at: now
          )
          |> Repo.update!()

        op = Repo.get!(GenerationOperation, req.manufacturer_generation_operation_id)

        op
        |> Ecto.Changeset.change(
          status: "needs_attention",
          serial_allocation_status:
            if(
              req.kind in ["serials_only", "serials", "together"] and
                op.serial_allocation_status != "completed",
              do: "needs_attention",
              else: op.serial_allocation_status
            ),
          sscc_allocation_status:
            if(op.create_shippers and op.sscc_allocation_status != "completed",
              do: "needs_attention",
              else: op.sscc_allocation_status
            ),
          request_status: "needs_attention",
          reconciliation_note: truncate(message),
          last_error: truncate(message),
          last_error_reason: "needs_attention"
        )
        |> Repo.update!()

        req
      end)

    broadcast_request_result(result)
  end

  defp mark_request_unknown(request, message) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    result =
      Repo.transaction(fn ->
        req = Repo.get!(GenerationRequest, request.id)

        req =
          req
          |> Ecto.Changeset.change(
            status: "unknown",
            error_message: truncate(message),
            error_reason: "create_unknown",
            last_attempted_at: now
          )
          |> Repo.update!()

        op = Repo.get!(GenerationOperation, req.manufacturer_generation_operation_id)

        op
        |> Ecto.Changeset.change(
          status: "needs_attention",
          serial_allocation_status:
            if(op.serial_allocation_status != "completed",
              do: "needs_attention",
              else: "completed"
            ),
          sscc_allocation_status:
            if(op.create_shippers and op.sscc_allocation_status != "completed",
              do: "needs_attention",
              else: op.sscc_allocation_status
            ),
          request_status: "unknown",
          reconciliation_note: truncate(message),
          last_error: truncate(message),
          last_error_reason: "create_unknown"
        )
        |> Repo.update!()

        touch_batch_status!(op.manufacturer_batch_id, "allocating")
        req
      end)

    case result do
      {:ok, req} ->
        broadcast(req.manufacturer_product_id, req.manufacturer_generation_operation_id)
        enqueue_reconcile(req.id)
        {:ok, load_operation!(req.manufacturer_generation_operation_id)}

      error ->
        error
    end
  end

  defp mark_request_failed(request, message, reason) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    result =
      Repo.transaction(fn ->
        req = Repo.get!(GenerationRequest, request.id)

        req =
          req
          |> Ecto.Changeset.change(
            status: "failed",
            error_message: truncate(message),
            error_reason: reason,
            last_attempted_at: now
          )
          |> Repo.update!()

        op = Repo.get!(GenerationOperation, req.manufacturer_generation_operation_id)

        op_changes = [
          status: "failed",
          serial_allocation_status: "failed",
          sscc_allocation_status:
            if(op.create_shippers and op.sscc_allocation_status != "completed",
              do: "failed",
              else: op.sscc_allocation_status
            ),
          request_status: "failed",
          reconciliation_note: truncate(message),
          last_error: truncate(message),
          last_error_reason: reason
        ]

        op |> Ecto.Changeset.change(op_changes) |> Repo.update!()

        req
      end)

    broadcast_request_result(result)
  end

  def reconcile_operation(operation_id) when is_integer(operation_id) do
    operation = load_operation!(operation_id)
    request = current_request!(operation)

    cond do
      is_nil(request) ->
        {:ok, %{result: :not_required, operation: operation}}

      request.kind in ["serials", "serials_only", "together"] ->
        case reconcile_request(request) do
          {:ok, %{result: result, operation: op}} -> {:ok, %{result: result, operation: op}}
          {:ok, op} -> {:ok, %{result: :recovered, operation: op}}
          {:error, _} = error -> error
        end

      true ->
        {:ok, %{result: :not_supported, operation: operation}}
    end
  end

  def reconcile_request_by_id(request_id) when is_integer(request_id) do
    case Repo.get(GenerationRequest, request_id) do
      nil -> {:error, :not_found}
      request -> reconcile_request(request)
    end
  end

  def reconcile_request(%GenerationRequest{} = request) do
    request = Repo.preload(request, generation_operation: [:product, :batch])
    op = request.generation_operation
    token = Organizations.gs1_api_key(op.organization_id)
    reconcile_request_by_lookup(request, op, token)
  end

  defp reconcile_request_by_lookup(request, op, token) do
    case remote_serials(op.product.gtin, op.batch.batch_no, token) do
      {:ok, remote_serials} -> reconcile_from_remote(request, op, remote_serials)
      {:error, _reason} -> {:error, :reconciliation_unavailable}
    end
  end

  defp reconcile_from_remote(request, op, remote_serials) do
    local = local_serials(op.manufacturer_batch_id)
    local_set = MapSet.new(local)
    remote_set = MapSet.new(remote_serials)
    new_remote = remote_set |> MapSet.difference(local_set) |> Enum.sort()
    snapshot = request.local_serial_count_at_send || 0
    expected = request.serial_count || 0

    cond do
      request.kind in ["serials_only", "serials", "together"] ->
        reconcile_serial_request(
          request,
          op,
          remote_serials,
          local,
          new_remote,
          snapshot,
          expected
        )

      request.kind in ["shipper_pack", "shipper"] ->
        reconcile_shipper_pack_request(request, op)

      true ->
        {:ok, %{result: :not_supported, operation: load_operation!(op.id)}}
    end
  end

  defp reconcile_serial_request(
         request,
         op,
         remote_serials,
         local,
         new_remote,
         snapshot,
         expected
       ) do
    remote_serials
    |> classify_serial_reconciliation(local, new_remote, snapshot, expected)
    |> apply_serial_reconciliation(request, op, remote_serials, new_remote, expected)
  end

  defp classify_serial_reconciliation(remote_serials, local, new_remote, snapshot, expected) do
    found = length(new_remote)

    cond do
      new_remote == [] and length(remote_serials) <= snapshot -> :nothing_created
      new_remote == [] -> already_imported_or_unclear(remote_serials, local, expected)
      found == expected -> :all_created
      found < expected -> :partly_created
      true -> :too_many
    end
  end

  defp already_imported_or_unclear(remote_serials, local, expected) do
    local_set = MapSet.new(local)

    if length(remote_serials) == expected and
         Enum.all?(remote_serials, &MapSet.member?(local_set, &1)),
       do: :already_imported,
       else: :unclear
  end

  defp apply_serial_reconciliation(:nothing_created, request, _op, _remote, _new, _expected),
    do: rearm_or_attention(request)

  defp apply_serial_reconciliation(
         :already_imported,
         request,
         op,
         remote_serials,
         _new,
         _expected
       ) do
    mark_request_reconciled!(request, %{remote_serials: length(remote_serials), imported: 0})
    maybe_create_together_shippers_after_reconcile(request, op, remote_serials)
    finalize_operation_from_requests(op.id)
    {:ok, %{result: :recovered, operation: load_operation!(op.id)}}
  end

  defp apply_serial_reconciliation(
         :all_created,
         request,
         op,
         remote_serials,
         new_remote,
         _expected
       ) do
    persist_reconciled_serials!(op, request, new_remote)

    mark_request_reconciled!(request, %{
      remote_serials: length(remote_serials),
      imported: length(new_remote)
    })

    maybe_create_together_shippers_after_reconcile(request, op, new_remote)
    finalize_operation_from_requests(op.id)
    {:ok, %{result: :recovered, operation: load_operation!(op.id)}}
  end

  defp apply_serial_reconciliation(
         :partly_created,
         request,
         op,
         remote_serials,
         new_remote,
         expected
       ) do
    persist_reconciled_serials!(op, request, new_remote)

    mark_request_partial!(request, %{
      remote_serials: length(remote_serials),
      imported: length(new_remote)
    })

    create_shortfall_request!(request, expected - length(new_remote))
    finalize_operation_from_requests(op.id)
    {:ok, %{result: :partial, operation: load_operation!(op.id)}}
  end

  defp apply_serial_reconciliation(:too_many, request, _op, _remote, _new, _expected) do
    mark_request_needs_attention(
      request,
      "More serials appeared in GS1 than this request created. No serials were imported; manual review is required."
    )
  end

  defp apply_serial_reconciliation(:unclear, request, _op, _remote, _new, _expected) do
    mark_request_needs_attention(
      request,
      "GS1 serials could not be safely attributed to this request. Manual review is required."
    )
  end

  defp rearm_or_attention(request) do
    resends = request.resend_count || 0

    cond do
      not settled?(request) ->
        {:ok,
         %{
           result: :awaiting_gs1,
           operation: load_operation!(request.manufacturer_generation_operation_id)
         }}

      resends < max_reconciliation_resends() ->
        rearm_request!(request)

      true ->
        give_up_after_resends(request)
    end
  end

  defp settled?(%GenerationRequest{last_attempted_at: nil}), do: true

  defp settled?(%GenerationRequest{last_attempted_at: at}) do
    DateTime.diff(DateTime.utc_now(), at, :second) >= reconcile_settle_seconds()
  end

  defp give_up_after_resends(request) do
    mark_request_needs_attention(
      request,
      "GS1 still shows no serials for this batch after several tries. Manual review is required."
    )

    {:ok,
     %{
       result: :manual_review,
       operation: load_operation!(request.manufacturer_generation_operation_id)
     }}
  end

  defp persist_reconciled_serials!(op, request, serials) do
    persist_serials!(op, serials)

    from(r in GenerationRequest, where: r.id == ^request.id)
    |> Repo.update_all(
      set: [allocated_serials: Enum.uniq((request.allocated_serials || []) ++ serials)]
    )

    update_counts!(op.id, op.manufacturer_batch_id)
  end

  defp mark_request_reconciled!(request, payload) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      req = Repo.get!(GenerationRequest, request.id)

      req =
        req
        |> Ecto.Changeset.change(
          status: "reconciled",
          reconciled_at: now,
          reconciliation_payload: payload,
          error_message: nil,
          error_reason: nil
        )
        |> Repo.update!()

      op = Repo.get!(GenerationOperation, req.manufacturer_generation_operation_id)

      op
      |> Ecto.Changeset.change(
        request_status: "reconciled",
        reconciled_at: now,
        reconciliation_note: nil,
        last_error: nil,
        last_error_reason: nil
      )
      |> Repo.update!()

      req
    end)
  end

  defp rearm_request!(request) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    result =
      Repo.transaction(fn ->
        req = Repo.get!(GenerationRequest, request.id)

        req =
          req
          |> Ecto.Changeset.change(
            status: "pending",
            error_message: nil,
            error_reason: nil,
            resend_count: (req.resend_count || 0) + 1,
            last_attempted_at: now
          )
          |> Repo.update!()

        op = Repo.get!(GenerationOperation, req.manufacturer_generation_operation_id)

        op
        |> Ecto.Changeset.change(
          status: "pending",
          serial_allocation_status:
            if(op.serial_allocation_status == "completed", do: "completed", else: "pending"),
          sscc_allocation_status:
            if(op.create_shippers and op.sscc_allocation_status != "completed",
              do: "pending",
              else: op.sscc_allocation_status
            ),
          request_status: "pending",
          reconciliation_note: nil,
          last_error: nil,
          last_error_reason: nil
        )
        |> Repo.update!()

        req
      end)

    case result do
      {:ok, req} ->
        broadcast(req.manufacturer_product_id, req.manufacturer_generation_operation_id)
        enqueue(req.manufacturer_generation_operation_id)

        {:ok,
         %{
           result: :retry_scheduled,
           operation: load_operation!(req.manufacturer_generation_operation_id)
         }}

      error ->
        error
    end
  end

  def sweep_stuck_requests do
    threshold = DateTime.utc_now() |> DateTime.add(-stuck_request_minutes(), :minute)

    stuck_ids =
      Repo.all(
        from r in GenerationRequest,
          where: r.status in ["sent", "in_flight", "reconciling"],
          where: r.updated_at < ^threshold,
          select: r.id
      )

    Enum.each(stuck_ids, fn id ->
      case Repo.get(GenerationRequest, id) do
        nil -> :ok
        req -> mark_request_unknown(req, "Generation request timed out and needs reconciliation.")
      end
    end)

    :ok
  end

  defp remote_serials(gtin, batch_no, token) do
    case MemberApi.batch_serials(gtin, batch_no, api_token: token) do
      {:ok, rows} ->
        serials =
          rows
          |> Enum.map(& &1["serial"])
          |> Enum.reject(&is_nil/1)
          |> Enum.uniq()

        {:ok, serials}

      error ->
        error
    end
  end

  defp local_serial_count(batch_id) do
    Repo.aggregate(from(s in Serial, where: s.manufacturer_batch_id == ^batch_id), :count) || 0
  end

  defp local_serials(batch_id) do
    Repo.all(from s in Serial, where: s.manufacturer_batch_id == ^batch_id, select: s.serial)
  end

  defp mark_request_partial!(request, payload) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      req = Repo.get!(GenerationRequest, request.id)

      req
      |> Ecto.Changeset.change(
        status: "partial",
        reconciled_at: now,
        reconciliation_payload: payload,
        error_message: "Only part of this request was confirmed in GS1.",
        error_reason: "partial"
      )
      |> Repo.update!()

      op = Repo.get!(GenerationOperation, req.manufacturer_generation_operation_id)

      op
      |> Ecto.Changeset.change(
        status: "allocating",
        serial_allocation_status: "allocating",
        request_status: "partial",
        last_error: "Only part of this request was confirmed in GS1.",
        last_error_reason: "partial"
      )
      |> Repo.update!()

      req
    end)
  end

  defp create_shortfall_request!(request, missing_count) when missing_count > 0 do
    op =
      GenerationOperation
      |> Repo.get!(request.manufacturer_generation_operation_id)
      |> Repo.preload([:batch, :product])

    existing =
      Repo.aggregate(
        from(r in GenerationRequest, where: r.manufacturer_generation_operation_id == ^op.id),
        :count
      )

    chunk_index = (request.chunk_index || 0) + existing + 1
    kind = request.kind

    attrs = %{
      organization_id: op.organization_id,
      manufacturer_generation_operation_id: op.id,
      manufacturer_batch_id: op.manufacturer_batch_id,
      manufacturer_product_id: op.manufacturer_product_id,
      kind: kind,
      status: "pending",
      request_key:
        request_key(op, kind, chunk_index) <> ":shortfall:" <> Integer.to_string(request.id),
      idempotency_key:
        request_key(op, kind, chunk_index) <> ":shortfall:" <> Integer.to_string(request.id),
      chunk_index: chunk_index,
      serial_count: missing_count,
      shipper_count: 0,
      units_per_shipper: op.shipper_quantity,
      request_payload: serial_chunk_payload(op.batch, op.product, missing_count, false)
    }

    insert_request!(attrs)
    enqueue(op.id)
  end

  defp create_shortfall_request!(_request, _missing_count), do: :ok

  defp maybe_create_together_shippers_after_reconcile(request, op, serials) do
    if request.kind == "together" and op.create_shippers and not combined_shipper_creation?() do
      create_shipper_pack_requests!(op, serials)
    end

    :ok
  end

  defp create_shipper_pack_requests!(op, serials) do
    batch = Batch |> Repo.get!(op.manufacturer_batch_id) |> Repo.preload(:product)
    per = op.shipper_quantity || batch.packs_per_shipper

    first_index =
      Repo.aggregate(
        from(s in ShipperSscc, where: s.generation_operation_id == ^op.id),
        :count
      ) + 1

    serials
    |> Enum.chunk_every(per)
    |> Enum.with_index(first_index)
    |> Enum.each(fn {chunk, idx} ->
      request_key = "genop:#{op.operation_key}:shipper_pack:#{idx}:#{:erlang.phash2(chunk)}"

      attrs = %{
        organization_id: op.organization_id,
        manufacturer_generation_operation_id: op.id,
        manufacturer_batch_id: batch.id,
        manufacturer_product_id: op.manufacturer_product_id,
        kind: "shipper_pack",
        status: "pending",
        request_key: request_key,
        idempotency_key: request_key,
        chunk_index: 10_000 + idx,
        shipper_index: idx,
        serial_count: length(chunk),
        shipper_count: 1,
        units_per_shipper: per,
        request_payload: %{
          "barcode" => batch.product.gtin,
          "material_description" => batch.product.name,
          "serials" => chunk,
          "from" => %{"gln" => batch.from_gln},
          "to" => ThamaniDawa.Manufacturing.Destination.gs1_to(batch),
          "order_number" => batch.order_number
        }
      }

      insert_request!(attrs)
    end)

    enqueue(op.id)
  end

  defp reconcile_shipper_pack_request(request, op) do
    serials = request.request_payload["serials"] || []

    packed =
      Repo.all(
        from s in Serial,
          where:
            s.organization_id == ^op.organization_id and
              s.manufacturer_batch_id == ^op.manufacturer_batch_id and s.serial in ^serials and
              not is_nil(s.manufacturer_shipper_sscc_id),
          select: {s.serial, s.manufacturer_shipper_sscc_id}
      )

    if length(packed) == length(serials) and serials != [] do
      ssccs =
        packed
        |> Enum.map(fn {_serial, id} -> id end)
        |> Enum.uniq()
        |> Enum.map(&Repo.get(ShipperSscc, &1))
        |> Enum.reject(&is_nil/1)
        |> Enum.map(& &1.code)

      mark_request_reconciled!(request, %{packed_serials: length(packed), ssccs: ssccs})
      finalize_operation_from_requests(op.id)
      {:ok, %{result: :recovered, operation: load_operation!(op.id)}}
    else
      reconcile_shipper_pack_remotely(request, op, serials)
    end
  end

  defp reconcile_shipper_pack_remotely(request, op, serials) do
    token = Organizations.gs1_api_key(op.organization_id)

    case MemberApi.batch_serials(op.product.gtin, op.batch.batch_no, api_token: token) do
      {:ok, results} ->
        results
        |> remote_shipper_ssccs(serials)
        |> apply_remote_shipper_state(request, op, serials)

      {:error, _reason} ->
        {:error, :reconciliation_unavailable}
    end
  end

  defp remote_shipper_ssccs(results, serials) do
    wanted = MapSet.new(serials)
    reported? = Enum.any?(results, &Map.has_key?(&1, "sscc"))

    ssccs =
      results
      |> Enum.filter(&MapSet.member?(wanted, &1["serial"]))
      |> Enum.map(& &1["sscc"])

    {reported?, ssccs}
  end

  defp apply_remote_shipper_state({true, ssccs}, request, op, serials) do
    distinct = ssccs |> Enum.reject(&is_nil/1) |> Enum.uniq()

    cond do
      length(ssccs) == length(serials) and length(distinct) == 1 and
          Enum.all?(ssccs, &(&1 == hd(distinct))) ->
        handle_shipper_pack_success(request, op, %{
          "sscc" => hd(distinct),
          "primary_serials" => serials
        })

      length(ssccs) == length(serials) and distinct == [] ->
        rearm_shipper_pack(request)

      true ->
        mark_request_needs_attention(
          request,
          "GS1 reports some of these serials packed in other shippers. Manual review is required."
        )
    end
  end

  defp apply_remote_shipper_state({false, _ssccs}, request, _op, _serials),
    do: rearm_shipper_pack(request)

  defp rearm_shipper_pack(request) do
    if (request.resend_count || 0) < max_reconciliation_resends(),
      do: rearm_request!(request),
      else:
        mark_request_needs_attention(
          request,
          "Shipper creation outcome is unknown and could not be reconciled safely."
        )
  end

  defp fail_operation_from_request(operation, request) do
    broadcast(operation.manufacturer_product_id, operation.id)
    {:error, request.error_message || "Generation failed"}
  end

  defp current_request!(operation) do
    statuses = [
      "pending",
      "sent",
      "in_flight",
      "unknown",
      "reconciling",
      "partial",
      "needs_attention",
      "failed"
    ]

    Repo.one(
      from r in GenerationRequest,
        where: r.manufacturer_generation_operation_id == ^operation.id,
        where: r.status in ^statuses,
        order_by: [
          asc:
            fragment(
              "CASE WHEN ? IN ('unknown','reconciling','partial','sent','in_flight','needs_attention','failed','pending') THEN 0 ELSE 1 END",
              r.status
            ),
          asc: r.chunk_index,
          asc: r.id
        ],
        limit: 1
    ) ||
      Repo.one(
        from r in GenerationRequest,
          where: r.manufacturer_generation_operation_id == ^operation.id,
          order_by: [desc: r.chunk_index, desc: r.id],
          limit: 1
      )
  end

  defp request_payload(operation, batch, product, kind) do
    payload = %{
      "barcode" => product.gtin,
      "batch" => batch.batch_no,
      "production" => Date.to_iso8601(batch.production_date),
      "expiry" => Date.to_iso8601(batch.expiry_date),
      "trade_item_qty" => Integer.to_string(operation.serial_quantity || batch.pack_quantity),
      "create_shippers" => false
    }

    if kind == "together" and combined_shipper_creation?() do
      payload
      |> maybe_put("order_number", batch.order_number)
      |> Map.put("create_shippers", true)
      |> Map.put("shipper_qty", Integer.to_string(batch.packs_per_shipper))
      |> Map.put("from", %{"gln" => batch.from_gln})
      |> Map.put("to", ThamaniDawa.Manufacturing.Destination.gs1_to(batch))
    else
      payload
    end
  end

  defp serial_request_payload(product, batch, create_shippers) do
    request_payload(
      %{
        serial_quantity: batch.pack_quantity,
        shipper_quantity: batch.packs_per_shipper,
        operation_key: Ecto.UUID.generate()
      },
      batch,
      product,
      if(create_shippers, do: "together", else: "serials_only")
    )
  end

  defp request_key(operation, kind, chunk_index) do
    "genop:#{operation.operation_key}:#{kind}:#{chunk_index}"
  end

  defp extract_serials(%{"primary_datamatrices" => values}) when is_list(values) do
    serials =
      values
      |> Enum.map(& &1["serial"])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    if serials == [], do: {:error, :missing_serials}, else: {:ok, serials}
  end

  defp extract_serials(_), do: {:error, :missing_serials}

  defp create_unknown?(:unavailable), do: true
  defp create_unknown?(%Req.TransportError{}), do: true
  defp create_unknown?(%Mint.TransportError{}), do: true
  defp create_unknown?({:unexpected_status, status}) when status >= 500, do: true
  defp create_unknown?(_), do: false

  defp unknown_message(:unavailable),
    do:
      "We couldn't confirm whether GS1 created the serials for this batch. Check with GS1 before trying again."

  defp unknown_message(%Req.TransportError{} = err),
    do:
      "We couldn't confirm whether GS1 created the serials for this batch: #{Exception.message(err)}"

  defp unknown_message(%Mint.TransportError{} = err),
    do:
      "We couldn't confirm whether GS1 created the serials for this batch: #{Exception.message(err)}"

  defp unknown_message(reason),
    do: "We couldn't confirm whether GS1 created the serials for this batch: #{inspect(reason)}"

  defp rejected_message({:invalid, message}) when is_binary(message),
    do: "Serials rejected the request: #{message}"

  defp rejected_message(:unauthorized),
    do: "Serials rejected the request: GS1 request was not authorized."

  defp rejected_message(:forbidden),
    do: "Serials rejected the request: GS1 request was forbidden."

  defp rejected_message(:unconfigured),
    do: "Serials rejected the request: GS1 API is not configured."

  defp rejected_message(reason), do: "Serials rejected the request: #{inspect(reason)}"

  defp reason_code({:invalid, _}), do: "rejected_invalid"
  defp reason_code(:unauthorized), do: "rejected_unauthorized"
  defp reason_code(:forbidden), do: "rejected_forbidden"
  defp reason_code(:unconfigured), do: "unconfigured"
  defp reason_code(_), do: "rejected"

  defp touch_batch_status!(batch_id, status) do
    from(b in Batch, where: b.id == ^batch_id and is_nil(b.manufacturing_completed_at))
    |> Repo.update_all(
      set: [status: status, updated_at: DateTime.utc_now() |> DateTime.truncate(:second)]
    )
  end

  defp terminal?(%GenerationOperation{
         status: status,
         serial_allocation_status: serial,
         sscc_allocation_status: sscc
       }) do
    status in ["completed", "failed"] and
      serial in ["completed", "failed", "needs_attention"] and
      sscc in ["completed", "failed", "not_required", "needs_attention"]
  end

  defp load_operation!(id) do
    GenerationOperation
    |> Repo.get!(id)
    |> Repo.preload([:product, :batch])
  end

  defp broadcast(product_id, operation_id) do
    Phoenix.PubSub.broadcast(
      ThamaniDawa.PubSub,
      "manufacturing:product:#{product_id}",
      {:generation_updated, operation_id}
    )
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, _key, ""), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp truthy?(value) when value in [true, "true", "1", 1], do: true
  defp truthy?(_), do: false

  defp truncate(nil), do: nil
  defp truncate(value) when is_binary(value), do: String.slice(value, 0, 1000)
  defp truncate(value), do: value |> inspect() |> truncate()
end
