defmodule ThamaniDawaWeb.Api.V1.DistributorShipmentController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.{MobileApi, ShipmentJson}
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Plugs.RequirePackerCapability

  action_fallback FallbackController

  plug RequirePackerCapability,
       %{
         index: :dist_view,
         search: :dist_view,
         show: :dist_view,
         labels: :dist_view,
         pick_list: :dist_view,
         packing_slip: :dist_view,
         select: :dist_shipment_prepare,
         prepare_packing: :dist_shipment_prepare,
         release: :dist_shipment_prepare,
         create_shipper: :dist_pack_shipper,
         update_shipper: :dist_pack_shipper,
         delete_shipper: :dist_pack_shipper,
         scan_item: :dist_pack_shipper,
         delete_item: :dist_pack_shipper,
         move_item: :dist_pack_shipper,
         create_pallet: :dist_aggregate_pallet,
         palletise: :dist_aggregate_pallet,
         add_to_pallet: :dist_aggregate_pallet,
         unwrap_pallet: :dist_aggregate_pallet,
         remove_from_pallet: :dist_aggregate_pallet,
         resolve_stock: :dist_pack_shipper,
         received_units: :dist_pack_shipper,
         import_stock_sscc: :dist_pack_shipper,
         submit: :dist_shipment_dispatch,
         reopen: :dist_shipment_prepare
       }

  def index(conn, params) do
    case MobileApi.list_shipments(mobile_user(conn), params) do
      {:ok, %{data: data, meta: meta}} -> Response.page(conn, data, meta)
      {:error, reason} -> {:error, reason}
    end
  end

  def search(conn, %{"order_number" => order_number}) do
    case MobileApi.search_shipments(mobile_user(conn), order_number) do
      {:ok, rows} -> Response.data(conn, rows)
      {:error, reason} -> {:error, reason}
    end
  end

  def search(_conn, _params), do: {:error, :bad_request}

  def show(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def labels(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, rows} <- MobileApi.shipment_labels(mobile_user(conn), shipment_id) do
      Response.data(conn, rows)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def pick_list(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, check} <- MobileApi.shipment_pick_list(mobile_user(conn), shipment_id) do
      Response.data(conn, check)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def prepare_packing(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, _} <- Distributor.prepare_planned_shippers(mobile_user(conn), shipment_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def select(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         result <- Distributor.select_shipment(mobile_user(conn), shipment_id),
         :ok <- confirm_select(result),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def release(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, _} <- Distributor.release_shipment(mobile_user(conn), shipment_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def create_shipper(conn, %{"id" => id} = params) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, shipper} <- Distributor.create_shipper(mobile_user(conn), shipment_id, params),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, %{shipment: shipment, shipper: ShipmentJson.shipper(shipper)}, 201)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def update_shipper(conn, %{"shipper_id" => shipper_id} = params) do
    with {:ok, _} <- Distributor.update_shipper(mobile_user(conn), shipper_id, params),
         {:ok, shipment_id} <- shipper_shipment_id(shipper_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def delete_shipper(conn, %{"shipper_id" => shipper_id}) do
    with {:ok, shipment_id} <- shipper_shipment_id(shipper_id),
         {:ok, _} <- Distributor.delete_shipper(mobile_user(conn), shipper_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Wraps loose shippers onto a new pallet: `shipper_ids`, optional `name`, `material_description`."
  def create_pallet(conn, %{"id" => id} = params) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, ids} <- shipper_ids(params),
         {:ok, pallet} <- Distributor.wrap_in_pallet(mobile_user(conn), shipment_id, ids, params),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, %{shipment: shipment, pallet: ShipmentJson.shipper(pallet)}, 201)
    end
  end

  @doc """
  Palletises shippers of an approved, not yet shipped shipment: `shipper_ids`.
  GS1 issues the pallet SSCC; `reissued_shipper_ids` lists shippers whose SSCC
  GS1 replaced, whose labels must be printed again.
  """
  def palletise(conn, %{"id" => id} = params) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, ids} <- shipper_ids(params),
         {:ok, %{pallet: pallet, reissued: reissued}} <-
           Distributor.palletise_approved(mobile_user(conn), shipment_id, ids),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(
        conn,
        %{
          shipment: shipment,
          pallet: ShipmentJson.shipper(pallet),
          reissued_shipper_ids: reissued
        },
        201
      )
    end
  end

  @doc "Puts more loose shippers onto an existing new pallet."
  def add_to_pallet(conn, %{"pallet_id" => pallet_id} = params) do
    with {:ok, ids} <- shipper_ids(params),
         {:ok, _pallet} <- Distributor.add_to_pallet(mobile_user(conn), pallet_id, ids),
         {:ok, shipment_id} <- shipper_shipment_id(pallet_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    end
  end

  @doc "Takes a new pallet apart; its shippers stay in the shipment."
  def unwrap_pallet(conn, %{"pallet_id" => pallet_id}) do
    with {:ok, shipment_id} <- shipper_shipment_id(pallet_id),
         {:ok, _} <- Distributor.unwrap_pallet(mobile_user(conn), pallet_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    end
  end

  @doc "Takes one shipper off its pallet."
  def remove_from_pallet(conn, %{"shipper_id" => shipper_id}) do
    with {:ok, shipment_id} <- shipper_shipment_id(shipper_id),
         {:ok, _} <- Distributor.remove_from_pallet(mobile_user(conn), shipper_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    end
  end

  defp shipper_ids(%{"shipper_ids" => [_ | _] = ids}), do: {:ok, ids}
  defp shipper_ids(_params), do: {:error, :no_shippers}

  def scan_item(conn, %{"shipper_id" => shipper_id} = params) do
    with {:ok, _} <- Distributor.scan_item(mobile_user(conn), shipper_id, params),
         {:ok, shipment_id} <- shipper_shipment_id(shipper_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(
        conn,
        ShipmentJson.with_active_line(shipment, shipper_id, params["line"]),
        201
      )
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def packing_slip(conn, %{"shipper_id" => shipper_id}) do
    with {:ok, id} <- parse_id(shipper_id),
         {:ok, slip} <- MobileApi.packing_slip(mobile_user(conn), id) do
      Response.data(conn, slip)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def delete_item(conn, %{"item_id" => item_id}) do
    with {:ok, shipment_id} <- item_shipment_id(item_id),
         {:ok, _} <- Distributor.delete_item(mobile_user(conn), item_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def move_item(conn, %{"item_id" => item_id} = params) do
    with {:ok, _} <-
           Distributor.move_item(mobile_user(conn), item_id, params["target_shipper_id"]),
         {:ok, shipment_id} <- item_shipment_id(item_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def resolve_stock(conn, %{"raw" => raw}) do
    case MobileApi.resolve_outbound_stock(mobile_user(conn), raw) do
      {:ok, payload} -> Response.data(conn, payload)
      {:error, reason} -> {:error, reason}
    end
  end

  def resolve_stock(_conn, _params), do: {:error, :bad_request}

  def received_units(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, units} <- MobileApi.received_units(mobile_user(conn), shipment_id) do
      Response.data(conn, units)
    end
  end

  def import_stock_sscc(conn, %{"id" => id} = params) do
    sscc = params["sscc"]
    mode = params["mode"] || "auto"

    with {:ok, shipment_id} <- parse_id(id),
         {:ok, shipment} <- import_stock(mobile_user(conn), shipment_id, sscc, mode) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def import_stock_sscc(_conn, _params), do: {:error, :bad_request}

  defp import_stock(user, shipment_id, sscc, "pallet"),
    do: MobileApi.import_pallet_sscc(user, shipment_id, sscc)

  defp import_stock(user, shipment_id, sscc, _mode),
    do: MobileApi.import_stock_sscc(user, shipment_id, sscc)

  def submit(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, _} <- Distributor.submit_shipment(mobile_user(conn), shipment_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def reopen(conn, %{"id" => id}) do
    with {:ok, shipment_id} <- parse_id(id),
         {:ok, _} <- Distributor.reopen_shipment(mobile_user(conn), shipment_id),
         {:ok, shipment} <- MobileApi.get_shipment(mobile_user(conn), shipment_id) do
      Response.data(conn, shipment)
    else
      {:error, reason} -> {:error, reason}
    end
  end

  defp mobile_user(conn), do: conn.assigns.current_mobile_user

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {value, ""} -> {:ok, value}
      _ -> {:error, :not_found}
    end
  end

  defp confirm_select({:ok, _}), do: :ok
  defp confirm_select({:unchanged, _}), do: :ok
  defp confirm_select({:error, reason}), do: {:error, reason}

  defp shipper_shipment_id(shipper_id) do
    case ThamaniDawa.Repo.get(ThamaniDawa.Distributor.Shipper, shipper_id) do
      %{shipment_id: id} when not is_nil(id) -> {:ok, id}
      _ -> {:error, :not_found}
    end
  end

  defp item_shipment_id(item_id) do
    case ThamaniDawa.Repo.get(ThamaniDawa.Distributor.ShipmentItem, item_id) do
      %{shipment_id: id} when not is_nil(id) -> {:ok, id}
      _ -> {:error, :not_found}
    end
  end
end
