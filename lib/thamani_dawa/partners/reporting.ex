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
  `queued`, `rejected`, `confirmed` (the Hub stored it: 201, 202 or a 409
  duplicate, with or without warnings) or `unknown` (retries ran out on
  transient errors, so it may or may not have reached the Hub).
  """
  def state(nil), do: "not_started"
  def state(%{status: "pending"}), do: "queued"
  def state(%{status: status}) when status in ["blocked", "rejected"], do: "rejected"
  def state(%{status: status}) when status in ["accepted", "warning"], do: "confirmed"
  def state(_event), do: "unknown"
end
