defmodule ThamaniDawa.Distributor.ShipmentJson do
  @moduledoc false

  alias ThamaniDawa.Distributor.{Reports, Shipment, ShipmentItem, Shipper}
  alias ThamaniDawa.Gtin

  def shipment_summary(%Shipment{} = shipment) do
    %{
      id: shipment.id,
      reference: shipment.reference,
      order_number: shipment.order_number,
      status: shipment.status,
      is_return: shipment.is_return,
      return_reason: shipment.return_reason,
      goods_receipt_id: shipment.goods_receipt_id,
      origin_company: shipment.origin_company,
      destination_company: shipment.destination_company,
      destination_gln: shipment.destination_gln,
      shipper_count: length(assoc_list(shipment.shippers)),
      updated_at: iso8601(shipment.updated_at)
    }
  end

  def shipment(%Shipment{} = shipment) do
    check = pick_list(shipment)

    shipment
    |> shipment_summary()
    |> Map.merge(%{
      origin_gln: shipment.origin_gln,
      origin_address: shipment.origin_address,
      destination_address: shipment.destination_address,
      assigned: not is_nil(shipment.assigned_mobile_user_id),
      submitted_at: iso8601(shipment.submitted_at),
      approved_at: iso8601(shipment.approved_at),
      rejection_reason: shipment.rejection_reason,
      shippers: Enum.map(assoc_list(shipment.shippers), &shipper(&1, check)),
      pick_list: check,
      validation_problems: shipment_problems(shipment)
    })
  end

  @doc """
  The shipment's pick list with packing progress: what to pack, how much is
  packed, and units packed that no line asked for.
  """
  def pick_list(%Shipment{} = shipment) do
    shipment
    |> Map.put(:shippers, assoc_list(shipment.shippers))
    |> ThamaniDawa.Distributor.pick_list_check()
  end

  def shipper(%Shipper{} = shipper, check \\ %{lines: []}) do
    %{
      id: shipper.id,
      sequence: shipper.sequence,
      kind: shipper.kind,
      is_pallet: Shipper.pallet?(shipper),
      parent_shipper_id: shipper.parent_shipper_id,
      name: shipper.name,
      material_description: shipper.material_description,
      sscc: shipper.sscc,
      unit_count: shipper.unit_count || length(assoc_list(shipper.items)),
      items: Enum.map(assoc_list(shipper.items), &item/1),
      lines: pack_lines(check, shipper.sequence)
    }
  end

  @doc """
  Adds the line the packer just scanned, and whether every line on that
  shipper is complete. Shippers with no planned lines are left unchanged.
  """
  def with_active_line(payload, shipper_id, line_param) when is_map(payload) do
    shipper =
      Enum.find(payload.shippers || [], &(to_string(&1.id) == to_string(shipper_id)))

    lines = if shipper, do: shipper.lines, else: []

    if lines == [] do
      payload
    else
      Map.merge(payload, %{
        active_line: find_pack_line(lines, line_param),
        shipper_complete: Enum.all?(lines, &(&1.status == "complete"))
      })
    end
  end

  @doc """
  A contents slip for a shipper whose planned lines are packed. `sscc` is
  always null: the GS1 barcode is minted when the shipment is approved.
  """
  def packing_slip(%Shipment{} = shipment, %Shipper{} = shipper, lines) do
    items = assoc_list(shipper.items)
    distinct = lines |> Enum.map(&{&1.gtin, &1.batch}) |> Enum.uniq()

    %{
      id: shipper.id,
      sscc: nil,
      name: shipper.name,
      sequence: shipper.sequence,
      position: "#{shipper.sequence} of #{length(assoc_list(shipment.shippers))}",
      order_number: shipment.order_number,
      reference: shipment.reference,
      material_description: shipper.material_description,
      ship_from: party(shipment, :origin),
      ship_to: party(shipment, :destination),
      mixed: length(distinct) != 1,
      gtin: shipper.gtin,
      batch: shipper.batch,
      production_date: date(shipper.production_date),
      expiry_date: date(shipper.expiry_date),
      product_name: shipper.product_name,
      unit_count: shipper.unit_count || length(items),
      lines:
        Enum.map(lines, fn line ->
          %{
            gtin: line.gtin,
            batch: line.batch,
            product_name: line.product_name,
            quantity: line.quantity,
            packed: line.packed
          }
        end),
      serials: items |> Enum.map(& &1.serial) |> Enum.sort(),
      note: "The GS1 barcode is printed after the shipment is approved."
    }
  end

  def item(%ShipmentItem{} = item) do
    %{
      id: item.id,
      gtin: item.gtin,
      batch: item.batch,
      serial: item.serial,
      production_date: date(item.production_date),
      expiry_date: date(item.expiry_date),
      product_name: item.product_name,
      validation_status: item.validation_status,
      scanned_at: iso8601(item.scanned_at)
    }
  end

  def label(%{} = label) do
    %{
      id: label.id,
      sscc: label.sscc,
      name: label.name,
      order_number: label.order_number,
      reference: label.reference,
      position: label.position,
      mixed: label.mixed,
      gtin: label.gtin,
      batch: label.batch,
      production_date: date(label.production_date),
      expiry_date: date(label.expiry_date),
      product_name: label.product_name,
      unit_count: label.unit_count,
      material_description: label.material_description,
      ship_from: label.ship_from,
      ship_to: label.ship_to,
      serials: label.serials
    }
  end

  def labels(%Shipment{} = shipment) do
    shipment
    |> Reports.shipper_labels()
    |> Enum.map(&label/1)
  end

  defp shipment_problems(%Shipment{status: "draft"} = shipment) do
    shipment
    |> Map.put(:shippers, assoc_list(shipment.shippers))
    |> ThamaniDawa.Distributor.validate_shipment()
  end

  defp shipment_problems(_shipment), do: []

  defp assoc_list(%Ecto.Association.NotLoaded{}), do: []
  defp assoc_list(list) when is_list(list), do: list
  defp assoc_list(_), do: []

  defp iso8601(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp iso8601(_), do: nil

  defp date(%Date{} = value), do: Date.to_iso8601(value)
  defp date(_), do: nil

  defp pack_lines(%{lines: lines}, sequence) when is_list(lines) do
    lines
    |> Enum.filter(&(&1.shipper_number == sequence))
    |> Enum.map(fn line ->
      %{
        gtin: line.gtin,
        batch: line.batch,
        product_name: line.product_name,
        quantity: line.quantity,
        packed: line.packed,
        remaining: max(line.quantity - line.packed, 0),
        status: line.status
      }
    end)
  end

  defp pack_lines(_check, _sequence), do: []

  defp find_pack_line(lines, line_param) do
    gtin = line_value(line_param, "gtin")
    batch = blank_to_nil(line_value(line_param, "batch"))

    Enum.find(lines, fn line ->
      same_gtin?(line.gtin, gtin) and (is_nil(line.batch) or line.batch == batch)
    end)
  end

  defp line_value(line, "gtin") when is_map(line),
    do: Map.get(line, "gtin") || Map.get(line, :gtin)

  defp line_value(line, "batch") when is_map(line),
    do: Map.get(line, "batch") || Map.get(line, :batch)

  defp line_value(_line, _key), do: nil

  defp same_gtin?(left, right) do
    case {Gtin.normalize(to_string(left || "")), Gtin.normalize(to_string(right || ""))} do
      {{:ok, a}, {:ok, b}} -> a == b
      _ -> to_string(left || "") == to_string(right || "")
    end
  end

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(value), do: value

  defp party(shipment, :origin) do
    %{
      company: shipment.origin_company,
      address: shipment.origin_address,
      gln: shipment.origin_gln
    }
  end

  defp party(shipment, :destination) do
    %{
      company: shipment.destination_company,
      address: shipment.destination_address,
      gln: shipment.destination_gln
    }
  end
end
