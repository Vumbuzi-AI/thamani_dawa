defmodule ThamaniDawa.CustomerReturns do
  @moduledoc """
  Customer returns — stock physically coming back into the warehouse from
  a customer (wrong item, damage in transit, overstock), the inbound
  counterpart to `ThamaniDawa.InventoryDisposals`' outbound supplier
  return. A return never decrements anything; completing it always
  creates new `Batch` rows, in a zone/status determined by the
  inspector-assigned `condition` on each item.

  Workflow: `draft` (items added) -> `received` (physically back in the
  warehouse) -> `inspected` (every item given a condition) -> `completed`
  (batches created, EPCIS receiving event fired).
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.CustomerReturns.CustomerReturn
  alias ThamaniDawa.CustomerReturns.CustomerReturnAttachment
  alias ThamaniDawa.CustomerReturns.CustomerReturnItem
  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor.Shipment
  alias ThamaniDawa.Epcis
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Uploads

  @doc false
  def create_return(%Scope{} = scope, organization_id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      create_return(organization_id, attrs)
    end
  end

  @doc false
  def customer_for_shipment(%Scope{} = scope, organization_id, %Shipment{} = shipment)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      customer_for_shipment(organization_id, shipment)
    end
  end

  @doc false
  def store_attachment!(
        %Scope{} = scope,
        %CustomerReturn{} = customer_return,
        tmp_path,
        entry,
        uploaded_by_id
      )
      when scope.organization_id == customer_return.organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      store_attachment!(customer_return, tmp_path, entry, uploaded_by_id)
    end
  end

  @doc false
  def add_item(%Scope{} = scope, %CustomerReturn{} = customer_return, attrs)
      when scope.organization_id == customer_return.organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      add_item(customer_return, attrs)
    end
  end

  @doc false
  def remove_item(%Scope{} = scope, %CustomerReturnItem{} = item)
      when scope.organization_id == item.organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      remove_item(item)
    end
  end

  @doc false
  def mark_received(%Scope{} = scope, %CustomerReturn{} = customer_return, received_by_id)
      when scope.organization_id == customer_return.organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      mark_received(customer_return, received_by_id)
    end
  end

  @doc false
  def set_item_condition(%Scope{} = scope, %CustomerReturnItem{} = item, condition)
      when scope.organization_id == item.organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      set_item_condition(item, condition)
    end
  end

  @doc false
  def mark_inspected(%Scope{} = scope, %CustomerReturn{} = customer_return)
      when scope.organization_id == customer_return.organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      mark_inspected(customer_return)
    end
  end

  @doc false
  def complete_return(%Scope{} = scope, organization_id, return_id, inspector_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      complete_return(organization_id, return_id, inspector_id)
    end
  end

  @doc "Lists all customer returns for an organization, newest first."
  def list_returns(organization_id) do
    Repo.all(
      from r in CustomerReturn,
        where: r.organization_id == ^organization_id,
        order_by: [desc: r.inserted_at],
        preload: [:customer, :site, :attachments, items: :product, shipment: [items: :product]]
    )
  end

  @doc "Gets a single customer return scoped to an organization, preloaded with customer, site, and items. Raises if not found."
  def get_return!(organization_id, id) do
    CustomerReturn
    |> Repo.get_by!(id: id, organization_id: organization_id)
    |> Repo.preload(
      customer: [],
      site: [],
      attachments: [],
      items: :product,
      shipment: [items: :product]
    )
  end

  @doc "Returns a changeset for building or validating a return form."
  def change_return(%CustomerReturn{} = customer_return, attrs \\ %{}) do
    CustomerReturn.changeset(customer_return, attrs)
  end

  @doc """
  The customer a return is credited to. A shipment's destination GLN wins
  when that customer is already on file; otherwise the destination is
  recorded as a customer so the return still has a party.
  """
  def customer_for_shipment(organization_id, %Shipment{} = shipment) do
    case Customers.get_by_gln(
           organization_id,
           shipment.destination_gln,
           shipment.origin_site_id
         ) do
      %{} = customer ->
        {:ok, customer}

      nil ->
        Customers.create_customer(
          organization_id,
          %{
            "name" => shipment.destination_company || "Customer #{shipment.destination_gln}",
            "gln" => shipment.destination_gln,
            "address" => shipment.destination_address,
            "customer_type" => "other"
          },
          shipment.origin_site_id
        )
    end
  end

  @doc "Stores one uploaded return document on disk and records it against the return."
  def store_attachment!(%CustomerReturn{} = customer_return, tmp_path, entry, uploaded_by_id) do
    dir = Path.join(Uploads.dir("customer_returns"), to_string(customer_return.id))
    File.mkdir_p!(dir)

    stored_filename = "#{Ecto.UUID.generate()}-#{entry.client_name}"
    dest = Path.join(dir, stored_filename)
    File.cp!(tmp_path, dest)

    %CustomerReturnAttachment{}
    |> CustomerReturnAttachment.changeset(%{
      doc_type: :document,
      filename: entry.client_name,
      path: "/uploads/customer_returns/#{customer_return.id}/#{stored_filename}",
      content_type: entry.client_type,
      byte_size: entry.client_size,
      customer_return_id: customer_return.id,
      uploaded_by_id: uploaded_by_id
    })
    |> Repo.insert!()
  end

  @doc "Creates a new draft customer return for an organization."
  def create_return(organization_id, attrs) when is_integer(organization_id) do
    %CustomerReturn{}
    |> CustomerReturn.changeset(Map.put(attrs, "organization_id", organization_id))
    |> Repo.audited_insert()
  end

  @doc """
  Adds a line item to a draft return. Returns `{:error, :not_draft}` if
  the return is no longer a draft.
  """
  def add_item(%CustomerReturn{status: :draft} = customer_return, attrs) do
    %CustomerReturnItem{}
    |> CustomerReturnItem.changeset(
      Map.merge(attrs, %{
        "customer_return_id" => customer_return.id,
        "organization_id" => customer_return.organization_id
      })
    )
    |> Repo.audited_insert()
  end

  def add_item(%CustomerReturn{}, _attrs), do: {:error, :not_draft}

  @doc """
  Removes a line item from a draft return. Returns `{:error, :not_draft}`
  if the parent return is no longer a draft.
  """
  def remove_item(%CustomerReturnItem{} = item) do
    parent = Repo.get!(CustomerReturn, item.customer_return_id)

    if parent.status != :draft do
      {:error, :not_draft}
    else
      Repo.audited_delete(item)
    end
  end

  @doc """
  Marks a draft return as physically received. Returns `{:error, :no_items}`
  if it has no items, or `{:error, changeset}` on validation failure.
  """
  def mark_received(%CustomerReturn{} = customer_return, received_by_id) do
    if Repo.exists?(
         from i in CustomerReturnItem, where: i.customer_return_id == ^customer_return.id
       ) do
      customer_return
      |> CustomerReturn.receive_changeset(%{received_by_id: received_by_id})
      |> Repo.audited_update()
    else
      {:error, :no_items}
    end
  end

  @doc """
  Assigns an inspector's condition call to a return item. Returns
  `{:error, changeset}` on validation failure.
  """
  def set_item_condition(%CustomerReturnItem{} = item, condition) do
    item
    |> CustomerReturnItem.condition_changeset(%{condition: condition})
    |> Repo.audited_update()
  end

  @doc """
  Moves a received return to `inspected` once every item has a condition
  assigned. Returns `{:error, :items_not_inspected}` if any item is still
  missing a condition.
  """
  def mark_inspected(%CustomerReturn{} = customer_return) do
    items =
      Repo.all(from i in CustomerReturnItem, where: i.customer_return_id == ^customer_return.id)

    if Enum.all?(items, &(&1.condition != nil)) do
      customer_return
      |> CustomerReturn.inspect_changeset()
      |> Repo.audited_update()
    else
      {:error, :items_not_inspected}
    end
  end

  @doc """
  Completes an inspected return: creates a new `Batch` per item at the
  return's site, in the zone/status matching the item's condition
  (`:sellable` -> `:storage`/`:active`, `:damaged` -> `:storage`/`:damaged`,
  `:quarantine` -> `:quarantine`/`:quarantined`), records the new batch on
  each item, marks the return `completed`, and fires a distributor-tier
  EPCIS receiving event.
  """
  def complete_return(organization_id, return_id, _inspector_id) do
    Repo.transaction(fn ->
      customer_return =
        Repo.one(
          from r in CustomerReturn,
            where: r.id == ^return_id and r.organization_id == ^organization_id,
            lock: "FOR UPDATE"
        ) || Repo.rollback(:not_found)

      case customer_return.status do
        :completed ->
          customer_return

        :inspected ->
          customer_return = Repo.preload(customer_return, items: :product)
          if customer_return.items == [], do: Repo.rollback(:no_items)
          ensure_unique_return_serials!(customer_return)
          Enum.each(customer_return.items, &create_batch_for_item(&1, customer_return))

          case customer_return |> CustomerReturn.complete_changeset() |> Repo.audited_update() do
            {:ok, completed} -> finish_return_reporting(completed)
            {:error, reason} -> Repo.rollback(reason)
          end

        _ ->
          Repo.rollback(:not_inspected)
      end
    end)
  end

  defp ensure_unique_return_serials!(customer_return) do
    identities =
      customer_return.items
      |> Enum.filter(&(is_binary(&1.serial) and &1.serial != ""))
      |> Enum.map(&{&1.product_id, &1.serial})
      |> Enum.sort()

    if Enum.uniq(identities) != identities, do: Repo.rollback(:duplicate_scan)

    Enum.each(identities, fn {product_id, serial} ->
      key = "customer-return:#{customer_return.organization_id}:#{product_id}:#{serial}"
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [key])

      if Repo.exists?(
           from i in CustomerReturnItem,
             join: r in CustomerReturn,
             on: r.id == i.customer_return_id,
             where:
               i.organization_id == ^customer_return.organization_id and
                 i.product_id == ^product_id and i.serial == ^serial and
                 r.status == :completed and r.id != ^customer_return.id
         ),
         do: Repo.rollback(:already_returned)
    end)
  end

  defp finish_return_reporting(completed) do
    case Epcis.record_customer_return(completed) do
      {:ok, _event} -> completed
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp create_batch_for_item(%CustomerReturnItem{} = item, %CustomerReturn{} = customer_return) do
    {zone, status} = zone_and_status(item.condition)

    attrs = %{
      "product_id" => item.product_id,
      "site_id" => customer_return.site_id,
      "gtin" => item.product.gtin,
      "batch_no" => item.batch_no || "CRET-#{customer_return.id}-#{item.id}",
      "expiry_date" => item.expiry_date,
      "quantity" => item.quantity,
      "remaining_quantity" => item.quantity,
      "serials" => if(is_binary(item.serial) and item.serial != "", do: [item.serial], else: []),
      "zone" => zone,
      "status" => status
    }

    result =
      case existing_batch(customer_return, item, attrs["batch_no"], status) do
        nil ->
          with {:ok, batch} <-
                 Batches.create_batch(
                   customer_return.organization_id,
                   Map.delete(attrs, "zone")
                 ),
               {:ok, placed} <- Batches.putaway(batch, %{"zone" => zone}) do
            {:ok, placed}
          end

        batch ->
          top_up_batch(batch, item)
      end

    case result do
      {:ok, batch} ->
        restock_serial(customer_return, item, batch, status)

        item
        |> ThamaniDawa.CustomerReturns.CustomerReturnItem.assign_batch_changeset(batch.id)
        |> Repo.audited_update!()

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp existing_batch(customer_return, item, batch_no, status) do
    Repo.one(
      from b in Batch,
        where:
          b.organization_id == ^customer_return.organization_id and
            b.product_id == ^item.product_id and b.site_id == ^customer_return.site_id and
            b.batch_no == ^batch_no and b.status == ^status,
        lock: "FOR UPDATE",
        limit: 1
    )
  end

  defp top_up_batch(batch, item) do
    serials =
      if is_binary(item.serial) and item.serial != "",
        do: Enum.uniq(batch.serials ++ [item.serial]),
        else: batch.serials

    batch
    |> Ecto.Changeset.change(
      quantity: (batch.quantity || 0) + item.quantity,
      remaining_quantity: (batch.remaining_quantity || 0) + item.quantity,
      serials: serials
    )
    |> Repo.audited_update()
  end

  defp restock_serial(
         %CustomerReturn{shipment_id: shipment_id} = customer_return,
         %{serial: serial} = item,
         batch,
         status
       )
       when is_integer(shipment_id) and is_binary(serial) and serial != "" and
              status in [:active, :damaged, :quarantined] do
    from(s in StockSerial,
      where:
        s.organization_id == ^customer_return.organization_id and s.serial == ^serial and
          s.gtin == ^item.product.gtin and s.site_id == ^customer_return.site_id and
          s.shipment_id == ^customer_return.shipment_id and s.status == :shipped
    )
    |> Repo.update_all(
      set: [
        status: restock_status(status),
        logistic_unit_id: nil,
        shipment_id: nil,
        site_id: customer_return.site_id,
        batch_id: batch.id
      ]
    )

    :ok
  end

  defp restock_serial(_customer_return, _item, _batch, _status), do: :ok

  defp restock_status(:active), do: :in_stock
  defp restock_status(status) when status in [:damaged, :quarantined], do: :returned

  defp zone_and_status(:sellable), do: {:storage, :active}
  defp zone_and_status(:damaged), do: {:storage, :damaged}
  defp zone_and_status(:quarantine), do: {:quarantine, :quarantined}
end
