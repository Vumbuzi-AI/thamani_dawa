defmodule ThamaniDawaWeb.Api.V1.DistributorReceivingController do
  use ThamaniDawaWeb, :controller

  require Logger

  alias ThamaniDawa.Distributor.MobileApi
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Plugs.RequirePackerCapability

  action_fallback FallbackController

  plug RequirePackerCapability,
       %{
         incoming: :dist_receive,
         resolve_unit: :dist_receive,
         receive_units: :dist_receive,
         receipts: :dist_receive,
         receipt: :dist_receive,
         receipt_by_sscc: :dist_receive,
         resolve_sscc: :dist_receive,
         receive_consignment: :dist_receive,
         receive_sealed: :dist_receive
       }

  def incoming(conn, _params) do
    case MobileApi.incoming_consignments(mobile_user(conn)) do
      {:ok, rows} -> Response.data(conn, rows)
      {:error, reason} -> {:error, reason}
    end
  end

  def resolve_unit(conn, params) do
    with {:ok, unit} <- MobileApi.resolve_loose_unit(mobile_user(conn), params) do
      Response.data(conn, unit)
    end
  end

  def receive_units(conn, params) do
    with {:ok, receipt} <- MobileApi.receive_loose_units(mobile_user(conn), params) do
      Response.data(conn, receipt, 201)
    end
  end

  def receipts(conn, _params) do
    with {:ok, rows} <- ThamaniDawa.Distributor.MobileReceipts.list(mobile_user(conn)) do
      Response.data(conn, rows)
    end
  end

  def receipt_by_sscc(conn, params) do
    with {:ok, row} <-
           ThamaniDawa.Distributor.MobileReceipts.find_by_sscc(mobile_user(conn), params["sscc"]) do
      Response.data(conn, row)
    end
  end

  def receipt(conn, %{"id" => id}) do
    with {:ok, row} <- ThamaniDawa.Distributor.MobileReceipts.detail(mobile_user(conn), id) do
      Response.data(conn, row)
    end
  end

  def resolve_sscc(conn, %{"sscc" => sscc}) do
    Logger.warning("[receive-line] http.resolve sscc=#{sscc}")

    case MobileApi.resolve_inbound_sscc(mobile_user(conn), sscc) do
      {:ok, shipper} ->
        Logger.warning("[receive-line] http.resolve.ok sscc=#{sscc} units=#{shipper.unit_count}")
        Response.data(conn, shipper)

      {:error, reason} ->
        Logger.warning("[receive-line] http.resolve.error sscc=#{sscc} reason=#{inspect(reason)}")
        {:error, reason}
    end
  end

  def resolve_sscc(_conn, _params), do: {:error, :bad_request}

  def receive_consignment(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, receipt} <- MobileApi.receive_consignment(mobile_user(conn), shipment_id) do
      Response.data(conn, receipt)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def receive_sealed(conn, params) do
    sscc = params["sscc"]
    Logger.warning("[receive-line] http.record sscc=#{sscc}")

    with {:ok, receipt} <-
           MobileApi.receive_sealed_shipper(
             mobile_user(conn),
             sscc,
             params["posting_key"] || Ecto.UUID.generate(),
             damaged_serials(params["damaged_serials"])
           ) do
      Logger.warning("[receive-line] http.record.ok sscc=#{sscc} receipt=#{receipt.number}")
      Response.data(conn, receipt)
    else
      {:error, reason} ->
        Logger.warning("[receive-line] http.record.error sscc=#{sscc} reason=#{inspect(reason)}")
        {:error, reason}
    end
  end

  defp mobile_user(conn), do: conn.assigns.current_mobile_user

  defp damaged_serials(list) when is_list(list) do
    list
    |> Enum.flat_map(fn
      serial when is_binary(serial) ->
        case String.trim(serial) do
          "" -> []
          trimmed -> [trimmed]
        end

      _other ->
        []
    end)
    |> Enum.uniq()
  end

  defp damaged_serials(_other), do: []

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {value, ""} -> {:ok, value}
      _ -> {:error, :not_found}
    end
  end
end
