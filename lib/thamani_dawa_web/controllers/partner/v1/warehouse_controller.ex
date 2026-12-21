defmodule ThamaniDawaWeb.Partner.V1.WarehouseController do
  @moduledoc "Distributor warehouse operations: receiving, stock and disposals."

  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2, require_key: 2]

  alias ThamaniDawa.Partners.{Disposals, Receiving, Stock}
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "receipts:read" when action in [:incoming, :show_receipt]
  plug :require_grant, "receipts:write" when action == :receive
  plug :require_grant, "stock:read" when action in [:stock, :resolve]
  plug :require_grant, "disposals:write" when action == :create_disposal
  plug :require_grant, "disposals:read" when action == :show_disposal
  plug :require_key when action in [:receive, :create_disposal]
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def incoming(conn, params), do: reply(conn, Receiving.incoming(integration(conn), params))

  def receive(conn, _params),
    do: reply(conn, Receiving.receive(integration(conn), key(conn), conn.body_params))

  def show_receipt(conn, %{"id" => id}) do
    case Receiving.fetch(integration(conn), id) do
      {:ok, data} -> json(conn, %{data: data})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def stock(conn, params), do: reply(conn, Stock.list(integration(conn), params))
  def resolve(conn, _params), do: reply(conn, Stock.resolve(integration(conn), conn.body_params))

  def create_disposal(conn, _params),
    do: reply(conn, Disposals.create(integration(conn), key(conn), conn.body_params))

  def show_disposal(conn, %{"id" => id}) do
    case Disposals.fetch(integration(conn), id) do
      {:ok, data} -> json(conn, %{data: data})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  defp reply(conn, {:ok, {status, body, location}}) do
    conn = if location, do: put_resp_header(conn, "location", location), else: conn
    conn |> put_status(status) |> json(body)
  end

  defp reply(conn, {:ok, page}), do: json(conn, page)
  defp reply(conn, {:error, reason}), do: ErrorJSON.send(conn, reason)

  defp integration(conn), do: conn.assigns.partner_integration
  defp key(conn), do: conn.assigns.partner_idempotency_key
end
