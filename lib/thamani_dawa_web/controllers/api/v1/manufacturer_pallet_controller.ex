defmodule ThamaniDawaWeb.Api.V1.ManufacturerPalletController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Manufacturing.PalletPacking
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Response

  action_fallback FallbackController

  plug ThamaniDawaWeb.Plugs.RequirePackerCapability,
       %{
         show: :mfg_view,
         create: :mfg_aggregate_pallet,
         scan: :mfg_aggregate_pallet,
         delete_scan: :mfg_aggregate_pallet,
         save: :mfg_aggregate_pallet
       }

  def create(conn, _params) do
    case PalletPacking.open_pallet(org_id(conn), {:mobile_user, mobile_user(conn)}) do
      {:ok, :existing, pallet} -> Response.data(conn, pallet)
      {:ok, :created, pallet} -> Response.data(conn, pallet, 201)
      {:error, reason} -> {:error, reason}
    end
  end

  def show(conn, %{"id" => id}) do
    case PalletPacking.get_pallet_box(org_id(conn), id, {:mobile_user, mobile_user(conn)}) do
      {:ok, pallet} -> Response.data(conn, pallet)
      {:error, reason} -> {:error, reason}
    end
  end

  def scan(conn, %{"id" => id} = params) do
    case PalletPacking.claim_shipper(
           org_id(conn),
           id,
           params["raw"],
           {:mobile_user, mobile_user(conn)}
         ) do
      {:ok, :repeat, scan} -> Response.data(conn, scan)
      {:ok, :created, scan} -> Response.data(conn, scan, 201)
      {:error, reason} -> {:error, reason}
    end
  end

  def delete_scan(conn, %{"id" => id, "sscc" => sscc}) do
    case PalletPacking.release_shipper(
           org_id(conn),
           id,
           sscc,
           {:mobile_user, mobile_user(conn)}
         ) do
      :ok -> send_resp(conn, 204, "")
      {:error, reason} -> {:error, reason}
    end
  end

  def save(conn, %{"id" => id} = params) do
    key =
      case get_req_header(conn, "idempotency-key") do
        [value] -> value
        _ -> ""
      end

    case PalletPacking.save_pallet(
           org_id(conn),
           id,
           key,
           params["order_number"],
           {:mobile_user, mobile_user(conn)}
         ) do
      {:ok, pallet} -> Response.data(conn, pallet)
      {:error, reason} -> {:error, reason}
    end
  end

  defp mobile_user(conn), do: conn.assigns.current_mobile_user
  defp org_id(conn), do: mobile_user(conn).organization_id
end
