defmodule ThamaniDawa.GoodsReceipts.Consignment do
  @moduledoc """
  The contents of a manufacturer shipment, one line per GTIN and lot, as
  recorded on its shipper SSCCs. A distributor site receiving an own-site
  transfer posts these lines without scanning.
  """

  alias ThamaniDawa.Gtin
  alias ThamaniDawa.Repo

  @preloads [
    items: [shipper_sscc: [:pallet, serials: [:batch, :product]]]
  ]

  def preload(shipment), do: Repo.preload(shipment, @preloads)

  @doc "The SSCCs as shipped: whole pallets plus free-standing shippers."
  def shipped_ssccs(shipment) do
    shipment.items
    |> Enum.map(fn %{shipper_sscc: shipper} ->
      if shipper.pallet, do: shipper.pallet.code, else: shipper.code
    end)
    |> Enum.uniq()
  end

  @doc """
  Returns `{:ok, lines}` or `{:error, :incomplete_contents}` when a shipper
  lacks a GTIN, lot, expiry date or unit count.
  """
  def lines(shipment) do
    parts = Enum.flat_map(shipment.items, &shipper_parts(&1.shipper_sscc))

    if parts != [] and Enum.all?(parts, &complete?/1),
      do: {:ok, merge(parts)},
      else: {:error, :incomplete_contents}
  end

  defp shipper_parts(shipper) do
    packed = shipper.packed_serials || []
    count = max(shipper.count_of_trade_items || 0, length(packed))

    if shipper.serials != [] and length(shipper.serials) >= count do
      shipper.serials
      |> Enum.group_by(& &1.batch)
      |> Enum.map(fn {batch, [first | _] = serials} ->
        part(shipper, first.product.gtin, batch, Enum.map(serials, & &1.serial), length(serials))
      end)
    else
      lot = %{
        batch_no: shipper.batch,
        production_date: shipper.production_date,
        expiry_date: shipper.expiry_date
      }

      [part(shipper, shipper.gtin, lot, packed, count)]
    end
  end

  defp part(shipper, gtin, lot, serials, quantity) do
    %{
      gtin: normalize(gtin),
      batch_no: lot.batch_no,
      production_date: lot.production_date,
      expiry_date: lot.expiry_date,
      serials: serials,
      quantity: quantity,
      sscc: shipper.code
    }
  end

  defp normalize(gtin) do
    case Gtin.normalize(gtin) do
      {:ok, normalized} -> normalized
      {:error, _reason} -> nil
    end
  end

  defp complete?(part) do
    part.gtin != nil and part.batch_no not in [nil, ""] and part.expiry_date != nil and
      part.quantity > 0
  end

  defp merge(parts) do
    parts
    |> Enum.group_by(&{&1.gtin, &1.batch_no, &1.expiry_date})
    |> Enum.sort_by(fn {{gtin, batch_no, expiry}, _} ->
      {gtin, batch_no, Date.to_iso8601(expiry)}
    end)
    |> Enum.map(fn {_key, [first | _] = rows} ->
      %{
        first
        | quantity: Enum.sum(Enum.map(rows, & &1.quantity)),
          serials: rows |> Enum.flat_map(& &1.serials) |> Enum.uniq(),
          sscc: single_sscc(rows)
      }
    end)
  end

  defp single_sscc(rows) do
    case rows |> Enum.map(& &1.sscc) |> Enum.uniq() do
      [sscc] -> sscc
      _several -> nil
    end
  end
end
