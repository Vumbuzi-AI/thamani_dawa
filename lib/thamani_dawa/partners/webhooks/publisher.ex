defmodule ThamaniDawa.Partners.Webhooks.Publisher do
  @moduledoc """
  Turns domain changes into webhook events (see `Webhooks.Catalog`).

  Contexts call these after a change, inside their transaction where they
  have one. Payloads are built only when an endpoint listens, and the
  functions that take a result return it unchanged so they can sit in a
  pipeline. Shipments that belong to a Partner API shipment are skipped here:
  they already send `shipment.*`.
  """

  import Ecto.Query

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Partners.{Order, Receiving, Webhooks}
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  ## Orders

  @doc "Sends `type` (`order.created` or `order.updated`) to the order's integration."
  def order(%Order{} = order, type) when type in ["order.created", "order.updated"] do
    {:ok, _} = Webhooks.emit(order.integration_id, type, fn -> Order.public(order) end)
    :ok
  end

  @doc "Sends `order.updated` for the order behind a partner shipment."
  def order_changed(order_id) when is_binary(order_id) do
    order(Repo.get!(Order, order_id), "order.updated")
  end

  ## Portal and mobile shipments

  @distributor_events %{
    "created" => "outbound_shipment.created",
    "submitted" => "outbound_shipment.submitted",
    "approved" => "outbound_shipment.approved",
    "rejected" => "outbound_shipment.rejected",
    "shipped" => "outbound_shipment.dispatched",
    :deleted => "outbound_shipment.cancelled"
  }

  @doc "Maps a distributor shipment broadcast to its webhook, when it has one."
  def distributor_shipment(%Distributor.Shipment{partner_shipment_id: nil} = shipment, event) do
    with type when is_binary(type) <- Map.get(@distributor_events, event),
         role when not is_nil(role) <- tier_role(shipment.participant_tier) do
      {:ok, _} =
        Webhooks.emit_for_role(
          shipment.organization_id,
          role,
          type,
          fn -> distributor_payload(shipment) end,
          sites: shipment.origin_site_id && [shipment.origin_site_id]
        )
    end

    :ok
  end

  def distributor_shipment(_shipment, _event), do: :ok

  @doc "Sends `type` for a manufacturer shipment result; returns the result."
  def manufacturer_shipment(
        {:ok, %Manufacturing.Shipment{partner_shipment_id: nil} = shipment} = result,
        type
      ) do
    {:ok, _} =
      Webhooks.emit_for_role(
        shipment.organization_id,
        :manufacturer,
        type,
        fn -> manufacturer_payload(shipment) end,
        sites: site_ids_for_gln(shipment.organization_id, shipment.origin_gln)
      )

    result
  end

  def manufacturer_shipment(result, _type), do: result

  ## Receipts

  @doc "Sends `type` for a goods receipt to distributor integrations at its sites."
  def receipt(%GoodsReceipt{} = receipt, type)
      when type in ["receipt.created", "receipt.reviewed"] do
    site_ids =
      Repo.all(
        from b in ThamaniDawa.Batches.Batch,
          where: b.goods_receipt_id == ^receipt.id and not is_nil(b.site_id),
          distinct: true,
          select: b.site_id
      )

    {:ok, _} =
      Webhooks.emit_for_role(
        receipt.organization_id,
        :distributor,
        type,
        fn -> receipt_payload(receipt, site_ids) end,
        sites: if(site_ids == [], do: nil, else: site_ids)
      )

    :ok
  end

  @doc "Like `receipt/2` for a `{:ok, receipt}` result; returns the result."
  def receipt_result({:ok, %GoodsReceipt{} = receipt} = result, type) do
    receipt(receipt, type)
    result
  end

  def receipt_result(result, _type), do: result

  ## Batches

  @doc "Sends `type` for a manufacturer batch result; returns the result."
  def batch_result({:ok, %Manufacturing.Batch{} = batch} = result, type) do
    batch(batch, type)
    result
  end

  def batch_result(result, _type), do: result

  def batch(%Manufacturing.Batch{} = batch, type, extra \\ %{}) do
    {:ok, _} =
      Webhooks.emit_for_role(batch.organization_id, :manufacturer, type, fn ->
        batch |> batch_payload() |> Map.merge(extra)
      end)

    :ok
  end

  @doc "Sends `batch.serials_generated` when a generation operation finishes."
  def serials_generated(%Manufacturing.GenerationOperation{} = operation) do
    case Repo.get(Manufacturing.Batch, operation.manufacturer_batch_id) do
      nil ->
        :ok

      batch ->
        batch(batch, "batch.serials_generated", %{
          "generation" => %{
            "id" => operation.id,
            "status" => operation.status,
            "serials_requested" => operation.serial_quantity,
            "serials_confirmed" => operation.serials_confirmed_count,
            "shippers_confirmed" => operation.shippers_confirmed_count,
            "completed_at" => iso8601(operation.completed_at)
          }
        })
    end
  end

  ## Payloads

  defp distributor_payload(shipment) do
    # A deleted draft is gone from the table; describe it as it was.
    {shipment, status} =
      case Repo.reload(shipment) do
        nil -> {shipment, "deleted"}
        fresh -> {fresh, fresh.status}
      end

    lines =
      Repo.all(
        from i in Distributor.ShipmentItem,
          where: i.shipment_id == ^shipment.id,
          group_by: [i.gtin, i.batch, i.expiry_date],
          order_by: [i.gtin, i.batch],
          select: {i.gtin, i.batch, i.expiry_date, count(i.id)}
      )

    ssccs =
      Repo.all(
        from s in Distributor.Shipper,
          where: s.shipment_id == ^shipment.id and not is_nil(s.sscc),
          order_by: s.sequence,
          select: s.sscc
      )

    %{
      "id" => shipment.id,
      "source" => "distributor",
      "kind" => if(shipment.is_return, do: "return", else: "shipment"),
      "reference" => shipment.reference,
      "order_number" => shipment.order_number,
      "status" => status,
      "origin" => %{
        "gln" => shipment.origin_gln,
        "company" => shipment.origin_company,
        "site_id" => shipment.origin_site_id
      },
      "destination" => destination(shipment),
      "rejection_reason" => shipment.rejection_reason,
      "ssccs" => ssccs,
      "lines" => Enum.map(lines, &line/1),
      "submitted_at" => iso8601(shipment.submitted_at),
      "approved_at" => iso8601(shipment.approved_at),
      "shipped_at" => iso8601(shipment.shipped_at),
      "cancelled_at" => nil,
      "created_at" => iso8601(shipment.inserted_at),
      "updated_at" => iso8601(shipment.updated_at)
    }
  end

  defp manufacturer_payload(shipment) do
    shippers =
      Repo.all(
        from i in Manufacturing.ShipmentItem,
          join: s in Manufacturing.ShipperSscc,
          on: s.id == i.manufacturer_shipper_sscc_id,
          where: i.manufacturer_shipment_id == ^shipment.id,
          order_by: s.code,
          select: s
      )

    pallets =
      Repo.all(
        from p in Manufacturing.Pallet,
          where: p.manufacturer_shipment_id == ^shipment.id,
          order_by: p.code,
          select: p.code
      )

    lines =
      shippers
      |> Enum.group_by(&{&1.gtin, &1.batch, &1.expiry_date})
      |> Enum.map(fn {{gtin, lot, expiry}, group} ->
        {gtin, lot, expiry, group |> Enum.map(&(&1.count_of_trade_items || 0)) |> Enum.sum()}
      end)
      |> Enum.sort()

    %{
      "id" => shipment.id,
      "source" => "manufacturer",
      "kind" => "shipment",
      "transfer_kind" => shipment.transfer_kind,
      "reference" => shipment.reference,
      "order_number" => shipment.order_number,
      "status" => shipment.status,
      "origin" => %{"gln" => shipment.origin_gln, "company" => shipment.origin_company},
      "destination" => destination(shipment),
      "rejection_reason" => nil,
      "ssccs" => Enum.map(shippers, & &1.code),
      "pallet_ssccs" => pallets,
      "lines" => Enum.map(lines, &line/1),
      "submitted_at" => nil,
      "approved_at" => nil,
      "shipped_at" => iso8601(shipment.shipped_at),
      "cancelled_at" => iso8601(shipment.cancelled_at),
      "created_at" => iso8601(shipment.inserted_at),
      "updated_at" => iso8601(shipment.updated_at)
    }
  end

  defp destination(shipment) do
    %{
      "gln" => shipment.destination_gln,
      "company" => shipment.destination_company,
      "city" => shipment.destination_city,
      "country" => shipment.destination_country
    }
  end

  defp line({gtin, lot, expiry, quantity}) do
    %{
      "gtin" => gtin,
      "lot" => lot,
      "expiry_date" => expiry && Date.to_iso8601(expiry),
      "quantity" => quantity
    }
  end

  defp receipt_payload(receipt, site_ids) do
    receipt
    |> Repo.preload([:items, :discrepancies], force: true)
    |> Receiving.public_receipt()
    |> Map.put("site_ids", site_ids)
  end

  defp batch_payload(batch) do
    batch = Repo.preload(batch, :product)

    %{
      "id" => batch.id,
      "gtin" => batch.product && batch.product.gtin,
      "product_name" => batch.product && batch.product.name,
      "lot" => batch.batch_no,
      "status" => batch.status,
      "production_date" => batch.production_date && Date.to_iso8601(batch.production_date),
      "expiry_date" => batch.expiry_date && Date.to_iso8601(batch.expiry_date),
      "serials_generated" => batch.serials_generated_count,
      "serials_packed" => batch.packed_count,
      "packing_confirmed_at" => iso8601(batch.packing_confirmed_at),
      "completed_at" => iso8601(batch.manufacturing_completed_at || batch.completed_at),
      "created_at" => iso8601(batch.inserted_at)
    }
  end

  defp site_ids_for_gln(_organization_id, gln) when gln in [nil, ""], do: nil

  defp site_ids_for_gln(organization_id, gln) do
    case Repo.all(
           from s in Site,
             where: s.organization_id == ^organization_id and s.gln == ^gln,
             select: s.id
         ) do
      [] -> nil
      ids -> ids
    end
  end

  defp tier_role("distributor"), do: :distributor
  defp tier_role("manufacturer"), do: :manufacturer
  defp tier_role(_tier), do: nil

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = time), do: DateTime.to_iso8601(time)
  defp iso8601(%NaiveDateTime{} = time), do: NaiveDateTime.to_iso8601(time) <> "Z"
end
