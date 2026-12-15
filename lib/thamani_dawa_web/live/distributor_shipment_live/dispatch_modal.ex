defmodule ThamaniDawaWeb.DistributorShipmentLive.DispatchModal do
  @moduledoc """
  The dispatch confirmation shared by the shipments list and the shipment
  page, with the messages shown after it. The parent LiveView handles the
  `ship` and `close_ship` events.
  """

  use ThamaniDawaWeb, :html

  attr :shipment, :map, required: true
  attr :unit_count, :integer, required: true
  attr :epcis_automatic?, :boolean, required: true

  def dispatch_modal(assigns) do
    ~H"""
    <.modal
      id="distributor-ship-modal"
      show
      title={"Dispatch order #{@shipment.order_number || @shipment.reference}?"}
      subtitle="Confirm the goods are leaving the warehouse."
      on_cancel={JS.push("close_ship")}
    >
      <dl class="td-kv-grid is-2">
        <div class="td-kv">
          <dt class="td-kv-label">Customer</dt>
          <dd class="td-kv-value">{@shipment.destination_company || "—"}</dd>
        </div>
        <div class="td-kv">
          <dt class="td-kv-label">Units</dt>
          <dd class="td-kv-value">{number(@unit_count)}</dd>
        </div>
      </dl>
      <p class="td-note">
        The packing and shipping events are {event_status(@epcis_automatic?)} PPB. This can't be undone.
      </p>
      <:footer>
        <.td_button id="cancel-ship-shipment" type="button" label="Cancel" phx-click="close_ship" />
        <.td_button
          id="confirm-ship-shipment"
          variant="primary"
          glyph="truck"
          label="Dispatch"
          phx-click="ship"
          phx-disable-with="Dispatching…"
        />
      </:footer>
    </.modal>
    """
  end

  def success_message(epcis_automatic?),
    do: "Dispatched. The shipping event is #{event_status(epcis_automatic?)} PPB."

  def event_status(true), do: "sent to"
  def event_status(false), do: "queued for"
end
