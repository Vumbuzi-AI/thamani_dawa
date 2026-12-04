defmodule ThamaniDawa.Partners.Reporting do
  import Ecto.Query
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Repo

  def shipment_state(organization_id, tier, shipment_id) do
    source = if tier == "manufacturer", do: "manufacturer_shipment", else: "shipment"

    Repo.one(
      from e in OutboxEvent,
        where: e.organization_id == ^organization_id and e.participant_tier == ^tier,
        where:
          e.source_type == ^source and e.source_id == ^shipment_id and e.event_type == "shipping",
        order_by: [desc: e.id],
        limit: 1
    )
    |> state()
  end

  @doc """
  Maps an outbox row to the partner-facing `epcis_state`: `not_started`,
  `queued`, `rejected`, `confirmed` (Hub stored it, HTTP 201) or `unknown`.
  """
  def state(nil), do: "not_started"
  def state(%{status: "pending"}), do: "queued"
  def state(%{status: status}) when status in ["blocked", "rejected"], do: "rejected"

  def state(%{status: status, http_status: 201}) when status in ["accepted", "warning"],
    do: "confirmed"

  def state(_event), do: "unknown"
end
