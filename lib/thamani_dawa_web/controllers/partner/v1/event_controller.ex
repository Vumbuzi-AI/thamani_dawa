defmodule ThamaniDawaWeb.Partner.V1.EventController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2]

  alias ThamaniDawa.Partners.Events
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "events:read"
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def index(conn, params) do
    case Events.list(conn.assigns.partner_integration, params) do
      {:ok, page} -> json(conn, page)
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    case Events.fetch(conn.assigns.partner_integration, id) do
      {:ok, event} -> json(conn, %{data: event})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end
end
