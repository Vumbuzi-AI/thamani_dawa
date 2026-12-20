defmodule ThamaniDawa.Partners.Cancellation do
  @moduledoc """
  `POST /shipments/{id}/cancel`: withdraws a shipment before dispatch.

  Refused while GS1 label allocation is still running (the outcome of an
  in-flight SSCC request is unknown; retry once `allocation_state` settles)
  and after dispatch (stock has moved and PPB has been told). Cancelling
  releases serial reservations or units and frees the order's quantities
  for a new shipment. SSCC labels already minted are not reused.
  """

  alias ThamaniDawa.{Distributor, Manufacturing, Partners, Repo}

  alias ThamaniDawa.Partners.{
    DistributorFulfilment,
    Idempotency,
    ManufacturerFulfilment,
    Order,
    Shipment,
    Webhooks
  }

  @max_reason 500

  def cancel(integration, key, id, params) do
    with {:ok, shipment} <- Shipment.fetch(integration, id),
         order <- Repo.get!(Order, shipment.order_id),
         {:ok, site} <- Partners.fetch_site(integration, order.ship_from_gln),
         {:ok, reason} <- reason(params) do
      Idempotency.execute(integration, site, "shipment.cancel", key, {id, params}, fn ->
        shipment |> Map.fetch!(:id) |> Shipment.lock!() |> apply_cancel(integration, reason)
      end)
    end
  end

  defp apply_cancel(%Shipment{physical_state: "cancelled"} = shipment, integration, _reason),
    do: {:ok, 200, %{"data" => public(shipment, integration)}, nil}

  defp apply_cancel(%Shipment{physical_state: "dispatched"}, _integration, _reason),
    do: {:error, {:state_conflict, :already_dispatched}}

  defp apply_cancel(%Shipment{allocation_state: state}, _integration, _reason)
       when state in ["queued", "issuing"],
       do: {:error, :allocation_in_progress}

  defp apply_cancel(shipment, integration, reason) do
    case integration.role do
      :distributor -> Distributor.cancel_partner_shipment!(integration, shipment.id, reason)
      :manufacturer -> Manufacturing.cancel_partner_shipment!(integration, shipment.id)
    end

    cancelled =
      shipment
      |> Ecto.Changeset.change(physical_state: "cancelled")
      |> Repo.update!()

    data = public(cancelled, integration)
    {:ok, _} = Webhooks.emit(integration, "shipment.cancelled", data)
    Webhooks.Publisher.order_changed(cancelled.order_id)
    {:ok, 200, %{"data" => data}, nil}
  end

  defp public(shipment, %{role: :distributor} = integration),
    do: DistributorFulfilment.public(shipment, integration)

  defp public(shipment, integration), do: ManufacturerFulfilment.public(shipment, integration)

  defp reason(params) do
    case Map.get(params, "reason", "Cancelled by partner integration") do
      reason when is_binary(reason) and byte_size(reason) in 1..@max_reason -> {:ok, reason}
      _ -> {:error, {:validation, "reason", "Send a reason of up to #{@max_reason} bytes."}}
    end
  end
end
