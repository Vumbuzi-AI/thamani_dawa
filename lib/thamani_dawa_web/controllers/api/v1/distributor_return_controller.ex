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
         create: :dist_returns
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

  defp mobile_user(conn), do: conn.assigns.current_mobile_user
end
