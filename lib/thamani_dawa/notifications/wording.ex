defmodule ThamaniDawa.Notifications.Wording do
  @moduledoc "Default subject, heading and message for each notification step."

  def default_message(trigger, grouping \\ nil) do
    "Hello,\n\n" <> body(trigger, grouping)
  end

  def message(%{message: message}) when is_binary(message) and message != "", do: message
  def message(%{trigger: trigger, grouping: grouping}), do: default_message(trigger, grouping)

  def heading("stock_received", _), do: "Stock received"
  def heading("shipment_dispatched", _), do: "Shipment dispatched"

  def heading("serials_created", _), do: "Serial numbers created"
  def heading("shipper_packed", "together"), do: "Shipment dispatched"
  def heading("shipper_packed", _), do: "Shipper packed"
  def heading("pallet_built", "together"), do: "Shipment dispatched"
  def heading("pallet_built", _), do: "Pallet built"
  def heading("dispatched", _), do: "Shipment dispatched"
  def heading("damaged", _), do: "Damaged packs removed"

  def subject("stock_received", _, ctx), do: "Stock received: #{ctx[:product]}"
  def subject("shipment_dispatched", _, ctx), do: "Shipment #{ctx[:shipment]} has left"

  def subject("serials_created", _, ctx),
    do:
      "#{ctx[:quantity]} serial numbers created for #{ctx[:product]}#{batch_suffix(ctx[:batch])}"

  def subject("shipper_packed", "together", ctx),
    do: "Shipment #{ctx[:shipment]} has left: shipper list"

  def subject("shipper_packed", _, ctx),
    do: "Shipper packed: #{ctx[:product]}, batch #{ctx[:batch]}"

  def subject("pallet_built", "together", ctx),
    do: "Shipment #{ctx[:shipment]} has left: pallet list"

  def subject("pallet_built", _, ctx),
    do: "Pallet built: #{ctx[:product]}, batch #{ctx[:batch]}"

  def subject("dispatched", _, ctx), do: "Shipment #{ctx[:shipment]} has left"
  def subject("damaged", _, ctx), do: "Damaged packs removed from #{ctx[:batch]}"

  defp batch_suffix(batch) when batch in [nil, ""], do: ""
  defp batch_suffix(batch), do: " (batch #{batch})"

  defp body("stock_received", _), do: "The stock below has been received at our site."
  defp body("shipment_dispatched", _), do: "The shipment below has left our site today."

  defp body("serials_created", _),
    do: "Serial numbers have been created for the batch below."

  defp body("shipper_packed", "together"),
    do: "The shipment below has left our site."

  defp body("shipper_packed", _),
    do: "A shipper has been packed. Its details are below."

  defp body("pallet_built", "together"),
    do: "The shipment below has left our site."

  defp body("pallet_built", _),
    do: "A pallet has been built. Its details are below."

  defp body("dispatched", _),
    do: "The shipment below has left our site today."

  defp body("damaged", _),
    do: "Some packs from the batch below were removed as damaged."

  defp body(_, _), do: "Please see the details below."
end
