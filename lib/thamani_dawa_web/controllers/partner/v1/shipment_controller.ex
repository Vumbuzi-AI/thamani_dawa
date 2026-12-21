defmodule ThamaniDawaWeb.Partner.V1.ShipmentController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2, require_key: 2]

  alias ThamaniDawa.Partners.{DistributorFulfilment, ManufacturerFulfilment, Shipment}
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "shipments:read" when action in [:show, :index]
  plug :require_grant, "shipments:write" when action in [:create, :cancel]
  plug :require_grant, "shipments:dispatch" when action == :dispatch
  plug :require_key when action in [:create, :dispatch, :cancel]
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def create(conn, %{"order_id" => order_id}) do
    with {:ok, module} <- fulfilment(conn) do
      reply(
        conn,
        module.create(
          integration(conn),
          conn.assigns.partner_idempotency_key,
          order_id,
          conn.body_params
        )
      )
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def cancel(conn, %{"id" => id}) do
    reply(
      conn,
      ThamaniDawa.Partners.Cancellation.cancel(
        integration(conn),
        conn.assigns.partner_idempotency_key,
        id,
        conn.body_params
      )
    )
  end

  def dispatch(conn, %{"id" => id}) do
    with {:ok, module} <- fulfilment(conn) do
      reply(
        conn,
        module.dispatch(
          integration(conn),
          conn.assigns.partner_idempotency_key,
          id,
          conn.body_params
        )
      )
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    respond(conn, Shipment.fetch(integration(conn), id))
  end

  def index(conn, %{"external_shipment_id" => reference, "ship_from_gln" => gln}) do
    respond(conn, Shipment.fetch_external(integration(conn), reference, gln))
  end

  def index(conn, params)
      when not is_map_key(params, "external_shipment_id") and
             not is_map_key(params, "ship_from_gln") do
    with {:ok, module} <- fulfilment(conn),
         {:ok, page} <-
           ThamaniDawa.Partners.list_page(
             Shipment,
             integration(conn),
             params,
             &module.public(&1, integration(conn))
           ) do
      json(conn, page)
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def index(conn, _params) do
    ErrorJSON.send(
      conn,
      {:validation, "query", "Provide external_shipment_id and ship_from_gln."}
    )
  end

  defp respond(conn, result) do
    with {:ok, shipment} <- result,
         {:ok, module} <- fulfilment(conn) do
      json(conn, %{data: module.public(shipment, integration(conn))})
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  defp reply(conn, {:ok, {status, body, location}}) do
    conn = if location, do: put_resp_header(conn, "location", location), else: conn
    conn |> put_status(status) |> json(body)
  end

  defp reply(conn, {:error, reason}), do: ErrorJSON.send(conn, reason)

  defp integration(conn), do: conn.assigns.partner_integration

  defp fulfilment(%{assigns: %{partner_integration: %{role: :distributor}}}),
    do: {:ok, DistributorFulfilment}

  defp fulfilment(%{assigns: %{partner_integration: %{role: :manufacturer}}}),
    do: {:ok, ManufacturerFulfilment}

  defp fulfilment(_conn), do: {:error, :forbidden}
end
