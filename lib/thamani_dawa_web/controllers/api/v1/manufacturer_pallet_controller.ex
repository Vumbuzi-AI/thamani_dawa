defmodule ThamaniDawaWeb.Api.V1.ManufacturerPalletController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.{PalletLine, PalletPacking}
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Api.V1.Helpers
  alias ThamaniDawaWeb.Plugs.RequirePackerCapability

  action_fallback FallbackController

  plug RequirePackerCapability,
       %{
         destinations: :mfg_aggregate_pallet,
         current: :mfg_aggregate_pallet,
         open: :mfg_aggregate_pallet,
         ready: :mfg_shipment_prepare,
         show: :mfg_aggregate_pallet,
         scan: :mfg_aggregate_pallet,
         mint: :mfg_aggregate_pallet,
         release: :mfg_aggregate_pallet,
         verify: :mfg_aggregate_pallet,
         ship: :mfg_shipment_dispatch
       }

  def destinations(conn, params) do
    mobile_user = conn.assigns.current_mobile_user

    destinations =
      PalletPacking.list_destination_groups(
        mobile_user.organization_id,
        {:mobile_user, mobile_user},
        params["search"] || ""
      )

    Response.data(conn, %{destinations: destinations})
  end

  def current(conn, _params) do
    {:ok, pallet} = PalletLine.current(org_id(conn))
    Response.data(conn, pallet)
  end

  def open(conn, _params) do
    case PalletLine.open(org_id(conn)) do
      {:ok, pallet} -> Response.data(conn, pallet)
      {:error, reason} -> {:error, reason}
    end
  end

  def ready(conn, _params) do
    pallets =
      conn
      |> org_id()
      |> Manufacturing.list_dispatchable_units()
      |> Map.fetch!(:pallets)
      |> Enum.map(&ready_pallet/1)

    Response.data(conn, pallets)
  end

  def show(conn, %{"id" => id}) do
    case PalletLine.get(org_id(conn), id) do
      {:ok, pallet} -> Response.data(conn, pallet)
      {:error, reason} -> {:error, reason}
    end
  end

  def scan(conn, %{"id" => id} = params) do
    case PalletLine.scan(org_id(conn), id, params["raw"]) do
      {:ok, pallet} -> Response.data(conn, pallet)
      {:error, reason} -> {:error, reason}
    end
  end

  def mint(conn, %{"id" => id} = params) do
    case PalletLine.mint(org_id(conn), id, params["order_number"]) do
      {:ok, pallet} -> Response.data(conn, pallet)
      {:error, reason} -> {:error, reason}
    end
  end

  def release(conn, %{"id" => id}) do
    case PalletLine.release(org_id(conn), id) do
      :ok -> send_resp(conn, :no_content, "")
      {:error, reason} -> {:error, reason}
    end
  end

  def verify(conn, %{"id" => id} = params) do
    case PalletLine.verify(org_id(conn), id, params["raw"]) do
      {:ok, pallet} -> Response.data(conn, pallet)
      {:error, reason} -> {:error, reason}
    end
  end

  def ship(conn, %{"id" => id} = params) do
    with {:ok, pallet_id} <- Helpers.parse_id(id),
         {:ok, shipment} <-
           Manufacturing.dispatch_unit(
             org_id(conn),
             nil,
             {:pallet, pallet_id},
             ship_attrs(params)
           ) do
      Response.data(conn, shipped_pallet(shipment))
    end
  end

  defp ship_attrs(params) do
    case params["order_number"] do
      number when is_binary(number) ->
        case String.trim(number) do
          "" -> %{}
          trimmed -> %{"order_number" => trimmed}
        end

      _other ->
        %{}
    end
  end

  defp ready_pallet(pallet) do
    shippers = pallet.shipper_ssccs || []

    %{
      id: pallet.id,
      sscc: pallet.code,
      order_number: pallet.order_number,
      shipper_count: length(shippers),
      from_name: pallet.from_company_name,
      from_gln: pallet.from_gln,
      from_address: pallet.from_address,
      to_name: pallet.to_company_name,
      to_gln: pallet.to_gln,
      to_address: pallet.to_address,
      shippers: Enum.map(shippers, &ready_shipper/1)
    }
  end

  defp ready_shipper(shipper) do
    %{
      sscc: shipper.code,
      gtin: shipper.gtin,
      batch: shipper.batch,
      expiry_date: shipper.expiry_date
    }
  end

  defp shipped_pallet(shipment) do
    %{
      id: shipment.id,
      reference: shipment.reference,
      status: shipment.status,
      order_number: shipment.order_number,
      sscc: shipment_sscc(shipment),
      destination_company: shipment.destination_company,
      destination_gln: shipment.destination_gln
    }
  end

  defp shipment_sscc(shipment) do
    shipment.shipper_ssccs
    |> List.wrap()
    |> Enum.find_value(fn shipper ->
      case shipper.pallet do
        %{code: code} when is_binary(code) and code != "" -> code
        _other -> nil
      end
    end)
  end

  defp org_id(conn), do: conn.assigns.current_mobile_user.organization_id
end
