defmodule ThamaniDawaWeb.Partner.V1.OutboundShipmentController do
  @moduledoc """
  Shipments prepared in the portal or the mobile app at the integration's
  sites. The same shape as the `outbound_shipment.*` webhooks.
  """

  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2]

  alias ThamaniDawa.Partners.OutboundShipments
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "shipments:read"
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def index(conn, params) do
    case OutboundShipments.list(conn.assigns.partner_integration, params) do
      {:ok, page} -> json(conn, page)
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    case OutboundShipments.fetch(conn.assigns.partner_integration, id) do
      {:ok, shipment} -> json(conn, %{data: shipment})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end
end
