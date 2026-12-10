defmodule ThamaniDawa.Distributor.ShipmentJson do
  @moduledoc false

  alias ThamaniDawa.Distributor.{Reports, Shipment, ShipmentItem, Shipper}

  def shipment_summary(%Shipment{} = shipment) do
    %{
      id: shipment.id,
      reference: shipment.reference,
      order_number: shipment.order_number,
      status: shipment.status,
      origin_company: shipment.origin_company,
      destination_company: shipment.destination_company,
      destination_gln: shipment.destination_gln,
      shipper_count: length(assoc_list(shipment.shippers)),
      updated_at: iso8601(shipment.updated_at)
    }
  end

  def shipment(%Shipment{} = shipment) do
    shipment_summary(shipment)
    |> Map.merge(%{
      origin_gln: shipment.origin_gln,
      origin_address: shipment.origin_address,
      destination_address: shipment.destination_address,
      assigned: not is_nil(shipment.assigned_mobile_user_id),
      submitted_at: iso8601(shipment.submitted_at),
      approved_at: iso8601(shipment.approved_at),
      rejection_reason: shipment.rejection_reason,
      shippers: Enum.map(assoc_list(shipment.shippers), &shipper/1),
      pick_list: pick_list(shipment),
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

  def shipper(%Shipper{} = shipper) do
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
      items: Enum.map(assoc_list(shipper.items), &item/1)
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
end
