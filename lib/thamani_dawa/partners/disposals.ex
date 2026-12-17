defmodule ThamaniDawa.Partners.Disposals do
  @moduledoc """
  Distributor stock write-offs and supplier returns over the Partner API.

  A partner request becomes an `InventoryDisposal` that is created, filled
  and **submitted for approval** in one step. Stock only leaves when an
  organization admin approves it in the portal, exactly as for a request
  raised by warehouse staff. Partners poll `GET /disposals/{id}` for the
  outcome.

  Kinds: `expiry` (whole remaining quantity of lots past their date) and
  `supplier_return` (any quantity of lots with a recorded supplier).
  """

  import Ecto.Query

  alias ThamaniDawa.{InventoryDisposals, Partners, Repo}
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Distributor.Inbound
  alias ThamaniDawa.InventoryDisposals.InventoryDisposal
  alias ThamaniDawa.Partners.{Idempotency, Integration}

  @kinds %{"expiry" => :expiry, "supplier_return" => :returned}
  @max_items 200
  @max_text 1000

  def create(%Integration{role: :distributor} = integration, key, params) do
    with {:ok, site} <- Partners.fetch_site(integration, params["site_gln"]),
         {:ok, attrs} <- validate(params) do
      Idempotency.execute(integration, site, "disposal.create", key, params, fn ->
        with {:ok, actor_id} <- Inbound.receipt_actor_id(integration.organization_id),
             {:ok, disposal} <- open(integration, site, attrs, actor_id),
             :ok <- add_items(integration, site, disposal, attrs.items),
             {:ok, submitted} <-
               InventoryDisposals.submit_disposal(
                 integration.organization_id,
                 disposal.id,
                 actor_id
               ) do
          {:ok, 201, %{"data" => public(fetch!(integration, submitted.id))},
           "/partner/v1/disposals/#{submitted.id}"}
        else
          {:error, :account_inactive} -> {:error, {:state_conflict, :account_inactive}}
          {:error, reason} -> Repo.rollback(reason)
        end
      end)
    end
  end

  def create(_integration, _key, _params), do: {:error, :forbidden}

  def fetch(%Integration{role: :distributor} = integration, raw_id) do
    with {id, ""} <- Integer.parse(to_string(raw_id)),
         %InventoryDisposal{} = disposal <- get(integration, id) do
      {:ok, public(disposal)}
    else
      _ -> {:error, :not_found}
    end
  end

  def fetch(_integration, _id), do: {:error, :not_found}

  defp open(integration, site, attrs, actor_id) do
    InventoryDisposals.create_disposal(integration.organization_id, %{
      site_id: site.id,
      kind: attrs.kind,
      inventory_type: :medicine,
      reason: attrs.reason,
      notes: attrs.notes,
      requested_by_id: actor_id
    })
  end

  defp add_items(integration, site, disposal, items) do
    items
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {%{batch_id: batch_id, quantity: quantity}, index}, :ok ->
      batch =
        Repo.one(
          from b in Batch,
            where:
              b.id == ^batch_id and b.organization_id == ^integration.organization_id and
                b.site_id == ^site.id and b.status == :active,
            lock: "FOR UPDATE"
        )

      result =
        cond do
          is_nil(batch) ->
            {:error,
             {:validation, "items.#{index}.batch_id", "No active lot with this id at the site."}}

          quantity > batch.remaining_quantity ->
            {:error,
             {:validation, "items.#{index}.quantity",
              "Only #{batch.remaining_quantity} units remain."}}

          true ->
            InventoryDisposals.add_item(disposal, batch, quantity)
        end

      case result do
        {:ok, _item} -> {:cont, :ok}
        {:error, {:validation, _, _} = error} -> {:halt, {:error, error}}
        {:error, reason} -> {:halt, {:error, item_error(reason, index)}}
      end
    end)
  end

  defp item_error(:not_expired, i),
    do: {:validation, "items.#{i}.batch_id", "This lot has not expired."}

  defp item_error(:partial_expiry, i),
    do:
      {:validation, "items.#{i}.quantity",
       "An expiry write-off takes the whole remaining quantity."}

  defp item_error(:no_supplier, i),
    do: {:validation, "items.#{i}.batch_id", "This lot has no recorded supplier to return to."}

  defp item_error({:already_pending, disposal_id}, i),
    do: {:state_conflict, :pending_disposal, %{item: "items.#{i}", disposal_id: disposal_id}}

  defp item_error(%Ecto.Changeset{} = changeset, _i), do: changeset
  defp item_error(_reason, i), do: {:validation, "items.#{i}", "This item cannot be added."}

  defp validate(params) do
    with {:ok, kind} <- kind(params["kind"]),
         {:ok, items} <- items(params["items"]),
         {:ok, reason} <- text("reason", params["reason"]),
         {:ok, notes} <- text("notes", params["notes"]) do
      {:ok, %{kind: kind, items: items, reason: reason, notes: notes}}
    end
  end

  defp kind(value) do
    case Map.fetch(@kinds, value) do
      {:ok, kind} -> {:ok, kind}
      :error -> {:error, {:validation, "kind", "Use expiry or supplier_return."}}
    end
  end

  defp items(items) when is_list(items) and length(items) in 1..@max_items do
    items
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn
      {%{"batch_id" => id, "quantity" => qty}, _i}, {:ok, acc}
      when is_integer(id) and is_integer(qty) and qty > 0 ->
        {:cont, {:ok, [%{batch_id: id, quantity: qty} | acc]}}

      {_item, i}, _acc ->
        {:halt,
         {:error,
          {:validation, "items.#{i}", "Send an integer batch_id and a positive quantity."}}}
    end)
    |> case do
      {:ok, parsed} ->
        parsed = Enum.reverse(parsed)

        if Enum.uniq_by(parsed, & &1.batch_id) == parsed,
          do: {:ok, parsed},
          else: {:error, {:validation, "items", "Each lot may appear once."}}

      error ->
        error
    end
  end

  defp items(_items),
    do: {:error, {:validation, "items", "Send 1 to #{@max_items} items."}}

  defp text(_field, nil), do: {:ok, nil}

  defp text(_field, value) when is_binary(value) and byte_size(value) <= @max_text,
    do: {:ok, value}

  defp text(field, _value),
    do: {:error, {:validation, field, "Use text up to #{@max_text} bytes."}}

  defp get(integration, id) do
    site_ids = Enum.map(Partners.list_sites(integration), & &1.id)

    Repo.one(
      from d in InventoryDisposal,
        where: d.id == ^id and d.organization_id == ^integration.organization_id,
        where: d.site_id in ^site_ids,
        preload: [:site, items: :batch]
    )
  end

  defp fetch!(integration, id), do: get(integration, id)

  defp public(disposal) do
    %{
      "id" => disposal.id,
      "kind" => if(disposal.kind == :returned, do: "supplier_return", else: "expiry"),
      "status" => Atom.to_string(disposal.status),
      "site_gln" => disposal.site.gln,
      "reason" => disposal.reason,
      "rejection_reason" => disposal.rejection_reason,
      "approved_at" => disposal.approved_at && DateTime.to_iso8601(disposal.approved_at),
      "items" =>
        Enum.map(disposal.items, fn item ->
          %{
            "batch_id" => item.batch_id,
            "lot" => item.batch.batch_no,
            "quantity" => item.quantity
          }
        end)
    }
    |> Map.merge(ThamaniDawa.Partners.stamps(disposal))
  end
end
