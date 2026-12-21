defmodule ThamaniDawaWeb.Partner.V1.OrderController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2, require_key: 2]
  alias ThamaniDawa.Partners.Order
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "orders:write" when action == :create
  plug :require_grant, "orders:read" when action in [:show, :index]
  plug :require_key when action == :create
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def create(conn, _params) do
    case Order.create(
           conn.assigns.partner_integration,
           conn.assigns.partner_idempotency_key,
           conn.body_params
         ) do
      {:ok, {status, body, location}} ->
        conn |> put_resp_header("location", location) |> put_status(status) |> json(body)

      {:error, reason} ->
        ErrorJSON.send(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    respond(conn, Order.fetch(conn.assigns.partner_integration, id))
  end

  def index(conn, %{"external_order_id" => reference} = params)
      when is_binary(reference) and byte_size(reference) in 1..128 and
             (not is_map_key(params, "ship_from_gln") or
                is_binary(:erlang.map_get("ship_from_gln", params))) do
    gln = params["ship_from_gln"]

    if String.contains?(reference, <<0>>) do
      ErrorJSON.send(
        conn,
        {:validation, "external_order_id", "Provide a valid external reference."}
      )
    else
      respond(conn, Order.fetch_external(conn.assigns.partner_integration, reference, gln))
    end
  end

  def index(conn, params)
      when not is_map_key(params, "external_order_id") and not is_map_key(params, "ship_from_gln") do
    case ThamaniDawa.Partners.list_page(
           Order,
           conn.assigns.partner_integration,
           params,
           &Order.public/1
         ) do
      {:ok, page} -> json(conn, page)
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def index(conn, _params) do
    ErrorJSON.send(
      conn,
      {:validation, "query",
       "Provide external_order_id, with ship_from_gln when you have more than one location."}
    )
  end

  defp respond(conn, {:ok, order}), do: json(conn, %{data: Order.public(order)})
  defp respond(conn, {:error, reason}), do: ErrorJSON.send(conn, reason)
end
