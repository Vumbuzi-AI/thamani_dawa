defmodule ThamaniDawa.Partners.Events do
  @moduledoc """
  Read access to the EPCIS events Thamani Dawa reported (or will report) to the
  PPB Hub on the integration's behalf.

  Events are scoped to the integration's organization and participant tier
  (its role). The raw Hub response is not exposed; partners see the
  `epcis_state` mapping from `ThamaniDawa.Partners.Reporting` and, for
  rejections, the Hub's error text.
  """

  import Ecto.Query

  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Partners.{Cursor, Integration, Reporting, Webhooks}
  alias ThamaniDawa.Repo

  @page 100
  @states ~w(queued rejected confirmed unknown)

  def list(%Integration{} = integration, params) do
    with {:ok, before_id} <- Cursor.decode(params["cursor"]),
         {:ok, state} <- state_param(params["state"]),
         {:ok, since} <- time_param("since", params["since"]) do
      rows =
        Repo.all(
          from e in scoped(integration),
            where: ^before_filter(before_id),
            where: ^type_filter(params["type"]),
            where: ^state_filter(state),
            where: ^since_filter(since),
            order_by: [desc: e.id],
            limit: ^(@page + 1)
        )

      {page, next} = Cursor.page(rows, @page)
      {:ok, %{data: Enum.map(page, &public(&1, false)), next_cursor: next}}
    end
  end

  def fetch(%Integration{} = integration, raw_id) do
    with {:ok, event_id} <- Ecto.UUID.cast(raw_id),
         %OutboxEvent{} = event <-
           Repo.one(
             from e in scoped(integration),
               where: e.event_id == ^event_id,
               order_by: [desc: e.id],
               limit: 1
           ) do
      {:ok, public(event, true)}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Called inside the outbox's status update: tells partner integrations of the
  event's organization and tier when the partner-facing state settles.
  """
  def notify_status_change(%OutboxEvent{} = before, %OutboxEvent{} = updated) do
    with role when not is_nil(role) <- tier_role(updated.participant_tier),
         state when state in ["confirmed", "rejected", "unknown"] <- Reporting.state(updated),
         true <- before.status != updated.status do
      {:ok, _} =
        Webhooks.emit_for_role(
          updated.organization_id,
          role,
          "event." <> state,
          public(updated, false)
        )
    end

    :ok
  end

  defp tier_role("distributor"), do: :distributor
  defp tier_role("manufacturer"), do: :manufacturer
  defp tier_role(_tier), do: nil

  defp scoped(integration) do
    tier = Atom.to_string(integration.role)

    from e in OutboxEvent,
      where: e.organization_id == ^integration.organization_id,
      where: e.participant_tier == ^tier
  end

  defp public(event, with_payload?) do
    base = %{
      "id" => event.event_id,
      "type" => event.event_type,
      "occurred_at" => DateTime.to_iso8601(event.occurred_at),
      "epcis_state" => Reporting.state(event),
      "attempts" => event.attempts,
      "rejection" => rejection(event)
    }

    if with_payload?, do: Map.put(base, "epcis", event.payload), else: base
  end

  defp rejection(%OutboxEvent{status: "blocked", blocked_reason: reason}),
    do: %{"source" => "thamani_dawa", "reason" => reason}

  defp rejection(%OutboxEvent{status: "rejected", http_status: status, response: response}),
    do: %{"source" => "ppb_hub", "http_status" => status, "reason" => hub_reason(response)}

  defp rejection(_event), do: nil

  defp hub_reason(%{"detail" => detail}) when is_binary(detail), do: detail
  defp hub_reason(%{"message" => message}) when is_binary(message), do: message
  defp hub_reason(%{"title" => title}) when is_binary(title), do: title
  defp hub_reason(_response), do: nil

  defp before_filter(nil), do: dynamic(true)
  defp before_filter(id), do: dynamic([e], e.id < ^id)

  defp type_filter(type) when is_binary(type) and byte_size(type) in 1..64,
    do: dynamic([e], e.event_type == ^type)

  defp type_filter(_type), do: dynamic(true)

  defp state_filter(nil), do: dynamic(true)
  defp state_filter("queued"), do: dynamic([e], e.status == "pending")
  defp state_filter("rejected"), do: dynamic([e], e.status in ["blocked", "rejected"])

  defp state_filter("confirmed"),
    do: dynamic([e], e.status in ["accepted", "warning"] and e.http_status == 201)

  defp state_filter("unknown") do
    dynamic(
      [e],
      e.status == "dead" or
        (e.status in ["accepted", "warning"] and
           (is_nil(e.http_status) or e.http_status != 201))
    )
  end

  defp since_filter(nil), do: dynamic(true)
  defp since_filter(since), do: dynamic([e], e.occurred_at >= ^since)

  defp state_param(nil), do: {:ok, nil}
  defp state_param(state) when state in @states, do: {:ok, state}

  defp state_param(_state),
    do: {:error, {:validation, "state", "Use one of: " <> Enum.join(@states, ", ") <> "."}}

  defp time_param(_field, nil), do: {:ok, nil}

  defp time_param(field, value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} -> {:ok, DateTime.truncate(datetime, :second)}
      _ -> {:error, {:validation, field, "Use an ISO 8601 time with an offset."}}
    end
  end

  defp time_param(field, _value),
    do: {:error, {:validation, field, "Use an ISO 8601 time with an offset."}}
end
