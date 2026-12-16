defmodule ThamaniDawaWeb.Api.V1.DistributorReturnController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Distributor.MobileApi
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Plugs.RequirePackerCapability

  action_fallback FallbackController

  plug RequirePackerCapability,
       %{
         index: :dist_returns,
         create: :dist_returns,
         customer_index: :dist_returns,
         customer_create: :dist_returns,
         customer_show: :dist_returns,
         customer_add_item: :dist_returns,
         customer_remove_item: :dist_returns,
         customer_receive: :dist_returns,
         customer_condition: :dist_returns,
         customer_inspect: :dist_returns,
         customer_complete: :dist_returns
       }

  def index(conn, params) do
    case MobileApi.list_returns(mobile_user(conn), params) do
      {:ok, rows} -> Response.data(conn, rows)
      {:error, reason} -> {:error, reason}
    end
  end

  def create(conn, params) do
    case MobileApi.create_supplier_return(mobile_user(conn), params) do
      {:ok, shipment} -> Response.data(conn, shipment, 201)
      {:error, reason} -> {:error, reason}
    end
  end

  def customer_index(conn, _params),
    do: respond(conn, MobileApi.list_customer_returns(mobile_user(conn)))

  def customer_create(conn, params) do
    with {:ok, result} <- MobileApi.create_customer_return(mobile_user(conn), params) do
      Response.data(conn, result, 201)
    end
  end

  def customer_show(conn, %{"id" => id}),
    do: respond(conn, MobileApi.customer_return(mobile_user(conn), id))

  def customer_add_item(conn, %{"id" => id} = params) do
    with {:ok, result} <- MobileApi.add_customer_return_item(mobile_user(conn), id, params) do
      Response.data(conn, result, 201)
    end
  end

  def customer_remove_item(conn, %{"id" => id, "item_id" => item_id}),
    do: respond(conn, MobileApi.remove_customer_return_item(mobile_user(conn), id, item_id))

  def customer_receive(conn, %{"id" => id}),
    do: respond(conn, MobileApi.receive_customer_return(mobile_user(conn), id))

  def customer_condition(conn, %{"id" => id, "item_id" => item_id} = params),
    do:
      respond(
        conn,
        MobileApi.condition_customer_return_item(
          mobile_user(conn),
          id,
          item_id,
          params["condition"]
        )
      )

  def customer_inspect(conn, %{"id" => id}),
    do: respond(conn, MobileApi.inspect_customer_return(mobile_user(conn), id))

  def customer_complete(conn, %{"id" => id}),
    do: respond(conn, MobileApi.complete_customer_return(mobile_user(conn), id))

  defp respond(conn, {:ok, result}), do: Response.data(conn, result)
  defp respond(_conn, {:error, reason}), do: {:error, reason}

  defp mobile_user(conn), do: conn.assigns.current_mobile_user
end
