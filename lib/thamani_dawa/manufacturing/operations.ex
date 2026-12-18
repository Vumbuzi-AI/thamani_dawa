defmodule ThamaniDawa.Manufacturing.Operations do
  @moduledoc """
  Device-independent manufacturer operations.

  This module is the single authority for physical aggregation.  Web pages
  and the mobile API deliberately call these functions rather than retaining
  their own counters or parent/child rules in the presentation layer.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Epcis
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawa.Manufacturing

  alias ThamaniDawa.Manufacturing.{
    AggregationSession,
    AggregationSessionItem,
    Batch,
    GenerationOperation,
    Pallet,
    Product,
    Serial,
    ShipperSscc,
    SsccBatch
  }

  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  require Logger

  @doc false
  def prepare_generation(%Scope{} = scope, organization_id, product_id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_serials_generate) do
      prepare_generation(organization_id, product_id, attrs)
    end
  end

  @doc false
  def reconcile_serial_allocation(%Scope{} = scope, organization_id, operation_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_reconcile) do
      reconcile_serial_allocation(operation_id)
    end
  end

  @active_session_statuses ~w(scanning awaiting_sscc awaiting_label_verification needs_attention)

  @doc "PubSub topic for generation updates on a product."
  def product_topic(product_id), do: "manufacturing:product:#{product_id}"

  @doc "Subscribes the caller to generation updates for a product."
  def subscribe_product(product_id) do
    Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, product_topic(product_id))
  end

  @doc """
  Returns the latest in-flight (or recently failed for `batch_no`) generation
  operation + batch for a product, if any.
  """
  def generation_status_for_product(organization_id, product_id, batch_no \\ nil) do
    query =
      from o in GenerationOperation,
        join: b in assoc(o, :batch),
        where: o.organization_id == ^organization_id and o.manufacturer_product_id == ^product_id,
        order_by: [desc: o.inserted_at, desc: o.id],
        limit: 1,
        preload: [batch: b]

    query =
      if is_binary(batch_no) and batch_no != "",
        do: where(query, [_o, b], b.batch_no == ^batch_no),
        else: query

    case Repo.one(query) do
      %GenerationOperation{} = op -> if generation_attention?(op), do: op
      _ -> nil
    end
  end

  defp generation_attention?(op) do
    op.status in [
      "pending",
      "allocating",
      "reconciliation_required",
      "needs_attention",
      "needs_attention",
      "failed"
    ] or
      op.serial_allocation_status in [
        "pending",
        "allocating",
        "failed",
        "reconciliation_required",
        "needs_attention"
      ] or
      op.sscc_allocation_status in [
        "pending",
        "allocating",
        "failed",
        "reconciliation_required",
        "needs_attention"
      ] or
      op.request_status in [
        "pending",
        "sent",
        "in_flight",
        "unknown_outcome",
        "unknown",
        "reconciling",
        "partial",
        "needs_attention",
        "failed"
      ]
  end

  # Identifier allocation ---------------------------------------------------

  @doc "Creates a durable, explicit identifier-allocation intent for a batch."
  def prepare_generation(organization_id, product_id, attrs) do
    create_shippers =
      parse_boolean(Map.get(attrs, "create_shippers") || Map.get(attrs, :create_shippers))

    unwrap_transaction(
      Repo.transaction(fn ->
        product = Repo.get_by!(Product, id: product_id, organization_id: organization_id)

        if product.status != "active" do
          Repo.rollback({:error, :inactive_product})
        end

        batch_attrs =
          attrs
          |> normalize_batch_attrs()
          |> Map.put(:status, "prepared")
          |> Map.put(:shipper_labels_requested, create_shippers)

        if create_shippers and not shipper_request_possible?(batch_attrs) do
          Repo.rollback({:error, :destination_gln_required})
        end

        batch = insert_new_batch!(organization_id, product.id, batch_attrs)

        {operation, request} =
          ThamaniDawa.Manufacturing.Generation.prepare_operation(
            organization_id,
            product,
            batch,
            Map.put(attrs, "create_shippers", create_shippers)
          )

        %{batch: batch, operation: operation, request: request}
      end)
    )
  end

  @doc "Creates a durable serial-only allocation intent for an existing open batch."
  def prepare_additional_generation(%Scope{} = scope, organization_id, batch_id, quantity)
      when scope.organization_id == organization_id and is_integer(quantity) and quantity > 0 do
    with :ok <- Authorization.authorize(scope, :mfg_serials_generate) do
      prepare_additional_generation(organization_id, batch_id, quantity)
    end
  end

  def prepare_additional_generation(%Scope{}, _organization_id, _batch_id, _quantity),
    do: {:error, :invalid_quantity}

  defp prepare_additional_generation(organization_id, batch_id, quantity) do
    unwrap_transaction(
      Repo.transaction(fn ->
        batch =
          Repo.one!(
            from b in Batch,
              where: b.id == ^batch_id and b.organization_id == ^organization_id,
              lock: "FOR UPDATE"
          )

        if batch.manufacturing_completed_at || batch.packing_confirmed_at,
          do: Repo.rollback({:error, :batch_closed})

        product =
          Repo.get_by!(Product,
            id: batch.manufacturer_product_id,
            organization_id: organization_id
          )

        if product.status != "active", do: Repo.rollback({:error, :inactive_product})

        batch =
          batch
          |> Ecto.Changeset.change(
            pack_quantity: (batch.pack_quantity || batch.issued_count || 0) + quantity
          )
          |> Repo.update!()

        {operation, request} =
          ThamaniDawa.Manufacturing.Generation.prepare_operation(
            organization_id,
            product,
            batch,
            %{"create_shippers" => false, "serial_quantity" => quantity}
          )

        %{batch: batch, operation: operation, request: request}
      end)
    )
  end

  @doc "Queues a prepared allocation intent exactly once; it never retries a remote create request."
  def enqueue_generation(%GenerationOperation{} = operation) do
    ThamaniDawa.Manufacturing.Generation.enqueue(operation.id)
  end

  @doc "Marks a persisted intent as in progress and allocates identifiers once."
  def allocate_identifiers(operation_id) do
    operation = GenerationOperation |> Repo.get(operation_id) |> Repo.preload(:batch)

    cond do
      is_nil(operation) ->
        {:error, :not_found}

      operation.batch && operation.batch.manufacturing_completed_at ->
        {:error, :batch_completed}

      ThamaniDawa.Manufacturing.Generation.legacy_shipper_allocation?(operation) ->
        allocate_legacy_shipper(operation_id)

      true ->
        ThamaniDawa.Manufacturing.Generation.allocate(operation_id)
    end
  end

  @doc false
  def allocate_legacy_shipper(operation_id) do
    with {:ok, operation} <- claim_operation(operation_id),
         do: allocate_claimed_operation(operation)
  end

  defp claim_operation(operation_id) do
    Repo.transaction(fn ->
      operation =
        Repo.one!(from o in GenerationOperation, where: o.id == ^operation_id, lock: "FOR UPDATE")

      # Serialize the transition from a harmless draft into an operational
      # batch. The product lock keeps two simultaneous explicit generation
      # requests from both reaching a non-idempotent remote call.
      _product =
        Repo.one!(
          from p in Product,
            where: p.id == ^operation.manufacturer_product_id,
            lock: "FOR UPDATE"
        )

      claim_operation!(operation)
    end)
  end

  defp claim_operation!(operation) do
    ensure_batch_not_completed!(Repo.get!(Batch, operation.manufacturer_batch_id))

    cond do
      operation.status in ["reconciliation_required", "needs_attention"] ->
        Repo.rollback(:not_actionable)

      operation.status == "completed" ->
        operation

      operation.serial_allocation_status == "pending" ->
        claim_pending_serials!(operation)

      operation.serial_allocation_status == "completed" ->
        claim_completed_serials!(operation)

      true ->
        Repo.rollback(:not_actionable)
    end
  end

  defp claim_pending_serials!(operation) do
    operation =
      operation
      |> Ecto.Changeset.change(
        status: "allocating",
        serial_allocation_status: "allocating",
        started_at: DateTime.utc_now() |> DateTime.truncate(:second)
      )
      |> Repo.update!()

    batch = Repo.get!(Batch, operation.manufacturer_batch_id)
    batch |> Ecto.Changeset.change(status: "allocating") |> Repo.update!()
    operation
  end

  defp claim_completed_serials!(operation) do
    if operation.create_shippers do
      claim_generated_sscc_lease!(operation)
    else
      claim_manual_sscc_lease!(operation)
    end
  end

  defp claim_generated_sscc_lease!(operation) do
    cond do
      operation.sscc_allocation_status == "pending" ->
        claim_generated_shipper!(operation)

      operation.sscc_allocation_status == "allocating" and stale_sscc_attempt?(operation) ->
        mark_stale_generated_shipper_attempt!(operation)

      operation.sscc_allocation_status == "completed" ->
        operation

      true ->
        Repo.rollback(:not_actionable)
    end
  end

  defp claim_manual_sscc_lease!(operation) do
    if operation.sscc_allocation_status == "pending" do
      # Take the SSCC lease under the same lock used for serial allocation.
      # A second job for this operation must not issue a second non-idempotent
      # GS1 create request.
      lease_sscc!(operation)
    else
      Repo.rollback(:not_actionable)
    end
  end

  defp lease_sscc!(operation) do
    operation
    |> Ecto.Changeset.change(
      status: "allocating",
      sscc_allocation_status: "allocating",
      sscc_attempted_at: DateTime.utc_now() |> DateTime.truncate(:second)
    )
    |> Repo.update!()
  end

  defp mark_stale_generated_shipper_attempt!(operation) do
    note =
      generated_shipper_note(
        operation,
        "We couldn't confirm whether GS1 created shipper",
        "Earlier shippers are safe. Check before trying again."
      )

    operation
    |> Ecto.Changeset.change(
      status: "needs_attention",
      sscc_allocation_status: "needs_attention",
      reconciliation_note: note
    )
    |> Repo.update!()
  end

  defp allocate_claimed_operation(operation) do
    operation = Repo.preload(operation, [:product, :batch])

    case {operation.serial_allocation_status, operation.sscc_allocation_status} do
      {"allocating", _} ->
        allocate_serials(operation)

      {"completed", status} when status in ["reconciliation_required", "needs_attention"] ->
        broadcast_generation_update(operation)
        {:ok, operation}

      {"completed", "allocating"} when operation.create_shippers ->
        allocate_one_generated_shipper(operation)

      {"completed", "completed"} when operation.create_shippers ->
        broadcast_generation_update(operation)
        {:ok, operation}

      {"completed", "pending"} ->
        allocate_remaining_ssccs(operation)

      {"completed", "allocating"} ->
        allocate_one_shipper(operation)

      {"completed", _} ->
        allocate_remaining_ssccs(operation)
    end
  end

  defp allocate_serials(operation) do
    token = Organizations.gs1_api_key(operation.organization_id)

    case MemberApi.create_serials(operation.serial_request_payload,
           api_token: token,
           token_site: %{site_role: "manufacturer"}
         ) do
      {:ok, response} ->
        Organizations.invalidate_serialisation_balance(operation.organization_id)
        handle_serial_response(operation, response)

      {:error, :unavailable} ->
        mark_generation_reconciliation(
          operation,
          "We couldn't confirm whether GS1 created the serials for this batch"
        )

      {:error, reason} ->
        mark_generation_failed(operation, rejected_gs1_note(:serial, reason))
    end
  end

  defp handle_serial_response(operation, response) do
    case serial_values(response) do
      {:ok, values} when length(values) == operation.serial_quantity ->
        result =
          Repo.transaction(fn ->
            persist_serial_allocation!(operation, response, values)
          end)

        case result do
          {:ok, operation} ->
            continue_after_serials(operation)

          {:error, _reason} ->
            # GS1 has already minted the serials. A local failure cannot undo
            # that, so the intent must be reconciled rather than retried.
            mark_generation_reconciliation(
              operation,
              "GS1 created the serials, but we couldn't save them here"
            )
        end

      {:ok, _values} ->
        mark_generation_reconciliation(
          operation,
          "GS1 returned a different number of serials than this batch requested"
        )

      {:error, reason} ->
        mark_generation_reconciliation(operation, unexpected_response_note(:serial, reason))
    end
  end

  defp persist_serial_allocation!(operation, response, values) do
    persist_serials!(operation, values)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    operation =
      operation
      |> Ecto.Changeset.change(
        serial_allocation_status: "completed",
        serial_response: response,
        serials_allocated_at: now
      )
      |> Repo.update!()

    operation.batch |> Ecto.Changeset.change(status: "prepared") |> Repo.update!()

    operation
  end

  # Generated shippers ------------------------------------------------------

  defp allocate_generated_shippers(operation) do
    case next_generated_shipper_chunk(operation) do
      {:ok, nil} ->
        finish_generated_shippers(operation)

      {:ok, _chunk} ->
        lease_and_allocate_generated_shipper(operation)

      {:error, reason} ->
        generated_preparation_error(operation, reason)
    end
  end

  defp lease_and_allocate_generated_shipper(operation) do
    case Repo.transaction(fn ->
           lease_next_generated_shipper!(Repo.get!(GenerationOperation, operation.id))
         end) do
      {:ok, leased} ->
        allocate_one_generated_shipper(Repo.preload(leased, [:product, :batch]))

      {:error, :not_actionable} ->
        {:error, :not_actionable}

      {:error, reason} ->
        generated_preparation_error(operation, reason)
    end
  end

  defp claim_generated_shipper!(operation) do
    case next_generated_shipper_chunk(operation) do
      {:ok, nil} ->
        finalize_generated_shippers!(operation)

      {:ok, _chunk} ->
        lease_next_generated_shipper!(operation)

      {:error, reason} ->
        Repo.rollback(reason)
    end
  end

  defp lease_next_generated_shipper!(operation) do
    if operation.sscc_allocation_status != "pending", do: Repo.rollback(:not_actionable)

    case next_generated_shipper_chunk(operation) do
      {:ok, nil} ->
        finalize_generated_shippers!(operation)

      {:ok, %{chunk: chunk, index: index}} ->
        payload = generated_shipper_payload(operation, chunk, index)

        operation
        |> Ecto.Changeset.change(
          status: "allocating",
          sscc_allocation_status: "allocating",
          sscc_request_payload: payload,
          sscc_attempted_at: DateTime.utc_now() |> DateTime.truncate(:second),
          reconciliation_note: nil
        )
        |> Repo.update!()

      {:error, reason} ->
        Repo.rollback(reason)
    end
  end

  defp finish_generated_shippers(operation) do
    confirmed = count_generated_shippers(operation.id)

    if confirmed >= operation.sscc_quantity do
      complete_generation(operation)
    else
      mark_generation_reconciliation(
        operation,
        "The saved shipper details are incomplete; earlier shippers are safe"
      )
    end
  end

  defp finalize_generated_shippers!(operation) do
    confirmed = count_generated_shippers(operation.id)

    if confirmed < operation.sscc_quantity,
      do: Repo.rollback({:error, :incomplete_shipper_chunk})

    now = DateTime.utc_now() |> DateTime.truncate(:second)

    updated =
      operation
      |> Ecto.Changeset.change(
        status: "completed",
        sscc_allocation_status: "completed",
        shipper_index: confirmed,
        sscc_request_payload: nil,
        reconciliation_note: nil,
        completed_at: now
      )
      |> Repo.update!()

    batch = Repo.get!(Batch, operation.manufacturer_batch_id)

    batch
    |> Ecto.Changeset.change(status: "completed", completed_at: now)
    |> Repo.update!()

    updated
  end

  defp next_generated_shipper_chunk(operation) do
    case serial_values(operation.serial_response) do
      {:ok, serials} -> next_generated_chunk_for_serials(operation, serials)
      {:error, reason} -> {:error, reason}
    end
  end

  defp next_generated_chunk_for_serials(operation, serials) do
    used = linked_generated_serials(operation)

    chunks =
      serials
      |> Enum.chunk_every(operation.shipper_quantity)

    case Enum.find_index(chunks, fn chunk ->
           length(chunk) == operation.shipper_quantity and
             Enum.all?(chunk, &(not MapSet.member?(used, &1)))
         end) do
      nil -> incomplete_or_finished_chunks(chunks, operation.shipper_quantity)
      index -> {:ok, %{chunk: Enum.at(chunks, index), index: index + 1}}
    end
  end

  defp incomplete_or_finished_chunks(chunks, shipper_quantity) do
    if Enum.any?(chunks, &(length(&1) != shipper_quantity)),
      do: {:error, :incomplete_shipper_chunk},
      else: {:ok, nil}
  end

  defp linked_generated_serials(operation) do
    serials =
      Repo.all(
        from s in ShipperSscc,
          where:
            s.organization_id == ^operation.organization_id and
              s.generation_operation_id == ^operation.id,
          select: s.packed_serials
      )

    serials
    |> List.flatten()
    |> MapSet.new()
  end

  defp generated_shipper_payload(operation, chunk, index) do
    operation = Repo.preload(operation, [:product, :batch])
    batch = operation.batch

    %{
      "barcode" => operation.product.gtin,
      "material_description" => shipper_material_description(operation.product),
      "serials" => chunk,
      "from" => %{"gln" => batch.from_gln},
      "to" => ThamaniDawa.Manufacturing.Destination.gs1_to(batch),
      "shipper_index" => index
    }
    |> maybe_put_order_number(batch.order_number)
  end

  defp allocate_one_generated_shipper(operation) do
    payload = operation.sscc_request_payload

    if is_nil(payload) do
      mark_generation_reconciliation(
        operation,
        "The saved shipper details are incomplete; earlier shippers are safe"
      )
    else
      case generated_batch_error(operation.batch) do
        nil -> request_generated_shipper(operation, payload)
        message -> mark_generation_failed(operation, message, :sscc)
      end
    end
  end

  defp request_generated_shipper(operation, payload) do
    token = Organizations.gs1_api_key(operation.organization_id)

    case MemberApi.create_shipper_sscc(payload,
           api_token: token,
           token_site: %{site_role: "manufacturer"}
         ) do
      {:ok, code} ->
        Organizations.invalidate_serialisation_balance(operation.organization_id)
        persist_and_continue_generated_shipper(operation, code, payload)

      {:error, :unavailable} ->
        mark_generation_reconciliation(
          operation,
          generated_shipper_note(
            operation,
            "We couldn't confirm whether GS1 created shipper",
            "Earlier shippers are safe. Check before trying again."
          )
        )

      {:error, reason} ->
        mark_generation_failed(
          operation,
          generated_rejection_note(operation, reason),
          :sscc
        )
    end
  end

  defp persist_and_continue_generated_shipper(operation, code, payload) do
    case Repo.transaction(fn ->
           persist_generated_shipper!(operation, code, payload)
         end) do
      {:ok, updated} ->
        broadcast_generation_update(updated)
        schedule_next_generated_shipper(updated)

      {:error, _reason} ->
        mark_generation_reconciliation(
          operation,
          generated_shipper_note(
            operation,
            "We created shipper",
            "but couldn't save it here. Earlier shippers are safe. Check before trying again."
          )
        )
    end
  end

  defp schedule_next_generated_shipper(operation) do
    case next_generated_shipper_chunk(operation) do
      {:ok, nil} ->
        finish_generated_shippers(operation)

      {:ok, _chunk} ->
        case enqueue_generation(operation) do
          {:ok, _job} ->
            {:ok, operation}

          {:error, _reason} ->
            mark_generation_reconciliation(
              operation,
              generated_shipper_note(
                operation,
                "We saved shipper",
                "but couldn't schedule the next one. Earlier shippers are safe."
              )
            )
        end

      {:error, reason} ->
        generated_preparation_error(operation, reason)
    end
  end

  defp persist_generated_shipper!(operation, code, payload) do
    batch = operation.batch
    ensure_batch_not_completed!(batch)

    serials = Map.get(payload, "serials", [])
    index = Map.get(payload, "shipper_index", operation.shipper_index + 1)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    shipper =
      %ShipperSscc{
        organization_id: operation.organization_id,
        generation_operation_id: operation.id,
        shipper_index: index
      }
      |> ShipperSscc.changeset(%{
        code: code,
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
        trackiq_status: "pending"
      })
      |> Repo.insert!()

    %SsccBatch{}
    |> SsccBatch.changeset(%{
      manufacturer_shipper_sscc_id: shipper.id,
      manufacturer_batch_id: batch.id
    })
    |> Repo.insert!()

    {linked, _} =
      from(s in Serial,
        where:
          s.organization_id == ^operation.organization_id and
            s.manufacturer_batch_id == ^batch.id and s.serial in ^serials and
            s.status == "available" and
            is_nil(s.manufacturer_shipper_sscc_id)
      )
      |> Repo.update_all(set: [manufacturer_shipper_sscc_id: shipper.id])

    if linked != length(serials), do: Repo.rollback({:error, :serial_links_missing})

    if linked > 0,
      do: Repo.update_all(from(b in Batch, where: b.id == ^batch.id), inc: [packed_count: linked])

    ensure_pallet_eligible!(operation.organization_id, nil, shipper)

    confirmed = count_generated_shippers(operation.id)

    updated =
      operation
      |> Ecto.Changeset.change(
        status: "allocating",
        shipper_index: confirmed,
        sscc_allocation_status: "pending",
        sscc_request_payload: nil,
        reconciliation_note: nil
      )
      |> Repo.update!()

    batch
    |> Ecto.Changeset.change(status: "prepared")
    |> Repo.update!()

    updated
  end

  defp linked_shipper_serials(organization_id, shipper_id) do
    Repo.all(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.manufacturer_shipper_sscc_id == ^shipper_id,
        order_by: [asc: s.id],
        select: s.serial
    )
  end

  defp count_generated_shippers(operation_id) do
    operation = Repo.get!(GenerationOperation, operation_id)

    query =
      from s in ShipperSscc,
        where:
          s.organization_id == ^operation.organization_id and
            s.generation_operation_id == ^operation.id and
            s.status in ["awaiting_packing", "completed"]

    Repo.aggregate(query, :count)
  end

  defp generated_batch_error(batch) do
    cond do
      not shipper_request_possible?(batch) ->
        "A destination GLN is needed to create shipper labels."

      batch.status not in ["prepared", "aggregating", "allocating"] ->
        "This batch is no longer ready to create shipper labels."

      true ->
        nil
    end
  end

  defp generated_preparation_error(operation, reason) do
    note =
      case reason do
        :incomplete_shipper_chunk ->
          "The saved serials don't split into complete shipper labels."

        :missing_serials ->
          "The saved serials couldn't be read for shipper labels."

        _other ->
          "The saved shipper details are incomplete; earlier shippers are safe"
      end

    mark_generation_reconciliation(operation, note)
  end

  defp generated_shipper_note(operation, prefix, suffix) do
    index =
      get_in(operation.sscc_request_payload || %{}, ["shipper_index"]) ||
        operation.shipper_index + 1

    "#{prefix} #{index}. #{suffix}"
  end

  defp generated_rejection_note(operation, reason) do
    index =
      get_in(operation.sscc_request_payload || %{}, ["shipper_index"]) ||
        operation.shipper_index + 1

    detail =
      case reason do
        {:invalid, message} when is_binary(message) -> message
        :unconfigured -> "The shipper service is not configured"
        reason when reason in [:unauthorized, :forbidden] -> "The request was not allowed"
        :not_found -> "The destination could not be found"
        _other -> "The request was rejected"
      end

    "We couldn't create shipper #{index}. #{detail}. Earlier shippers are safe."
  end

  defp allocate_remaining_ssccs(operation) do
    operation = Repo.preload(operation, [:product, :batch])
    allocated = count_batch_shippers(operation.organization_id, operation.batch.id)

    cond do
      allocated >= operation.sscc_quantity ->
        complete_generation(operation)

      is_nil(operation.sscc_request_payload) ->
        mark_generation_reconciliation(
          operation,
          "The SSCC intent has no serial snapshot; no safe GS1 request can be reconstructed"
        )

      not shipper_request_possible?(operation.batch) ->
        mark_generation_failed(
          operation,
          "A valid destination GLN is needed before GS1 can create a shipper label",
          :sscc
        )

      true ->
        allocate_one_shipper(operation)
    end
  end

  defp allocate_one_shipper(operation) do
    token = Organizations.gs1_api_key(operation.organization_id)

    case MemberApi.create_shipper_sscc(operation.sscc_request_payload,
           api_token: token,
           token_site: %{site_role: "manufacturer"}
         ) do
      {:ok, code} ->
        Organizations.invalidate_serialisation_balance(operation.organization_id)

        transaction_result =
          Repo.transaction(fn ->
            persist_available_shipper!(operation, code, operation.sscc_request_payload)
          end)

        case transaction_result do
          {:ok, _shipper} ->
            allocate_remaining_ssccs(operation)

          {:error, _reason} ->
            # The remote SSCC exists even though the local record failed.
            mark_generation_reconciliation(
              operation,
              "GS1 created a shipper label, but we couldn't save it here; earlier labels are safe"
            )
        end

      {:error, :unavailable} ->
        mark_generation_reconciliation(
          operation,
          "We couldn't confirm whether GS1 created the last shipper label; earlier labels are safe"
        )

      {:error, reason} ->
        mark_generation_failed(
          operation,
          rejected_gs1_note(:shipper, reason),
          :sscc
        )
    end
  end

  defp complete_generation(operation) do
    result = Repo.transaction(fn -> complete_generation_in_transaction(operation) end)

    case result do
      {:ok, updated} ->
        Manufacturing.commission_after_generation(updated)
        broadcast_generation_update(updated)
        {:ok, updated}

      {:error, {:error, _reason}} = error ->
        mark_generation_reconciliation(
          operation,
          "The saved shipper details are incomplete; earlier shippers are safe"
        )

        error

      other ->
        other
    end
  end

  defp complete_generation_in_transaction(operation) do
    operation = Repo.get!(GenerationOperation, operation.id)
    confirmed = confirmed_generation_count(operation)

    if operation.sscc_quantity > 0 and confirmed < operation.sscc_quantity,
      do: Repo.rollback({:error, :incomplete_shipper_chunk})

    now = DateTime.utc_now() |> DateTime.truncate(:second)
    changes = completion_changes(operation, confirmed, now)

    updated =
      operation
      |> Ecto.Changeset.change(changes)
      |> Repo.update!()

    complete_batch_if_generated(operation, now)
    updated
  end

  defp confirmed_generation_count(operation) do
    if operation.create_shippers,
      do: count_generated_shippers(operation.id),
      else: count_batch_shippers(operation.organization_id, operation.manufacturer_batch_id)
  end

  defp completion_changes(operation, confirmed, now) do
    sscc_status =
      if operation.sscc_quantity == 0,
        do: "not_required",
        else: "completed"

    changes = [
      status: "completed",
      sscc_allocation_status: sscc_status,
      shipper_index: confirmed,
      completed_at: now
    ]

    if operation.create_shippers,
      do: changes ++ [sscc_request_payload: nil, reconciliation_note: nil],
      else: changes
  end

  defp complete_batch_if_generated(operation, now) do
    if operation.create_shippers do
      batch = Repo.get!(Batch, operation.manufacturer_batch_id)

      batch
      |> Ecto.Changeset.change(status: "completed", completed_at: now)
      |> Repo.update!()
    end
  end

  @doc """
  Marks a serialized batch as ready for mobile packing.

  No identifier is allocated here. A shipper SSCC is requested only after the
  mobile app has scanned a complete shipper, so the GS1 call carries the serial
  aggregation. The `method` argument is retained for API compatibility and must
  be `during_packing`.
  """
  def prepare_shippers(organization_id, batch_id, "during_packing") do
    unwrap_transaction(
      Repo.transaction(fn ->
        batch =
          Repo.one!(
            from b in Batch,
              where: b.id == ^batch_id and b.organization_id == ^organization_id,
              lock: "FOR UPDATE"
          )

        ensure_batch_not_completed!(batch)
        ensure_not_prepacked!(batch)
        ensure_serialization_completed!(organization_id, batch.id)
        ensure_method_not_locked!(batch)

        batch =
          batch
          |> Ecto.Changeset.change(shipper_preparation_method: "during_packing")
          |> Repo.update!()

        %{
          batch: Repo.preload(batch, :product),
          operation: latest_generation_operation!(organization_id, batch.id)
        }
      end)
    )
  end

  def prepare_shippers(_organization_id, _batch_id, _method),
    do: {:error, :unsupported_preparation_method}

  defp ensure_not_prepacked!(%Batch{shipper_labels_requested: true}),
    do: Repo.rollback({:error, :prepacked_batch})

  defp ensure_not_prepacked!(_batch), do: :ok

  defp ensure_method_not_locked!(batch) do
    if batch.aggregation_started_at && batch.shipper_preparation_method != "during_packing",
      do: Repo.rollback({:error, :preparation_method_locked}),
      else: :ok
  end

  defp mark_generation_reconciliation(operation, note) do
    result =
      Repo.transaction(fn ->
        operation = Repo.get!(GenerationOperation, operation.id)
        batch = Repo.get!(Batch, operation.manufacturer_batch_id)

        operation =
          operation
          |> Ecto.Changeset.change(
            status: "needs_attention",
            serial_allocation_status: reconciliation_status(operation.serial_allocation_status),
            sscc_allocation_status: reconciliation_status(operation.sscc_allocation_status),
            reconciliation_note: note
          )
          |> Repo.update!()

        batch |> Ecto.Changeset.change(status: "allocating") |> Repo.update!()
        operation
      end)

    if match?({:ok, _}, result) do
      {:ok, updated} = result
      broadcast_generation_update(updated)
    end

    result
  end

  @doc """
  Resolves an uncertain product-serial request by asking GS1 what it actually
  created. Confirmed serials are imported and the batch is completed; when GS1
  has none, the same intent is safely re-armed for another attempt.
  """
  def reconcile_serial_allocation(operation_id) do
    operation =
      GenerationOperation
      |> Repo.get!(operation_id)
      |> Repo.preload([:product, :batch])

    cond do
      is_nil(operation) ->
        {:error, :not_found}

      not is_nil(operation.batch.manufacturing_completed_at) ->
        {:error, :batch_completed}

      request_based_reconciliation?(operation) ->
        ThamaniDawa.Manufacturing.Generation.reconcile_operation(operation.id)

      operation.serial_allocation_status not in ["reconciliation_required", "needs_attention"] ->
        {:error, :not_reconcilable}

      true ->
        reconcile_remote_serials(operation)
    end
  end

  defp request_based_reconciliation?(operation) do
    operation.request_status in ~w(unknown_outcome unknown reconciling sent in_flight partial needs_attention) or
      operation.status in ["reconciliation_required", "needs_attention"] or
      operation.serial_allocation_status in ["reconciliation_required", "needs_attention"] or
      operation.mode in ["serials_only", "together"]
  end

  defp reconcile_remote_serials(operation) do
    with {:ok, serials} <- remote_serials(operation) do
      classify_reconciled_serials(operation, serials)
    end
  end

  defp classify_reconciled_serials(operation, serials) do
    cond do
      length(serials) >= operation.serial_quantity ->
        import_confirmed_serials(operation, serials)

      serials == [] ->
        rearm_serial_allocation(operation)

      true ->
        {:error, {:partial_allocation, length(serials), operation.serial_quantity}}
    end
  end

  defp remote_serials(operation) do
    token = Organizations.gs1_api_key(operation.organization_id)

    with {:ok, results} <-
           MemberApi.batch_serials(
             operation.product.gtin,
             operation.batch.batch_no,
             api_token: token
           ) do
      serials =
        results
        |> Enum.map(&Map.get(&1, "serial"))
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()

      {:ok, serials}
    end
  end

  defp import_confirmed_serials(operation, serials) do
    response = %{
      "result" => "success",
      "primary_datamatrices" => Enum.map(serials, &%{"serial" => &1})
    }

    result =
      Repo.transaction(fn ->
        persist_serial_allocation!(operation, response, serials)
      end)

    case result do
      {:ok, operation} ->
        case continue_after_serials(operation) do
          {:ok, updated} -> {:ok, %{result: :recovered, operation: updated}}
          error -> error
        end

      error ->
        error
    end
  end

  defp continue_after_serials(operation) do
    if operation.create_shippers,
      do: allocate_generated_shippers(operation),
      else: complete_generation(operation)
  end

  defp rearm_serial_allocation(operation) do
    result =
      Repo.transaction(fn ->
        operation
        |> Ecto.Changeset.change(
          status: "pending",
          serial_allocation_status: "pending",
          reconciliation_note: nil
        )
        |> Repo.update!()

        operation.batch
        |> Ecto.Changeset.change(status: "prepared")
        |> Repo.update!()
      end)

    case result do
      {:ok, _} ->
        case enqueue_generation(operation) do
          {:ok, _job} ->
            {:ok, %{result: :retry_scheduled, operation: operation}}

          {:error, reason} ->
            mark_generation_reconciliation(
              operation,
              "GS1 confirmed no serials were created for this batch, but we couldn't try again just now"
            )

            {:error, reason}
        end

      error ->
        error
    end
  end

  defp reconciliation_status("completed"), do: "completed"
  defp reconciliation_status(_status), do: "needs_attention"

  defp mark_generation_failed(operation, note, allocation \\ :serial) do
    allocation_changes =
      case allocation do
        :serial -> [serial_allocation_status: "failed"]
        :sscc -> [sscc_allocation_status: "failed"]
      end

    result =
      operation
      |> Ecto.Changeset.change(
        [status: "failed", reconciliation_note: note] ++ allocation_changes
      )
      |> Repo.update()

    if match?({:ok, _}, result) do
      {:ok, updated} = result
      broadcast_generation_update(updated)
    end

    result
  end

  defp broadcast_generation_update(operation) do
    Phoenix.PubSub.broadcast(
      ThamaniDawa.PubSub,
      product_topic(operation.manufacturer_product_id),
      {:generation_updated, operation.id}
    )
  end

  # Shipper sessions --------------------------------------------------------

  @doc false
  def prepare_partner_shipper(integration, batch_id, origin_gln, destination_gln, requested) do
    organization_id = integration.organization_id

    unwrap_transaction(
      Repo.transaction(fn ->
        batch =
          Repo.one!(
            from b in Batch,
              where:
                b.id == ^batch_id and b.organization_id == ^organization_id and
                  b.from_gln == ^origin_gln,
              lock: "FOR UPDATE"
          )

        ensure_batch_not_completed!(batch)
        ensure_batch_ready!(batch)
        ensure_no_active_session!(organization_id, "shipper", batch.id)

        if batch.to_gln not in [nil, destination_gln],
          do: Repo.rollback({:error, :destination_changed})

        batch
        |> Ecto.Changeset.change(
          to_gln: destination_gln,
          shipper_preparation_method: "during_packing",
          status: "aggregating",
          aggregation_started_at: batch.aggregation_started_at || DateTime.utc_now(:second)
        )
        |> Repo.update!()

        session =
          %AggregationSession{
            organization_id: organization_id,
            partner_integration_id: integration.id,
            manufacturer_batch_id: batch.id
          }
          |> AggregationSession.changeset(%{
            session_type: "shipper",
            status: "awaiting_sscc",
            preparation_method: "during_packing",
            expected_item_count: length(requested)
          })
          |> Repo.insert!()

        serials =
          Repo.all(
            from s in Serial,
              where:
                s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch.id,
              where: s.serial in ^requested,
              order_by: s.id,
              lock: "FOR UPDATE"
          )

        if length(serials) != length(requested), do: Repo.rollback({:error, :unknown_serial})

        Enum.each(serials, fn serial ->
          ensure_serial_not_reserved!(organization_id, serial)
          insert_scan!(session, serial, serial.serial)
        end)

        session
      end)
    )
  end

  def start_shipper_session(organization_id, user_id, batch_id) do
    unwrap_transaction(
      Repo.transaction(fn ->
        batch =
          Repo.one!(
            from b in Batch,
              where: b.id == ^batch_id and b.organization_id == ^organization_id,
              lock: "FOR UPDATE"
          )

        ensure_batch_not_completed!(batch)
        ensure_batch_ready!(batch)
        resume_or_create_shipper_session(organization_id, user_id, batch)
      end)
    )
  end

  defp resume_or_create_shipper_session(organization_id, user_id, batch) do
    case active_session(organization_id, "shipper", batch.id, nil, "during_packing") do
      %AggregationSession{partner_integration_id: id} when not is_nil(id) ->
        Repo.rollback({:error, :active_session_exists})

      %AggregationSession{} = session ->
        session

      nil ->
        create_shipper_session!(organization_id, user_id, batch)
    end
  end

  defp create_shipper_session!(organization_id, user_id, batch) do
    ensure_preparation_selected!(batch.shipper_preparation_method)

    if available_shipper_count(organization_id, batch.id) == 0 and
         not shipper_request_possible?(batch) do
      Repo.rollback({:error, :sscc_prerequisites_missing})
    end

    now = DateTime.utc_now() |> DateTime.truncate(:second)

    session =
      %AggregationSession{
        organization_id: organization_id,
        manufacturer_batch_id: batch.id,
        created_by_id: user_id
      }
      |> AggregationSession.changeset(%{
        session_type: "shipper",
        status: "scanning",
        preparation_method: "during_packing",
        expected_item_count: batch.packs_per_shipper,
        manufacturer_shipper_sscc_id: nil
      })
      |> Repo.insert!()

    batch
    |> Ecto.Changeset.change(
      status: "aggregating",
      aggregation_started_at: batch.aggregation_started_at || now
    )
    |> Repo.update!()

    session
  end

  def capture_product_scan(organization_id, session_id, raw_identifier) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "shipper")
        ensure_status!(session, "scanning")
        identifier = parse_product_identifier!(raw_identifier)
        capture_during_packing_scan!(organization_id, session, identifier, raw_identifier)
      end)
    )
  end

  defp capture_during_packing_scan!(organization_id, session, identifier, raw_identifier) do
    batch = Repo.preload(session, batch: :product).batch
    ensure_batch_not_completed!(batch)
    ensure_product_identifier!(identifier, batch)

    serial =
      Repo.one(
        from s in Serial,
          where:
            s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch.id and
              s.serial == ^identifier.serial,
          lock: "FOR UPDATE"
      )

    if is_nil(serial), do: Repo.rollback({:error, :unknown_serial})

    if serial.manufacturer_shipper_sscc_id, do: Repo.rollback({:error, :already_aggregated})

    if scan_captured?(session.id, serial.id), do: Repo.rollback({:error, :duplicate_scan})

    ensure_serial_not_reserved!(organization_id, serial)
    insert_scan!(session, serial, raw_identifier)
    advance_shipper_when_full!(session)
  end

  defp insert_scan!(session, serial, raw_identifier) do
    item =
      %AggregationSessionItem{}
      |> AggregationSessionItem.changeset(%{
        manufacturer_aggregation_session_id: session.id,
        manufacturer_serial_id: serial.id,
        raw_identifier: raw_identifier,
        captured_at: DateTime.utc_now() |> DateTime.truncate(:second)
      })
      |> Repo.insert()

    case item do
      {:ok, _item} -> :ok
      {:error, changeset} -> Repo.rollback(scan_error(changeset))
    end
  end

  def assign_shipper_sscc(organization_id, session_id) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "shipper")
        ensure_status!(session, "awaiting_sscc")
        batch = Repo.preload(session, :batch).batch

        shipper = eligible_session_shipper!(organization_id, batch.id, session)

        now = DateTime.utc_now() |> DateTime.truncate(:second)

        shipper
        |> Ecto.Changeset.change(
          status: "awaiting_verification",
          assigned_at: now,
          label_prepared_at: now
        )
        |> Repo.update!()

        session
        |> AggregationSession.changeset(%{
          status: "awaiting_label_verification",
          manufacturer_shipper_sscc_id: shipper.id
        })
        |> Repo.update!()
        |> Repo.preload([:shipper_sscc, :pallet])
      end)
    )
  rescue
    Ecto.NoResultsError -> {:error, :no_available_sscc}
  end

  @doc """
  Requests the shipper SSCC after a session reaches capacity.

  The request snapshots the scanned serials into a persisted allocation intent.
  The worker calls GS1 `create_shipper_sscc` with that snapshot so the remote
  ERP receives the aggregation in the same operation that mints the SSCC. A
  later `assign_shipper_sscc/2` claims the confirmed shipper for label printing.
  """
  def request_shipper_sscc(organization_id, session_id) do
    result =
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "shipper")
        ensure_status!(session, "awaiting_sscc")
        batch = Repo.preload(session, :batch).batch
        arm_next_shipper_sscc(organization_id, session, batch)
      end)

    case result do
      {:ok, %{allocation: :pending, operation: operation} = request} ->
        case enqueue_generation(operation) do
          {:ok, _job} ->
            {:ok, request |> Map.delete(:operation) |> Map.delete(:previous_sscc_status)}

          {:error, reason} ->
            # Nothing can process the intent without a job. Release the lease
            # so a later request arms and enqueues it again rather than
            # returning :pending forever.
            release_armed_sscc(operation, request.previous_sscc_status)
            {:error, reason}
        end

      {:ok, request} ->
        {:ok, request}

      error ->
        error
    end
  end

  defp release_armed_sscc(operation, previous_status) do
    operation
    |> Ecto.Changeset.change(
      status: "completed",
      sscc_allocation_status: previous_status,
      reconciliation_note: nil
    )
    |> Repo.update!()
  end

  defp arm_next_shipper_sscc(organization_id, session, batch) do
    if eligible_session_shipper?(organization_id, batch.id, session) do
      %{session: session, allocation: :available}
    else
      arm_missing_shipper_sscc(organization_id, session, batch)
    end
  end

  defp eligible_session_shipper?(organization_id, batch_id, %{partner_integration_id: nil}),
    do: available_shipper_count(organization_id, batch_id) > 0

  defp eligible_session_shipper?(organization_id, batch_id, session),
    do: Repo.exists?(partner_session_shippers(organization_id, batch_id, session))

  defp eligible_session_shipper!(organization_id, batch_id, %{partner_integration_id: nil}),
    do: available_shipper!(organization_id, batch_id)

  defp eligible_session_shipper!(organization_id, batch_id, session) do
    query = partner_session_shippers(organization_id, batch_id, session)
    Repo.one!(from s in query, order_by: s.id, limit: 1, lock: "FOR UPDATE")
  end

  defp partner_session_shippers(organization_id, batch_id, session) do
    requested =
      Repo.all(
        from i in AggregationSessionItem,
          join: s in Serial,
          on: s.id == i.manufacturer_serial_id,
          where: i.manufacturer_aggregation_session_id == ^session.id,
          select: s.serial
      )

    from s in ShipperSscc,
      join: sb in SsccBatch,
      on: sb.manufacturer_shipper_sscc_id == s.id,
      where: s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id,
      where: s.status == "available" and not is_nil(s.code),
      where:
        fragment(
          "? @> ? AND ? <@ ?",
          s.packed_serials,
          type(^requested, {:array, :string}),
          s.packed_serials,
          type(^requested, {:array, :string})
        )
  end

  defp arm_missing_shipper_sscc(organization_id, session, batch) do
    ensure_shipper_request_possible!(batch)
    operation = latest_generation_operation!(organization_id, batch.id)
    ensure_not_reconciliation_required!(operation)

    if operation.sscc_allocation_status in ["pending", "allocating"] do
      # A repeated request must not issue a second create for the same shipper.
      reconcile_stale_sscc_attempt!(operation)
      %{session: session, allocation: :pending}
    else
      previous_status = operation.sscc_allocation_status
      operation = arm_fresh_shipper_sscc!(operation, organization_id, session, batch)

      %{
        session: session,
        allocation: :pending,
        operation: operation,
        previous_sscc_status: previous_status
      }
    end
  end

  defp reconcile_stale_sscc_attempt!(%{sscc_allocation_status: "allocating"} = operation) do
    if stale_sscc_attempt?(operation) do
      operation
      |> Ecto.Changeset.change(
        status: "needs_attention",
        sscc_allocation_status: "needs_attention",
        reconciliation_note:
          "We couldn't confirm whether GS1 created this shipper label; check before trying again"
      )
      |> Repo.update!()
    else
      operation
    end
  end

  defp reconcile_stale_sscc_attempt!(operation), do: operation

  defp arm_fresh_shipper_sscc!(operation, organization_id, session, batch) do
    payload = shipper_request_payload(organization_id, session, batch)
    confirmed = count_batch_shippers(organization_id, batch.id)

    operation
    |> Ecto.Changeset.change(
      sscc_quantity: confirmed + 1,
      sscc_allocation_status: "pending",
      status: "allocating",
      sscc_request_payload: payload,
      sscc_attempted_at: nil,
      reconciliation_note: nil
    )
    |> Repo.update!()
  end

  @sscc_lease_timeout_seconds div(:timer.minutes(15), 1000)

  defp stale_sscc_attempt?(%{sscc_attempted_at: %DateTime{} = attempted_at}) do
    DateTime.compare(
      attempted_at,
      DateTime.add(DateTime.utc_now(), -@sscc_lease_timeout_seconds, :second)
    ) == :lt
  end

  defp stale_sscc_attempt?(_operation), do: false

  defp shipper_request_payload(organization_id, session, batch) do
    serial_ids =
      Enum.map(session_items!(session.id, :serial), & &1.manufacturer_serial_id)

    serials =
      Repo.all(
        from s in Serial,
          where: s.id in ^serial_ids and s.organization_id == ^organization_id,
          order_by: [asc: s.serial],
          select: s.serial
      )

    if length(serials) != session.expected_item_count,
      do: Repo.rollback({:error, :capacity_not_reached})

    product = Repo.get!(Product, batch.manufacturer_product_id)

    %{
      "barcode" => product.gtin,
      "material_description" => shipper_material_description(product),
      "serials" => serials,
      "from" => %{"gln" => batch.from_gln},
      "to" => ThamaniDawa.Manufacturing.Destination.gs1_to(batch)
    }
    |> maybe_put_order_number(batch.order_number)
  end

  defp maybe_put_order_number(payload, order_number)
       when is_binary(order_number) and byte_size(order_number) > 0,
       do: Map.put(payload, "order_number", order_number)

  defp maybe_put_order_number(payload, _order_number), do: payload

  defp shipper_material_description(%Product{description: description, name: name}) do
    if is_binary(description) and String.trim(description) != "",
      do: String.trim(description),
      else: name
  end

  defp ensure_shipper_request_possible!(batch) do
    if shipper_request_possible?(batch),
      do: :ok,
      else: Repo.rollback({:error, :sscc_prerequisites_missing})
  end

  defp ensure_not_reconciliation_required!(operation) do
    if operation.sscc_allocation_status in ["reconciliation_required", "needs_attention"],
      do: Repo.rollback({:error, :reconciliation_required}),
      else: :ok
  end

  def verify_shipper_parent(organization_id, session_id, raw_identifier) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "shipper")
        ensure_status!(session, "awaiting_label_verification")
        ensure_batch_not_completed!(Repo.preload(session, :batch).batch)
        shipper = locked_shipper!(organization_id, session.manufacturer_shipper_sscc_id)
        scanned = parse_sscc!(raw_identifier)
        items = session_items!(session.id, :serial)

        serial_ids =
          ensure_shipper_verification_ready(organization_id, session, shipper, scanned, items)

        {updated, _} =
          Repo.update_all(
            from(s in Serial,
              where:
                s.organization_id == ^organization_id and s.id in ^serial_ids and
                  s.status == "available" and is_nil(s.manufacturer_shipper_sscc_id)
            ),
            set: [manufacturer_shipper_sscc_id: shipper.id]
          )

        if updated != length(serial_ids), do: Repo.rollback({:error, :already_aggregated})

        now = DateTime.utc_now() |> DateTime.truncate(:second)

        serials =
          Repo.all(
            from s in Serial,
              where: s.organization_id == ^organization_id and s.id in ^serial_ids
          )

        shipper
        |> Ecto.Changeset.change(
          status: "completed",
          packed_serials: Enum.map(serials, & &1.serial),
          count_of_trade_items: length(serials),
          verified_at: now,
          completed_at: now,
          trackiq_status: "pending"
        )
        |> Repo.update!()

        session
        |> AggregationSession.changeset(%{
          status: "completed",
          parent_verified_at: now,
          completed_at: now
        })
        |> Repo.update!()

        product = verification_product!(organization_id, session, shipper)

        pack_result =
          Epcis.record_manufacturer_serial_pack(
            organization_id,
            product,
            shipper,
            serials,
            shipper.from_gln
          )

        ensure_epcis_recorded!(pack_result)

        %{session_id: session.id, shipper_id: shipper.id, status: "completed"}
      end)
    )
  end

  defp ensure_shipper_verification_ready(organization_id, session, shipper, scanned, items) do
    if scanned != shipper.code, do: Repo.rollback({:error, :parent_mismatch})

    if length(items) != session.expected_item_count,
      do: Repo.rollback({:error, :capacity_not_reached})

    serial_ids = Enum.map(items, & &1.manufacturer_serial_id)

    locked_serials =
      Repo.all(
        from s in Serial,
          where:
            s.organization_id == ^organization_id and s.id in ^serial_ids and
              s.status != "available",
          lock: "FOR UPDATE"
      )

    if locked_serials != [], do: Repo.rollback({:error, :serial_not_available})

    if shipper.status != "awaiting_verification",
      do: Repo.rollback({:error, :shipper_not_ready})

    serial_ids
  end

  def remove_product_scan(organization_id, session_id, raw_identifier) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "shipper")

        if session.status not in ["scanning", "awaiting_sscc", "awaiting_label_verification"],
          do: Repo.rollback({:error, :invalid_session_stage})

        ensure_batch_not_completed!(Repo.preload(session, :batch).batch)

        serial = scan_serial(raw_identifier)

        item =
          Repo.one(
            from i in AggregationSessionItem,
              join: s in Serial,
              on: s.id == i.manufacturer_serial_id,
              where:
                i.manufacturer_aggregation_session_id == ^session.id and
                  s.organization_id == ^organization_id and s.serial == ^serial,
              lock: "FOR UPDATE"
          ) || Repo.rollback({:error, :scan_not_found})

        Repo.delete!(item)

        session
        |> AggregationSession.changeset(%{status: "scanning"})
        |> Repo.update!()

        session_summary(session.id)
      end)
    )
  end

  def cancel_shipper_session(organization_id, session_id) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "shipper")

        if session.status in ["completed", "cancelled"],
          do: Repo.rollback({:error, :invalid_session_stage})

        release_shipper_for_cancelled_session!(organization_id, session)

        session
        |> AggregationSession.changeset(%{status: "cancelled"})
        |> Repo.update!()

        session_summary(session.id)
      end)
    )
  end

  defp release_shipper_for_cancelled_session!(organization_id, session) do
    release_assigned_shipper!(organization_id, session.manufacturer_shipper_sscc_id)
  end

  defp release_assigned_shipper!(_organization_id, nil), do: :ok

  defp release_assigned_shipper!(organization_id, shipper_id) do
    shipper = locked_shipper!(organization_id, shipper_id)

    if shipper.status == "awaiting_verification" do
      shipper
      |> Ecto.Changeset.change(
        status: "available",
        assigned_at: nil,
        label_prepared_at: nil
      )
      |> Repo.update!()
    end
  end

  # Pallet sessions ---------------------------------------------------------

  @doc false
  def prepare_partner_pallet(integration, origin_gln, ssccs) do
    organization_id = integration.organization_id

    unwrap_transaction(
      Repo.transaction(fn ->
        Repo.one!(
          from o in ThamaniDawa.Organizations.Organization,
            where: o.id == ^organization_id,
            lock: "FOR UPDATE"
        )

        ensure_no_active_session!(organization_id, "pallet", nil, {:partner, integration.id})

        session =
          %AggregationSession{
            organization_id: organization_id,
            partner_integration_id: integration.id
          }
          |> AggregationSession.changeset(%{session_type: "pallet", status: "scanning"})
          |> Repo.insert!()

        Enum.each(Enum.sort(ssccs), fn code ->
          case capture_shipper_scan(organization_id, session.id, code, origin_gln: origin_gln) do
            {:ok, _summary} -> :ok
            {:error, reason} -> Repo.rollback({:error, reason})
          end
        end)

        case finish_pallet_loading(organization_id, session.id) do
          {:ok, finished} -> finished
          {:error, reason} -> Repo.rollback({:error, reason})
        end
      end)
    )
  end

  def start_pallet_session(organization_id, user_id) do
    unwrap_transaction(
      Repo.transaction(fn ->
        ensure_no_active_session!(organization_id, "pallet", nil, :web)

        %AggregationSession{organization_id: organization_id, created_by_id: user_id}
        |> AggregationSession.changeset(%{session_type: "pallet", status: "scanning"})
        |> Repo.insert!()
      end)
    )
  end

  def capture_shipper_scan(organization_id, session_id, raw_identifier, opts \\ []) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "pallet")
        ensure_status!(session, "scanning")
        code = parse_sscc!(raw_identifier)

        shipper =
          Repo.one(
            from s in ShipperSscc,
              where: s.organization_id == ^organization_id and s.code == ^code,
              lock: "FOR UPDATE"
          ) || Repo.rollback({:error, :unknown_shipper})

        if opts[:require_destination_gln] == true and
             (is_nil(shipper.to_gln) or String.trim(shipper.to_gln) == "") do
          Repo.rollback({:error, :missing_destination})
        end

        ensure_pallet_eligible!(organization_id, session, shipper, opts[:origin_gln])

        item =
          %AggregationSessionItem{}
          |> AggregationSessionItem.changeset(%{
            manufacturer_aggregation_session_id: session.id,
            manufacturer_shipper_sscc_id: shipper.id,
            raw_identifier: raw_identifier,
            captured_at: DateTime.utc_now() |> DateTime.truncate(:second)
          })
          |> Repo.insert()

        case item do
          {:ok, _item} -> session_summary(session.id)
          {:error, changeset} -> Repo.rollback(scan_error(changeset))
        end
      end)
    )
  end

  def cancel_pallet_session(organization_id, session_id) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "pallet")

        if session.status not in ["scanning", "awaiting_sscc", "awaiting_label_verification"],
          do: Repo.rollback({:error, :invalid_session_stage})

        Repo.delete_all(
          from i in AggregationSessionItem,
            where: i.manufacturer_aggregation_session_id == ^session.id
        )

        pallet_id = session.manufacturer_pallet_id

        session
        |> Ecto.Changeset.change(%{status: "cancelled", manufacturer_pallet_id: nil})
        |> Repo.update!()

        if pallet_id do
          case Repo.get(Pallet, pallet_id) do
            %Pallet{status: "awaiting_verification"} = pallet -> Repo.delete!(pallet)
            nil -> :ok
            _pallet -> Repo.rollback({:error, :invalid_session_stage})
          end
        end

        :ok
      end)
    )
  end

  def finish_pallet_loading(organization_id, session_id) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "pallet")
        ensure_status!(session, "scanning")
        if session_item_count(session.id) == 0, do: Repo.rollback({:error, :no_shippers_captured})

        now = DateTime.utc_now() |> DateTime.truncate(:second)

        session
        |> AggregationSession.changeset(%{status: "awaiting_sscc", finished_loading_at: now})
        |> Repo.update!()
      end)
    )
  end

  @doc """
  Called by the allocation worker after loading is deliberately finished.
  `attrs` may override the PO captured on the shippers.

  One session mints one pallet label. The claim is committed before GS1 is
  called, and the returned code is stored on the session before the pallet
  row is written, so a retry reuses that code.
  """
  def allocate_pallet_sscc(organization_id, session_id, attrs \\ %{}) do
    case claim_pallet_mint(organization_id, session_id) do
      {:ok, {:reuse, pallet}} -> {:ok, pallet}
      {:ok, {:finish, session}} -> finish_stored_pallet(session, attrs)
      {:ok, {:mint, session}} -> mint_claimed_pallet(session, attrs)
      {:ok, {:attention, reason}} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defp claim_pallet_mint(organization_id, session_id) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "pallet")
        decide_pallet_mint(session)
      end)
    )
  end

  defp decide_pallet_mint(%AggregationSession{manufacturer_pallet_id: id}) when is_integer(id) do
    {:reuse, Repo.get!(Pallet, id)}
  end

  defp decide_pallet_mint(%AggregationSession{allocated_sscc: code} = session)
       when is_binary(code) and code != "" do
    {:finish, session}
  end

  defp decide_pallet_mint(%AggregationSession{status: "needs_attention"}) do
    Repo.rollback({:error, :not_actionable})
  end

  defp decide_pallet_mint(
         %AggregationSession{status: "awaiting_sscc", mint_claimed_at: %DateTime{} = claimed_at} =
           session
       ) do
    if stale_mint_claim?(claimed_at) do
      session |> Ecto.Changeset.change(status: "needs_attention") |> Repo.update!()
      {:attention, :reconciliation_required}
    else
      Repo.rollback({:error, :not_actionable})
    end
  end

  defp decide_pallet_mint(%AggregationSession{status: "awaiting_sscc"} = session) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    updated =
      session
      |> Ecto.Changeset.change(mint_claimed_at: now)
      |> Repo.update!()

    {:mint, updated}
  end

  defp decide_pallet_mint(%AggregationSession{}), do: Repo.rollback({:error, :not_actionable})

  defp stale_mint_claim?(%DateTime{} = claimed_at) do
    DateTime.compare(
      claimed_at,
      DateTime.add(DateTime.utc_now(), -@sscc_lease_timeout_seconds, :second)
    ) == :lt
  end

  defp mint_claimed_pallet(session, attrs) do
    attrs = stringify_keys(attrs)
    shippers = captured_shippers(session.organization_id, session.id)

    with {:ok, pallet_attrs, _params} <-
           Manufacturing.pallet_context(session.organization_id, shippers, attrs),
         {:ok, code} <- request_pallet_code(session, shippers),
         {:ok, session} <- remember_allocated_sscc(session, code),
         :ok <- Organizations.invalidate_serialisation_balance(session.organization_id) do
      persist_allocated_pallet(session, session.allocated_sscc, pallet_attrs)
    else
      {:error, :unavailable} ->
        mark_pallet_needs_attention(session)

      {:error, reason} ->
        release_pallet_mint_claim(session)
        Logger.warning("pallet allocate failed session=#{session.id} reason=#{inspect(reason)}")
        {:error, reason}
    end
  end

  defp finish_stored_pallet(session, attrs) do
    attrs = stringify_keys(attrs)
    shippers = captured_shippers(session.organization_id, session.id)

    with {:ok, pallet_attrs, _params} <-
           Manufacturing.pallet_context(session.organization_id, shippers, attrs) do
      persist_allocated_pallet(session, session.allocated_sscc, pallet_attrs)
    end
  end

  defp request_pallet_code(session, shippers) do
    Manufacturing.mint_pallet_sscc(
      shippers,
      %{},
      Organizations.gs1_api_key(session.organization_id)
    )
  end

  defp remember_allocated_sscc(session, code) do
    {count, _} =
      Repo.update_all(
        from(s in AggregationSession,
          where:
            s.id == ^session.id and s.organization_id == ^session.organization_id and
              is_nil(s.allocated_sscc)
        ),
        set: [allocated_sscc: code]
      )

    if count == 1 do
      {:ok, %{session | allocated_sscc: code}}
    else
      case Repo.get!(AggregationSession, session.id) do
        %{allocated_sscc: stored} when is_binary(stored) and stored != "" ->
          {:ok, %{session | allocated_sscc: stored}}

        _missing ->
          {:error, :unavailable}
      end
    end
  end

  defp persist_allocated_pallet(session, code, pallet_attrs) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(session.organization_id, session.id, "pallet")

        cond do
          is_integer(session.manufacturer_pallet_id) ->
            Repo.get!(Pallet, session.manufacturer_pallet_id)

          session.status not in ["awaiting_sscc", "needs_attention"] ->
            Repo.rollback({:error, :not_actionable})

          true ->
            code = stored_pallet_code(session, code)
            now = DateTime.utc_now() |> DateTime.truncate(:second)

            pallet =
              %Pallet{organization_id: session.organization_id}
              |> Pallet.changeset(
                Map.merge(pallet_attrs, %{
                  "code" => code,
                  "status" => "awaiting_verification",
                  "allocated_at" => now,
                  "label_prepared_at" => now
                })
              )
              |> Repo.insert!()

            session
            |> AggregationSession.changeset(%{
              status: "awaiting_label_verification",
              manufacturer_pallet_id: pallet.id
            })
            |> Repo.update!()

            pallet
        end
      end)
    )
  end

  defp stored_pallet_code(%{allocated_sscc: stored}, _code)
       when is_binary(stored) and stored != "",
       do: stored

  defp stored_pallet_code(_session, code), do: code

  defp mark_pallet_needs_attention(session) do
    {count, _} =
      Repo.update_all(
        from(s in AggregationSession,
          where:
            s.id == ^session.id and s.organization_id == ^session.organization_id and
              s.status == "awaiting_sscc" and is_nil(s.manufacturer_pallet_id)
        ),
        set: [status: "needs_attention"]
      )

    if count == 1, do: {:error, :reconciliation_required}, else: {:error, :unavailable}
  end

  defp release_pallet_mint_claim(session) do
    Repo.update_all(
      from(s in AggregationSession,
        where:
          s.id == ^session.id and s.organization_id == ^session.organization_id and
            s.status == "awaiting_sscc" and is_nil(s.allocated_sscc) and
            is_nil(s.manufacturer_pallet_id)
      ),
      set: [mint_claimed_at: nil]
    )

    :ok
  end

  def verify_pallet_parent(organization_id, session_id, raw_identifier) do
    unwrap_transaction(
      Repo.transaction(fn ->
        session = locked_session!(organization_id, session_id, "pallet")
        ensure_status!(session, "awaiting_label_verification")

        pallet =
          Repo.get_by!(Pallet,
            id: session.manufacturer_pallet_id,
            organization_id: organization_id
          )

        if parse_sscc!(raw_identifier) != pallet.code,
          do: Repo.rollback({:error, :parent_mismatch})

        shippers = captured_shippers(organization_id, session.id)

        if Enum.any?(shippers, & &1.manufacturer_pallet_id),
          do: Repo.rollback({:error, :already_aggregated})

        now = DateTime.utc_now() |> DateTime.truncate(:second)

        Repo.update_all(
          from(s in ShipperSscc,
            where:
              s.organization_id == ^organization_id and
                s.id in ^Enum.map(shippers, & &1.id)
          ),
          set: [manufacturer_pallet_id: pallet.id]
        )

        pallet
        |> Ecto.Changeset.change(
          status: "completed",
          verified_at: now,
          completed_at: now,
          trackiq_status: "pending"
        )
        |> Repo.update!()

        session
        |> AggregationSession.changeset(%{
          status: "completed",
          parent_verified_at: now,
          completed_at: now
        })
        |> Repo.update!()

        pack_result =
          Epcis.record_manufacturer_pallet_pack(
            organization_id,
            pallet,
            shippers,
            pallet.from_gln
          )

        ensure_epcis_recorded!(pack_result)

        %{session_id: session.id, pallet_id: pallet.id, status: "completed"}
      end)
    )
  end

  @doc "Checks that every shipper on a pallet session was packed at the given origin."
  def ensure_session_origin(organization_id, session_id, origin_gln) do
    organization_id
    |> captured_shippers(session_id)
    |> Enum.all?(&(String.trim(&1.from_gln || "") == origin_gln))
    |> if(do: :ok, else: {:error, :different_origin})
  end

  # Retrieval ---------------------------------------------------------------

  def get_session(organization_id, session_id) do
    Repo.one(
      from s in AggregationSession,
        where: s.organization_id == ^organization_id and s.id == ^session_id,
        preload: [items: [:serial, :shipper_sscc], batch: :product, shipper_sscc: [], pallet: []]
    )
  end

  @doc """
  Operational context for a batch, shared by the web UI and mobile API.

  These are derived values only. The authoritative transitions still live in
  `prepare_shippers/3` and the session functions.
  """
  def batch_aggregation_context(organization_id, %Batch{} = batch) do
    operation = latest_generation_operation(organization_id, batch.id)
    allocated = count_batch_shippers(organization_id, batch.id)
    available = available_shipper_count(organization_id, batch.id)
    missing_prerequisites? = not shipper_request_possible?(batch)
    method = batch.shipper_preparation_method
    serials_ready? = serialization_completed?(operation)

    %{
      serialization_completed: serials_ready?,
      preparation_method: method,
      sscc_allocation_status: operation && operation.sscc_allocation_status,
      sscc_quantity: operation && operation.sscc_quantity,
      allocated_shipper_count: allocated,
      available_shipper_count: available,
      sscc_prerequisites_missing: missing_prerequisites?,
      aggregation_eligible:
        serials_ready? and method == "during_packing" and
          (available > 0 or not missing_prerequisites?)
    }
  end

  def batch_aggregation_context(organization_id, batch_id) when is_integer(batch_id) do
    batch = Repo.get_by!(Batch, id: batch_id, organization_id: organization_id)
    batch_aggregation_context(organization_id, batch)
  end

  defp serialization_completed?(nil), do: false
  defp serialization_completed?(operation), do: operation.serial_allocation_status == "completed"

  @doc "Derived session state for clients; never used to authorize a transition."
  def session_aggregation_context(organization_id, %AggregationSession{} = session) do
    expected_parent = expected_parent_sscc(organization_id, session)
    allocation_status = session_allocation_status(organization_id, session)
    captured = session_item_count(session.id)

    %{
      capacity_reached:
        is_integer(session.expected_item_count) and captured >= session.expected_item_count,
      captured_item_count: captured,
      allocation_status: allocation_status,
      label_ready: expected_parent not in [nil, ""],
      expected_parent_sscc: expected_parent,
      parent_verification_pending: session.status == "awaiting_label_verification",
      shipper_status: session.shipper_sscc && session.shipper_sscc.status,
      shipper_blocked_reason: session.shipper_sscc && session.shipper_sscc.blocked_reason
    }
  end

  defp expected_parent_sscc(organization_id, session) do
    parent_sscc = session.shipper_sscc && session.shipper_sscc.code
    pallet_sscc = session.pallet && session.pallet.code

    parent_sscc || pallet_sscc || awaiting_sscc_parent(organization_id, session)
  end

  defp awaiting_sscc_parent(_organization_id, %AggregationSession{status: status})
       when status != "awaiting_sscc",
       do: nil

  defp awaiting_sscc_parent(_organization_id, %AggregationSession{manufacturer_batch_id: nil}),
    do: nil

  defp awaiting_sscc_parent(organization_id, session) do
    available_shipper_code(organization_id, session.manufacturer_batch_id)
  end

  defp session_allocation_status(_organization_id, %AggregationSession{status: status})
       when status in ["awaiting_label_verification", "completed"],
       do: "completed"

  defp session_allocation_status(_organization_id, %AggregationSession{status: status})
       when status in ["reconciliation_required", "needs_attention"],
       do: "needs_attention"

  defp session_allocation_status(
         organization_id,
         %AggregationSession{status: "awaiting_sscc"} = session
       ) do
    operation =
      if is_nil(session.manufacturer_batch_id),
        do: nil,
        else: latest_generation_operation(organization_id, session.manufacturer_batch_id)

    if operation &&
         operation.sscc_allocation_status in ["reconciliation_required", "needs_attention"],
       do: "needs_attention",
       else: "pending"
  end

  defp session_allocation_status(_organization_id, _session), do: "not_required"

  defp serialized_exists do
    from o in GenerationOperation,
      where:
        o.manufacturer_batch_id == parent_as(:batch).id and
          o.serial_allocation_status == "completed",
      select: true
  end

  @doc """
  Batches the mobile packer can work on, newest first: prepared or
  aggregating serialized batches that still have loose serials (available
  and not in a shipper) or an open shipper session. Each batch gets a
  virtual `:loose_count`.
  """
  def list_active_batches(organization_id) do
    serialized = serialized_exists()

    loose =
      from s in Serial,
        where:
          s.manufacturer_batch_id == parent_as(:batch).id and s.status == "available" and
            is_nil(s.manufacturer_shipper_sscc_id),
        select: count(s.id)

    open_session =
      from a in AggregationSession,
        where:
          a.manufacturer_batch_id == parent_as(:batch).id and a.session_type == "shipper" and
            a.status not in ["completed", "cancelled"],
        select: true

    from(b in Batch,
      as: :batch,
      where:
        b.organization_id == ^organization_id and b.status in ["prepared", "aggregating"] and
          exists(serialized),
      select: {b, subquery(loose)},
      order_by: [desc: b.inserted_at, desc: b.id]
    )
    |> Repo.all()
    |> Enum.filter(fn {b, loose_count} ->
      loose_count > 0 or open_shipper_session?(b.id, open_session)
    end)
    |> Enum.map(fn {b, loose_count} -> %{b | loose_count: loose_count} end)
    |> Repo.preload(:product)
  end

  defp open_shipper_session?(batch_id, open_session) do
    Repo.exists?(from(b in Batch, as: :batch, where: b.id == ^batch_id and exists(open_session)))
  end

  @doc """
  Lists batches prepared for shipper aggregation or already being packed.

  Serialized batches that have not been prepared are intentionally excluded;
  those belong in batch inventory until they are prepared for shipper packing.
  Completed batches are omitted here and counted by
  `count_completed_shipper_aggregation_batches/1`.

  Packed and generated totals come from the serial rows of the listed batches.
  Stored counters are not used: they can disagree with those rows. Written-off
  serials are counted with them.
  """
  def list_shipper_aggregation_batches(organization_id) do
    rows =
      organization_id
      |> shipper_aggregation_batch_query()
      |> where([b], b.status in ["prepared", "aggregating"])
      |> join(:inner, [b], p in assoc(b, :product))
      |> order_by([b], desc: b.inserted_at, desc: b.id)
      |> select([b, p], %{
        batch: b,
        product: p,
        generated_count: b.issued_count,
        packed_count: b.packed_count,
        written_off_count: 0
      })
      |> Repo.all()

    batch_ids = Enum.map(rows, & &1.batch.id)
    written_off = aggregation_written_off_counts(organization_id, batch_ids)
    recounted = aggregation_serial_counts(organization_id, batch_ids)

    Enum.map(rows, fn row ->
      counts = Map.get(recounted, row.batch.id, %{generated_count: 0, packed_count: 0})

      row
      |> Map.put(:written_off_count, Map.get(written_off, row.batch.id, 0))
      |> Map.merge(counts)
    end)
  end

  @doc """
  How many prepared shipper batches for this organization are already completed.

  Used with `list_shipper_aggregation_batches/1` so the aggregation page can
  tell "everything is packed" from "nothing has been prepared" without loading
  historical batches or their serials.
  """
  def count_completed_shipper_aggregation_batches(organization_id) do
    organization_id
    |> shipper_aggregation_batch_query()
    |> where([b], b.status == "completed")
    |> select([b], count(b.id))
    |> Repo.one()
  end

  defp shipper_aggregation_batch_query(organization_id) do
    serialized = serialized_exists()

    from b in Batch,
      as: :batch,
      where:
        b.organization_id == ^organization_id and
          (b.shipper_preparation_method == "during_packing" or
             (is_nil(b.shipper_preparation_method) and
                not coalesce(b.shipper_labels_requested, false))) and
          exists(serialized)
  end

  defp aggregation_written_off_counts(_organization_id, []), do: %{}

  defp aggregation_written_off_counts(organization_id, batch_ids) do
    Serial
    |> where(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_batch_id in ^batch_ids and
        is_nil(s.manufacturer_shipper_sscc_id) and s.status in ["damaged", "unused"]
    )
    |> group_by([s], s.manufacturer_batch_id)
    |> select([s], {s.manufacturer_batch_id, count(s.manufacturer_batch_id)})
    |> Repo.all()
    |> Map.new()
  end

  defp aggregation_serial_counts(organization_id, batch_ids) do
    organization_id
    |> Manufacturing.serial_progress_counts(batch_ids)
    |> Map.new(fn {id, %{issued: issued, packed: packed}} ->
      {id, %{generated_count: issued, packed_count: packed}}
    end)
  end

  def latest_generation_operation(organization_id, batch_id) do
    Repo.one(
      from o in GenerationOperation,
        where: o.organization_id == ^organization_id and o.manufacturer_batch_id == ^batch_id,
        order_by: [desc: o.id],
        limit: 1
    )
  end

  def session_summary(session_id) do
    session = Repo.get!(AggregationSession, session_id)

    %{
      id: session.id,
      session_type: session.session_type,
      status: session.status,
      expected_item_count: session.expected_item_count,
      captured_item_count: session_item_count(session.id),
      shipper_sscc_id: session.manufacturer_shipper_sscc_id,
      pallet_id: session.manufacturer_pallet_id
    }
  end

  @doc "Number of final shipper labels saved for a generation operation."
  def generated_shipper_count(operation_id), do: count_generated_shippers(operation_id)

  @doc "Generated shippers in assignment order, each with its serial labels in order."
  def generated_shipper_sets(organization_id, batch_id) do
    shippers =
      Repo.all(
        from s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where:
            s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id and
              not is_nil(s.generation_operation_id),
          order_by: [asc: s.shipper_index, asc: s.id],
          select: s
      )

    shippers
    |> Enum.map(fn shipper ->
      serials =
        case shipper.packed_serials do
          values when is_list(values) and values != [] -> values
          _other -> linked_shipper_serials(organization_id, shipper.id)
        end

      %{shipper: shipper, serials: Enum.map(serials, &%{serial: &1})}
    end)
  end

  # Internal helpers --------------------------------------------------------

  defp insert_new_batch!(organization_id, product_id, attrs) do
    changeset =
      Batch.changeset(
        %Batch{organization_id: organization_id, manufacturer_product_id: product_id},
        attrs
      )

    batch_no = Ecto.Changeset.get_field(changeset, :batch_no)

    changeset =
      if Manufacturing.find_batch_by_number(organization_id, product_id, batch_no) do
        Ecto.Changeset.add_error(changeset, :batch_no, "already exists for this product",
          validation: :duplicate_batch_number
        )
      else
        changeset
      end

    case Repo.insert(changeset) do
      {:ok, batch} -> batch
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp unwrap_transaction({:ok, value}), do: {:ok, value}
  defp unwrap_transaction({:error, {:error, reason}}), do: {:error, reason}
  defp unwrap_transaction(error), do: error

  defp ensure_epcis_recorded!({:ok, _result}), do: :ok

  defp ensure_epcis_recorded!({:error, {:epcis_unbuildable, _reason}} = error),
    do: Repo.rollback(error)

  defp ensure_epcis_recorded!({:error, reason}),
    do: Repo.rollback({:epcis_unbuildable, reason})

  defp rejected_gs1_note(kind, {:invalid, message}) when is_binary(message) do
    "#{gs1_label(kind)} rejected the request: #{message}"
  end

  defp rejected_gs1_note(kind, reason) do
    suffix =
      case reason do
        :unconfigured -> "the GS1 API key is not configured"
        reason when reason in [:unauthorized, :forbidden] -> "GS1 did not allow this request"
        :not_found -> "GS1 does not recognise this product"
        _other -> "the request was rejected"
      end

    "#{gs1_label(kind)} was not created: #{suffix}"
  end

  defp unexpected_response_note(kind, _reason),
    do: "#{gs1_label(kind)} response could not be used"

  defp gs1_label(:serial), do: "Serials"
  defp gs1_label(:shipper), do: "Shipper SSCC"

  defp normalize_batch_attrs(attrs) do
    attrs
    |> Map.new(fn {k, v} -> {if(is_binary(k), do: String.to_existing_atom(k), else: k), v} end)
    |> Map.update!(:pack_quantity, &parse_integer!/1)
    |> Map.update!(:packs_per_shipper, &parse_integer!/1)
    |> then(fn values ->
      Map.put(
        values,
        :expected_shipper_count,
        div(values.pack_quantity + values.packs_per_shipper - 1, values.packs_per_shipper)
      )
    end)
  end

  defp parse_integer!(value) when is_integer(value), do: value
  defp parse_integer!(value) when is_binary(value), do: String.to_integer(value)

  defp parse_boolean(true), do: true
  defp parse_boolean("true"), do: true
  defp parse_boolean("1"), do: true
  defp parse_boolean(1), do: true
  defp parse_boolean(_value), do: false

  defp shipper_request_possible?(batch),
    do:
      valid_gln?(batch_value(batch, :from_gln)) and
        (valid_gln?(batch_value(batch, :to_gln)) or
           ThamaniDawa.Manufacturing.Destination.address?(batch))

  defp batch_value(batch, key) when is_atom(key),
    do: Map.get(batch, key) || Map.get(batch, Atom.to_string(key))

  defp valid_gln?(gln) when is_binary(gln), do: Regex.match?(~r/^\d{13}$/, gln)
  defp valid_gln?(_gln), do: false

  defp serial_values(%{"primary_datamatrices" => values}) when is_list(values) do
    serials = Enum.map(values, &Map.get(&1, "serial"))

    {:ok, serials |> Enum.reject(&is_nil/1) |> Enum.uniq()}
  end

  defp serial_values(_), do: {:error, :missing_serials}

  defp persist_serials!(operation, values) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    rows =
      Enum.map(
        values,
        &%{
          organization_id: operation.organization_id,
          manufacturer_product_id: operation.manufacturer_product_id,
          manufacturer_batch_id: operation.manufacturer_batch_id,
          serial: &1,
          inserted_at: now,
          updated_at: now
        }
      )

    {inserted, _} =
      Repo.insert_all(Serial, rows,
        on_conflict: :nothing,
        conflict_target: [:manufacturer_product_id, :serial]
      )

    if inserted > 0 do
      from(b in Batch, where: b.id == ^operation.manufacturer_batch_id)
      |> Repo.update_all(inc: [issued_count: inserted])
    end

    Repo.all(
      from s in Serial,
        where: s.manufacturer_batch_id == ^operation.manufacturer_batch_id and s.serial in ^values
    )
  end

  defp persist_available_shipper!(operation, code, payload) do
    batch = operation.batch
    product = operation.product
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    serials = Map.get(payload, "serials", [])

    shipper =
      %ShipperSscc{organization_id: operation.organization_id}
      |> ShipperSscc.changeset(%{
        code: code,
        gtin: product.gtin,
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
        status: "available",
        allocated_at: now
      })
      |> Repo.insert!()

    %SsccBatch{}
    |> SsccBatch.changeset(%{
      manufacturer_shipper_sscc_id: shipper.id,
      manufacturer_batch_id: batch.id
    })
    |> Repo.insert!()

    shipper
  end

  defp count_batch_shippers(organization_id, batch_id),
    do:
      Repo.aggregate(
        from(s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where: s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id
        ),
        :count
      )

  defp available_shipper_count(organization_id, batch_id),
    do:
      Repo.aggregate(
        from(s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where:
            s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id and
              s.status == "available"
        ),
        :count
      )

  defp available_shipper!(organization_id, batch_id),
    do:
      Repo.one!(
        from s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where:
            s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id and
              s.status == "available",
          order_by: [asc: s.id],
          limit: 1,
          lock: "FOR UPDATE"
      )

  defp available_shipper_code(organization_id, batch_id),
    do:
      Repo.one(
        from s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where:
            s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id and
              s.status == "available",
          order_by: [asc: s.id],
          limit: 1,
          select: s.code
      )

  defp latest_generation_operation!(organization_id, batch_id),
    do:
      Repo.one!(
        from o in GenerationOperation,
          where: o.organization_id == ^organization_id and o.manufacturer_batch_id == ^batch_id,
          order_by: [desc: o.id],
          limit: 1,
          lock: "FOR UPDATE"
      )

  defp ensure_serialization_completed!(organization_id, batch_id) do
    if Repo.exists?(
         from o in GenerationOperation,
           where:
             o.organization_id == ^organization_id and o.manufacturer_batch_id == ^batch_id and
               o.serial_allocation_status == "completed"
       ),
       do: :ok,
       else: Repo.rollback({:error, :serialization_not_completed})
  end

  defp ensure_batch_ready!(%Batch{shipper_labels_requested: true}),
    do: Repo.rollback({:error, :prepacked_batch})

  defp ensure_batch_ready!(%Batch{status: status}) when status in ["prepared", "aggregating"],
    do: :ok

  defp ensure_batch_ready!(_), do: Repo.rollback({:error, :batch_not_ready})

  defp ensure_batch_not_completed!(%Batch{manufacturing_completed_at: completed_at})
       when not is_nil(completed_at),
       do: Repo.rollback(:batch_completed)

  defp ensure_batch_not_completed!(_batch), do: :ok

  defp ensure_serial_available!(%Serial{status: "available"}), do: :ok

  defp ensure_serial_available!(_serial), do: Repo.rollback({:error, :serial_not_available})

  defp ensure_preparation_selected!("during_packing"), do: :ok

  defp ensure_preparation_selected!(_),
    do: Repo.rollback({:error, :shipper_preparation_required})

  defp ensure_status!(%AggregationSession{status: status}, expected) when status == expected,
    do: :ok

  defp ensure_status!(_, _), do: Repo.rollback({:error, :invalid_session_stage})

  defp ensure_no_active_session!(organization_id, type, batch_id, owner \\ :any) do
    query =
      from s in AggregationSession,
        where:
          s.organization_id == ^organization_id and s.session_type == ^type and
            s.status in ^@active_session_statuses

    query =
      if is_nil(batch_id),
        do: query,
        else: where(query, [s], s.manufacturer_batch_id == ^batch_id)

    query =
      case owner do
        :any -> query
        :web -> where(query, [s], is_nil(s.partner_integration_id))
        {:partner, id} -> where(query, [s], s.partner_integration_id == ^id)
      end

    if Repo.exists?(query), do: Repo.rollback({:error, :active_session_exists}), else: :ok
  end

  defp active_session(organization_id, type, batch_id, shipper_id, method) do
    query =
      from s in AggregationSession,
        where:
          s.organization_id == ^organization_id and s.session_type == ^type and
            s.status in ^@active_session_statuses and s.preparation_method == ^method,
        order_by: [desc: s.id],
        limit: 1

    query =
      if is_nil(batch_id),
        do: query,
        else: where(query, [s], s.manufacturer_batch_id == ^batch_id)

    query =
      if is_nil(shipper_id),
        do: query,
        else: where(query, [s], s.manufacturer_shipper_sscc_id == ^shipper_id)

    Repo.one(query)
  end

  defp locked_shipper!(organization_id, shipper_id),
    do:
      Repo.one!(
        from s in ShipperSscc,
          where: s.id == ^shipper_id and s.organization_id == ^organization_id,
          lock: "FOR UPDATE"
      )

  defp locked_session!(organization_id, session_id, type),
    do:
      Repo.one!(
        from s in AggregationSession,
          where:
            s.id == ^session_id and s.organization_id == ^organization_id and
              s.session_type == ^type,
          lock: "FOR UPDATE"
      )

  defp session_items!(id, kind),
    do:
      Repo.all(
        from i in AggregationSessionItem,
          where:
            i.manufacturer_aggregation_session_id == ^id and
              not is_nil(
                field(
                  i,
                  ^if(kind == :serial,
                    do: :manufacturer_serial_id,
                    else: :manufacturer_shipper_sscc_id
                  )
                )
              )
      )

  defp session_item_count(id),
    do:
      Repo.aggregate(
        from(i in AggregationSessionItem, where: i.manufacturer_aggregation_session_id == ^id),
        :count
      )

  defp advance_shipper_when_full!(session) do
    count = session_item_count(session.id)
    if count > session.expected_item_count, do: Repo.rollback({:error, :capacity_reached})

    if count == session.expected_item_count do
      session
      |> AggregationSession.changeset(%{status: "awaiting_sscc"})
      |> Repo.update!()

      session_summary(session.id)
    else
      session_summary(session.id)
    end
  end

  defp parse_product_identifier!(raw) do
    case GS1Decoder.parse(raw) do
      {:ok, %{gtin: gtin, serial: serial} = identifier}
      when not is_nil(gtin) and not is_nil(serial) ->
        identifier

      _ ->
        Repo.rollback({:error, :invalid_product_identifier})
    end
  end

  defp scan_serial(raw) do
    case GS1Decoder.parse(raw) do
      {:ok, %{serial: serial}} when is_binary(serial) and serial != "" -> serial
      _ -> raw |> to_string() |> String.trim()
    end
  end

  defp ensure_product_identifier!(identifier, batch) do
    product = batch.product

    if normalize_gtin(identifier.gtin) != normalize_gtin(product.gtin) or
         (identifier.batch_no && identifier.batch_no != batch.batch_no),
       do: Repo.rollback({:error, :wrong_product_or_batch})
  end

  defp verification_product!(organization_id, session, _shipper) do
    Repo.one(
      from p in Product,
        join: b in Batch,
        on: b.manufacturer_product_id == p.id,
        where:
          p.organization_id == ^organization_id and b.organization_id == ^organization_id and
            b.id == ^session.manufacturer_batch_id
    ) || Repo.rollback({:error, :product_not_found})
  end

  defp scan_captured?(session_id, serial_id) do
    Repo.exists?(
      from item in AggregationSessionItem,
        where:
          item.manufacturer_aggregation_session_id == ^session_id and
            item.manufacturer_serial_id == ^serial_id
    )
  end

  defp ensure_serial_not_reserved!(organization_id, %Serial{} = serial) do
    ensure_serial_available!(serial)

    linked = reserved_shipper_code(organization_id, serial)
    in_session = serial_in_active_preparation_session?(organization_id, serial)

    case linked || in_session do
      code when is_binary(code) -> Repo.rollback({:error, {:serial_reserved, code}})
      true -> Repo.rollback({:error, :serial_reserved})
      nil -> :ok
    end
  end

  defp reserved_shipper_code(organization_id, %Serial{} = serial) do
    Repo.one(
      from linked in Serial,
        join: shipper in ShipperSscc,
        on: shipper.id == linked.manufacturer_shipper_sscc_id,
        where:
          linked.organization_id == ^organization_id and linked.serial == ^serial.serial and
            linked.manufacturer_product_id == ^serial.manufacturer_product_id and
            shipper.status != "completed",
        select: shipper.code,
        limit: 1
    )
  end

  defp serial_in_active_preparation_session?(organization_id, %Serial{} = serial) do
    Repo.one(
      from item in AggregationSessionItem,
        join: session in AggregationSession,
        on: session.id == item.manufacturer_aggregation_session_id,
        join: scanned in Serial,
        on: scanned.id == item.manufacturer_serial_id,
        where:
          session.organization_id == ^organization_id and
            session.session_type == "shipper" and
            session.preparation_method == "during_packing" and
            session.status in ^@active_session_statuses and scanned.serial == ^serial.serial and
            scanned.manufacturer_product_id == ^serial.manufacturer_product_id,
        select: true,
        limit: 1
    )
  end

  defp normalize_gtin(gtin), do: gtin |> to_string() |> String.pad_leading(14, "0")

  defp parse_sscc!(raw) do
    case Manufacturing.parse_sscc(raw) do
      {:ok, code} -> code
      {:error, _reason} -> Repo.rollback({:error, :invalid_sscc})
    end
  end

  defp scan_error(changeset) do
    duplicate? =
      Keyword.has_key?(changeset.errors, :manufacturer_serial_id) or
        Keyword.has_key?(changeset.errors, :manufacturer_shipper_sscc_id)

    if duplicate?, do: {:error, :duplicate_scan}, else: {:error, :invalid_scan}
  end

  defp ensure_pallet_eligible!(organization_id, session, shipper, site_gln \\ nil) do
    first =
      case session && captured_shippers(organization_id, session.id) do
        [first | _] -> first
        _other -> shipper
      end

    destination_gln = first.to_gln
    origin_gln = site_gln || first.from_gln

    party_opts = [
      origin_gln: origin_gln,
      destination_gln: destination_gln,
      destination_shipper: first
    ]

    opts =
      if is_nil(session),
        do: party_opts,
        else: [{:session_id, session.id} | party_opts]

    case Manufacturing.pallet_shipper_eligibility(organization_id, shipper, opts) do
      :ok -> :ok
      {:error, reason} -> Repo.rollback({:error, reason})
    end
  end

  defp stringify_keys(attrs) do
    Map.new(attrs, fn
      {key, value} when is_binary(key) -> {key, value}
      {key, value} -> {Atom.to_string(key), value}
    end)
  end

  defp captured_shippers(organization_id, session_id),
    do:
      Repo.all(
        from s in ShipperSscc,
          join: i in AggregationSessionItem,
          on: i.manufacturer_shipper_sscc_id == s.id,
          join: session in AggregationSession,
          on: session.id == i.manufacturer_aggregation_session_id,
          where:
            s.organization_id == ^organization_id and
              session.organization_id == ^organization_id and
              i.manufacturer_aggregation_session_id == ^session_id,
          order_by: [asc: i.id]
      )
end
