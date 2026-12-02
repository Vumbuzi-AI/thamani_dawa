defmodule ThamaniDawa.Distributor.MobileApi do
  @moduledoc """
  Distributor warehouse mobile: receiving and outbound shipment packing.
  """

  import Ecto.Query, warn: false

  require Logger

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.{Batch, LogisticUnit}
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.{MobileInboundResolve, MobileUser, Shipment, ShipmentJson, Shipper}
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawa.GS1Encoder
  alias ThamaniDawa.Gtin
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Shipment, as: ManufacturerShipment
  alias ThamaniDawa.Manufacturing.ShipperSscc, as: ManufacturerShipperSscc
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  def incoming_consignments(%MobileUser{} = mobile_user) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_receive),
         %Site{id: site_id} <- site!(mobile_user),
         {:ok, scope} <- receive_scope(mobile_user) do
      scope
      |> Manufacturing.list_incoming_shipments(site_id: site_id)
      |> Enum.map(&incoming_consignment_json/1)
      |> then(&{:ok, &1})
    end
  end

  def resolve_inbound_sscc(%MobileUser{} = mobile_user, sscc) when is_binary(sscc) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_receive),
         {:ok, shipper} <- lookup_sscc(sscc, mobile_user.organization_id) do
      MobileInboundResolve.put(mobile_user.id, sscc, shipper)
      {:ok, inbound_shipper_json(shipper, mobile_user)}
    end
  end

  def receive_consignment(%MobileUser{} = mobile_user, shipment_id) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_receive),
         %Site{} = site <- site!(mobile_user),
         {:ok, scope} <- receive_scope(mobile_user) do
      case GoodsReceipts.receive_consignment(scope, site, shipment_id) do
        {:ok, receipt} ->
          {:ok,
           %{
             receipt_id: receipt.id,
             number: receipt.number,
             received_at: DateTime.to_iso8601(receipt.received_at)
           }}

        error ->
          error
      end
    end
  end

  def receive_sealed_shipper(%MobileUser{} = mobile_user, sscc, posting_key) do
    Logger.warning(
      "[receive-line] record.start user=#{mobile_user.id} org=#{mobile_user.organization_id} sscc=#{sscc}"
    )

    result =
      with :ok <- Authorization.authorize_packer(mobile_user, :dist_receive),
           %Site{id: site_id} <- site!(mobile_user),
           {:ok, shipper} <- lookup_sscc_for_receipt(mobile_user, sscc),
           {:ok, items} <- sealed_items(shipper, site_id),
           {:ok, actor_id} <- receipt_actor_id(mobile_user.organization_id) do
        origin = receipt_origin(shipper, sscc)

        Logger.warning(
          "[receive-line] record.posting user=#{mobile_user.id} sscc=#{sscc} items=#{length(items)} origin_gln=#{origin && origin.gln}"
        )

        case GoodsReceipts.receive_delivery(
               mobile_user.organization_id,
               actor_id,
               items,
               posting_key,
               origin
             ) do
          {:ok, receipt} ->
            MobileInboundResolve.forget(mobile_user.id, sscc)

            {:ok,
             %{
               receipt_id: receipt.id,
               number: receipt.number,
               sscc: sscc,
               received_at: DateTime.to_iso8601(receipt.received_at)
             }}

          error ->
            error
        end
      end

    case result do
      {:ok, receipt} ->
        Logger.warning(
          "[receive-line] record.ok user=#{mobile_user.id} sscc=#{sscc} receipt=#{receipt.number}"
        )

      {:error, reason} ->
        Logger.warning(
          "[receive-line] record.error user=#{mobile_user.id} sscc=#{sscc} reason=#{inspect(reason)}"
        )
    end

    result
  end

  def list_shipments(%MobileUser{} = mobile_user, opts) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_view) do
      shipments = Distributor.list_shipments_for_mobile_user(mobile_user, opts)

      {:ok,
       %{
         data: Enum.map(shipments, &ShipmentJson.shipment/1),
         meta: %{
           page: opts["page"] || opts[:page] || 1,
           total: Distributor.count_shipments_for_mobile_user(mobile_user, opts)
         }
       }}
    end
  end

  def search_shipments(%MobileUser{} = mobile_user, order_number) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_view) do
      shipments =
        Distributor.search_shipments_for_mobile_user(mobile_user, %{order_number: order_number})

      {:ok, Enum.map(shipments, &ShipmentJson.shipment_summary/1)}
    end
  end

  def get_shipment(%MobileUser{} = mobile_user, id) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_view),
         {:ok, shipment} <- Distributor.get_shipment_for_mobile_user(mobile_user, id) do
      {:ok, ShipmentJson.shipment(shipment)}
    end
  end

  def shipment_labels(%MobileUser{} = mobile_user, id) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_view),
         {:ok, shipment} <- Distributor.get_selected_shipment_for_mobile_user(mobile_user, id) do
      {:ok, ShipmentJson.labels(shipment)}
    end
  end

  def resolve_outbound_stock(%MobileUser{} = mobile_user, raw) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_shipment_prepare),
         %Site{id: site_id} <- site!(mobile_user) do
      raw = String.trim(raw || "")

      case GS1Decoder.extract_sscc(raw) do
        {:ok, sscc} ->
          resolve_sscc_stock(mobile_user.organization_id, site_id, sscc)

        :error ->
          resolve_unit_stock(mobile_user.organization_id, site_id, raw)
      end
    end
  end

  def import_stock_sscc(%MobileUser{} = mobile_user, shipment_id, sscc) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_shipment_prepare),
         %Site{id: site_id} <- site!(mobile_user),
         {:ok, stock} <- resolve_sscc_stock(mobile_user.organization_id, site_id, sscc),
         {:ok, shipment} <- ensure_draft_shipment(mobile_user, shipment_id) do
      import_stock_into_shipment(mobile_user, shipment, stock)
    end
  end

  def import_pallet_sscc(%MobileUser{} = mobile_user, shipment_id, sscc) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_shipment_prepare),
         %Site{id: site_id} <- site!(mobile_user),
         {:ok, %{kind: "pallet", shippers: children}} <-
           resolve_sscc_stock(mobile_user.organization_id, site_id, sscc),
         {:ok, shipment} <- ensure_draft_shipment(mobile_user, shipment_id),
         {:ok, shipment} <- import_pallet_children(mobile_user, shipment, children) do
      {:ok, shipment}
    else
      {:ok, %{kind: _}} -> {:error, {:invalid, "That SSCC is not a pallet."}}
      error -> error
    end
  end

  defp resolve_sscc_stock(organization_id, site_id, sscc) do
    case Repo.get_by(LogisticUnit, organization_id: organization_id, sscc: sscc, status: :active) do
      %LogisticUnit{kind: :pallet} = unit ->
        {:ok,
         %{
           kind: "pallet",
           sscc: sscc,
           logistic_unit_id: unit.id,
           shippers: child_shippers_json(organization_id, unit.id)
         }}

      %LogisticUnit{kind: :case} = unit ->
        items = unit_items_json(organization_id, unit.id, site_id)

        if items != [] do
          {:ok,
           %{
             kind: "shipper",
             sscc: sscc,
             logistic_unit_id: unit.id,
             items: items
           }}
        else
          sscc_stock_from_contents(organization_id, site_id, sscc)
        end

      nil ->
        sscc_stock_from_contents(organization_id, site_id, sscc)
    end
  end

  defp sscc_stock_from_contents(organization_id, site_id, sscc) do
    api_token = Organizations.gs1_api_key(organization_id)

    case Distributor.lookup_shipper_by_sscc(sscc, api_token: api_token) do
      {:ok, shipper} ->
        items = gs1_items_for_dispatch(organization_id, site_id, shipper)

        if items != [] do
          {:ok, %{kind: "standalone_shipper", sscc: sscc, items: items, source: "gs1"}}
        else
          local_sscc_stock(organization_id, site_id, sscc)
        end

      {:error, :not_found} ->
        local_sscc_stock(organization_id, site_id, sscc)

      {:error, _} ->
        case local_sscc_stock(organization_id, site_id, sscc) do
          {:ok, _} = ok -> ok
          {:error, :not_found} -> {:error, :unavailable}
        end
    end
  end

  defp gs1_items_for_dispatch(organization_id, site_id, shipper) do
    shipper.items
    |> Enum.filter(&serial_on_hand?(organization_id, site_id, &1))
    |> Enum.map(&gs1_item_to_stock_line/1)
  end

  defp gs1_item_to_stock_line(item) do
    batch = %Batch{
      gtin: item.gtin,
      batch_no: item.batch,
      manufacture_date: item.production_date,
      expiry_date: item.expiry_date
    }

    %{
      gtin: item.gtin,
      batch: item.batch,
      serial: item.serial,
      production_date: date(item.production_date),
      expiry_date: date(item.expiry_date),
      product_name: item.product_name,
      raw_data_matrix: datamatrix(batch, item.serial)
    }
  end

  defp serial_on_hand?(organization_id, site_id, %{gtin: gtin, serial: serial, batch: batch})
       when is_binary(gtin) and is_binary(serial) and is_binary(batch) do
    normalized_gtin =
      case Gtin.normalize(gtin) do
        {:ok, value} -> value
        _ -> gtin
      end

    Repo.exists?(
      from b in Batch,
        where:
          b.organization_id == ^organization_id and b.site_id == ^site_id and
            b.gtin in ^gtin_variants(normalized_gtin, gtin) and b.batch_no == ^batch and
            b.status == :active and b.remaining_quantity > 0 and
            (b.serial == ^serial or ^serial in b.serials)
    )
  end

  defp gtin_variants(normalized, raw) do
    Enum.uniq([normalized, raw, String.trim_leading(raw, "0"), String.pad_leading(raw, 14, "0")])
  end

  defp serial_on_hand?(_, _, _), do: false

  defp resolve_unit_stock(organization_id, site_id, raw) do
    with {:ok, parsed} <- GS1Decoder.parse(raw),
         {:ok, batch} <- stock_batch(organization_id, site_id, parsed) do
      {:ok,
       %{
         kind: "unit",
         gtin: parsed.gtin,
         batch: parsed.batch_no,
         serial: parsed.serial,
         product_name: batch.product && batch.product.generic_name
       }}
    else
      _ -> {:error, :invalid_scan}
    end
  end

  defp import_stock_into_shipment(mobile_user, %Shipment{} = shipment, %{
         kind: kind,
         items: items
       })
       when kind in ["shipper", "standalone_shipper"] do
    with :ok <- ensure_import_items(items),
         {:ok, shipper} <-
           Distributor.create_shipper(mobile_user, shipment.id, %{name: "Imported case"}) do
      Enum.reduce_while(items, {:ok, shipper}, fn item, {:ok, current} ->
        # Rely on the server's GS1 parse; extra client fields can trigger :parsed_mismatch
        # when the DataMatrix omits dates.
        attrs = %{"raw_data_matrix" => item[:raw_data_matrix] || item["raw_data_matrix"]}

        case Distributor.scan_item(mobile_user, current.id, attrs) do
          {:ok, _} -> {:cont, {:ok, current}}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)
      |> case do
        {:ok, _} ->
          imported_count =
            Repo.aggregate(
              from(i in ThamaniDawa.Distributor.ShipmentItem, where: i.shipper_id == ^shipper.id),
              :count
            )

          if imported_count > 0 do
            get_shipment(mobile_user, shipment.id)
          else
            _ = Distributor.delete_shipper(mobile_user, shipper.id)
            {:error, :invalid_scan}
          end

        {:error, _} = error ->
          _ = Distributor.delete_shipper(mobile_user, shipper.id)
          error
      end
    end
  end

  defp import_pallet_children(mobile_user, %Shipment{} = shipment, children)
       when is_list(children) do
    Enum.reduce_while(children, {:ok, shipment}, fn child, {:ok, current} ->
      sscc = Map.get(child, :sscc) || Map.get(child, "sscc")

      case import_child_sscc(mobile_user, current, sscc) do
        {:ok, next} -> {:cont, {:ok, next}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp import_child_sscc(mobile_user, %Shipment{} = shipment, sscc) when is_binary(sscc) do
    with %Site{id: site_id} <- site!(mobile_user),
         {:ok, stock} <- resolve_sscc_stock(mobile_user.organization_id, site_id, sscc),
         {:ok, next} <- import_stock_into_shipment(mobile_user, shipment, stock) do
      {:ok, next}
    end
  end

  defp import_stock_into_shipment(_mobile_user, _shipment, %{kind: "pallet"}),
    do:
      {:error,
       {:invalid,
        "Use import pallet for whole-pallet dispatch, or scan a case SSCC from the pallet."}}

  defp import_stock_into_shipment(_mobile_user, _shipment, _other),
    do: {:error, :invalid_scan}

  defp lookup_sscc(sscc, organization_id) do
    api_token = Organizations.gs1_api_key(organization_id)

    case Distributor.lookup_shipper_by_sscc(sscc, api_token: api_token) do
      {:ok, shipper} -> {:ok, shipper}
      {:error, :not_found} -> {:error, :not_found}
      {:error, _} -> {:error, :unavailable}
    end
  end

  defp lookup_sscc_for_receipt(%MobileUser{} = mobile_user, sscc) do
    case MobileInboundResolve.get(mobile_user.id, sscc) do
      {:ok, shipper} ->
        {:ok, shipper}

      :miss ->
        lookup_sscc(sscc, mobile_user.organization_id)
    end
  end

  defp receive_scope(%MobileUser{} = mobile_user) do
    with {:ok, actor_id} <- receipt_actor_id(mobile_user.organization_id) do
      user = %User{
        id: actor_id,
        organization_id: mobile_user.organization_id,
        is_active: true,
        roles: []
      }

      {:ok,
       %Scope{
         user: user,
         organization_id: mobile_user.organization_id,
         current_site_id: mobile_user.site_id,
         capabilities: MapSet.new([:dist_receive, :dist_view])
       }}
    end
  end

  defp receive_scope(_), do: {:error, :account_inactive}

  defp receipt_actor_id(organization_id) do
    actor =
      Repo.one(
        from u in User,
          where: u.organization_id == ^organization_id and u.is_active,
          order_by: [desc: :id],
          limit: 1
      )

    if actor, do: {:ok, actor.id}, else: {:error, :account_inactive}
  end

  defp site!(%MobileUser{site: %Site{} = site, site_id: id}) when not is_nil(id), do: site

  defp site!(%MobileUser{site_id: id}) when is_integer(id) do
    case Repo.get(Site, id) do
      %Site{} = site -> site
      nil -> {:error, :site_required}
    end
  end

  defp site!(_), do: {:error, :site_required}

  defp ensure_draft_shipment(mobile_user, shipment_id) do
    case Distributor.get_shipment_for_mobile_user(mobile_user, shipment_id) do
      {:ok, shipment} -> {:ok, shipment}
      error -> error
    end
  end

  defp sealed_items(shipper, site_id) do
    if shipper.items == [] and shipper.unit_count && shipper.gtin do
      attrs = %{
        "product_id" => nil,
        "site_id" => site_id,
        "gtin" => shipper.gtin,
        "batch_no" => shipper.batch,
        "manufacture_date" => shipper.production_date,
        "expiry_date" => shipper.expiry_date,
        "quantity" => shipper.unit_count,
        "sscc" => shipper.sscc,
        "serials" => []
      }

      {:ok, [%{attrs: attrs}]}
    else
      items =
        Enum.map(shipper.items, fn item ->
          %{
            attrs: %{
              "site_id" => site_id,
              "gtin" => item.gtin,
              "batch_no" => item.batch,
              "manufacture_date" => item.production_date,
              "expiry_date" => item.expiry_date,
              "quantity" => 1,
              "serial" => item.serial,
              "sscc" => shipper.sscc
            }
          }
        end)

      if items == [], do: {:error, :unavailable}, else: {:ok, items}
    end
  end

  defp inbound_shipper_json(shipper, mobile_user) do
    platform = manufacturer_platform_shipper(shipper.sscc)
    destination_mismatch = destination_mismatch?(shipper, platform, mobile_user)

    %{
      sscc: shipper.sscc,
      unit_count: shipper.unit_count || length(shipper.items || []),
      product_name: shipper.product_name,
      gtin: shipper.gtin,
      batch: shipper.batch,
      production_date: date(shipper.production_date),
      expiry_date: date(shipper.expiry_date),
      origin: inbound_origin_json(shipper, platform),
      destination: inbound_destination_json(shipper, platform),
      destination_mismatch: destination_mismatch,
      sealed: shipper.items == [] && not is_nil(shipper.unit_count),
      items: Enum.map(shipper.items || [], &inbound_item_json/1),
      contents_unavailable: shipper.items == [] && is_nil(shipper.unit_count)
    }
  end

  defp inbound_item_json(item) do
    %{
      gtin: item.gtin,
      batch: item.batch,
      serial: item.serial,
      production_date: date(item.production_date),
      expiry_date: date(item.expiry_date),
      product_name: item.product_name
    }
  end

  defp incoming_consignment_json(%ManufacturerShipment{} = shipment) do
    %{
      id: shipment.id,
      reference: shipment.reference,
      status: shipment.status,
      destination_site: shipment.destination_site && shipment.destination_site.name,
      shipper_count: length(shipment.shipper_ssccs || []),
      shipped_at: iso8601(shipment.shipped_at)
    }
  end

  defp party_json(%{origin_gln: _} = shipment, :origin) do
    %{
      gln: shipment.origin_gln,
      company: shipment.origin_company,
      address: shipment.origin_address
    }
  end

  defp party_json(%{destination_gln: _} = shipment, :destination) do
    %{
      gln: shipment.destination_gln,
      company: shipment.destination_company,
      address: shipment.destination_address
    }
  end

  defp party_json(_, _), do: nil

  defp inbound_origin_json(shipper, platform) do
    party_json(shipper.shipment, :origin) ||
      platform_party(platform, :origin)
  end

  defp inbound_destination_json(shipper, platform) do
    party_json(shipper.shipment, :destination) ||
      platform_party(platform, :destination)
  end

  defp platform_party(%ManufacturerShipperSscc{} = shipper, :origin) do
    %{
      gln: shipper.from_gln,
      company: shipper.from_company_name,
      address: shipper.from_address
    }
  end

  defp platform_party(%ManufacturerShipperSscc{} = shipper, :destination) do
    %{
      gln: shipper.to_gln,
      company: shipper.to_company_name,
      address: shipper.to_address
    }
  end

  defp platform_party(_, _), do: nil

  defp destination_mismatch?(shipper, platform, mobile_user) do
    site_gln =
      case mobile_user do
        %MobileUser{site: %Site{gln: gln}} when is_binary(gln) -> gln
        _ -> nil
      end

    dest_gln =
      case shipper.shipment do
        %{destination_gln: gln} when is_binary(gln) and gln != "" -> gln
        _ -> platform && platform.to_gln
      end

    case {dest_gln, site_gln} do
      {dest, site} when is_binary(dest) and is_binary(site) -> dest != site
      _ -> false
    end
  end

  defp receipt_origin(shipper, sscc) do
    cond do
      shipper.shipment ->
        %{
          gln: shipper.shipment.origin_gln,
          company: shipper.shipment.origin_company,
          address: shipper.shipment.origin_address,
          po_box: shipper.shipment.origin_po_box,
          site_id: shipper.shipment.origin_site_id
        }

      true ->
        case manufacturer_platform_shipper(sscc) do
          %ManufacturerShipperSscc{from_gln: gln} = platform when is_binary(gln) and gln != "" ->
            %{
              gln: gln,
              company: platform.from_company_name,
              address: platform.from_address
            }

          _ ->
            nil
        end
    end
  end

  defp manufacturer_platform_shipper(sscc) when is_binary(sscc) do
    Repo.one(from s in ManufacturerShipperSscc, where: s.code == ^sscc, limit: 1)
  end

  defp local_sscc_stock(organization_id, site_id, sscc) do
    items =
      organization_id
      |> batches_for_sscc(site_id, sscc)
      |> batch_item_lines()

    if items == [] do
      {:error, :not_found}
    else
      {:ok, %{kind: "standalone_shipper", sscc: sscc, items: items, source: "local"}}
    end
  end

  defp batches_for_sscc(organization_id, site_id, sscc) do
    Repo.all(
      from b in Batch,
        where:
          b.organization_id == ^organization_id and b.site_id == ^site_id and b.sscc == ^sscc and
            b.status == :active and b.remaining_quantity > 0,
        preload: [:product]
    )
  end

  defp batch_item_lines(batches) do
    Enum.flat_map(batches, fn batch ->
      batch_serials(batch)
      |> Enum.map(fn serial ->
        %{
          gtin: batch.gtin,
          batch: batch.batch_no,
          serial: serial,
          production_date: date(batch.manufacture_date),
          expiry_date: date(batch.expiry_date),
          product_name: batch.product && batch.product.generic_name,
          raw_data_matrix: datamatrix(batch, serial)
        }
      end)
    end)
  end

  defp batch_serials(%Batch{serial: serial, serials: serials}) do
    cond do
      is_list(serials) and serials != [] -> serials
      is_binary(serial) and serial != "" -> [serial]
      true -> []
    end
  end

  defp ensure_import_items(items) when is_list(items) and items != [] do
    if Enum.any?(items, &importable_item?/1), do: :ok, else: {:error, :invalid_scan}
  end

  defp ensure_import_items(_), do: {:error, :invalid_scan}

  defp importable_item?(item) do
    serial = item[:serial] || item["serial"]
    matrix = item[:raw_data_matrix] || item["raw_data_matrix"]
    is_binary(serial) and serial != "" and is_binary(matrix) and matrix != ""
  end

  defp unit_items_json(organization_id, unit_id, site_id) do
    Repo.all(
      from b in Batch,
        where:
          b.organization_id == ^organization_id and b.logistic_unit_id == ^unit_id and
            b.site_id == ^site_id and b.remaining_quantity > 0,
        preload: [:product]
    )
    |> Enum.flat_map(fn batch ->
      serials = if batch.serial, do: [batch.serial], else: batch.serials || []

      Enum.map(serials, fn serial ->
        %{
          gtin: batch.gtin,
          batch: batch.batch_no,
          serial: serial,
          production_date: date(batch.manufacture_date),
          expiry_date: date(batch.expiry_date),
          product_name: batch.product && batch.product.generic_name,
          raw_data_matrix: datamatrix(batch, serial)
        }
      end)
    end)
  end

  defp child_shippers_json(organization_id, pallet_id) do
    Repo.all(
      from u in LogisticUnit,
        where:
          u.organization_id == ^organization_id and u.parent_logistic_unit_id == ^pallet_id and
            u.status == :active,
        select: %{id: u.id, sscc: u.sscc, kind: u.kind}
    )
  end

  defp stock_batch(organization_id, site_id, parsed) do
    batch =
      Repo.one(
        from b in Batch,
          where:
            b.organization_id == ^organization_id and b.site_id == ^site_id and
              b.gtin == ^parsed.gtin and
              (b.serial == ^parsed.serial or ^parsed.serial in b.serials) and
              b.remaining_quantity > 0,
          preload: [:product],
          limit: 1
      )

    if batch, do: {:ok, batch}, else: {:error, :unknown_serial}
  end

  defp datamatrix(%Batch{} = batch, serial) do
    batch
    |> Map.put(:serial, serial)
    |> GS1Encoder.human_readable()
  end

  defp iso8601(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp iso8601(_), do: nil

  defp date(%Date{} = value), do: Date.to_iso8601(value)
  defp date(_), do: nil
end
