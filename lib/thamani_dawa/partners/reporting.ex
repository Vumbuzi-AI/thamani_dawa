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

  defp state(nil), do: "not_started"
  defp state(%{status: "pending"}), do: "queued"
  defp state(%{status: status}) when status in ["blocked", "rejected"], do: "rejected"

  defp state(%{status: status, http_status: 201}) when status in ["accepted", "warning"],
    do: "confirmed"

  defp state(_event), do: "unknown"
end
