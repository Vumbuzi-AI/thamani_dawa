defmodule ThamaniDawa.Distributor.MobileApi do
  @moduledoc """
  Distributor warehouse mobile: receiving, outbound shipment packing, and returns.
  """

  import Ecto.Query, warn: false

  require Logger

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.{Batch, LogisticUnit, StockSerial}
  alias ThamaniDawa.CustomerReturns
  alias ThamaniDawa.Distributor

  alias ThamaniDawa.Distributor.{
    Inbound,
    MobileInboundResolve,
    MobileReturns,
    MobileUnits,
    MobileUser,
    Shipment,
    ShipmentJson,
    Shipper
  }

  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GoodsReceipts.SsccContents, as: GoodsReceiptsSsccContents
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawa.GS1Encoder
  alias ThamaniDawa.Gtin
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Shipment, as: ManufacturerShipment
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
         {:ok, shipper} <- inbound_source(sscc, mobile_user.organization_id) do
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

  def receive_sealed_shipper(
        %MobileUser{} = mobile_user,
        sscc,
        posting_key,
        damaged_serials \\ []
      )
      when is_list(damaged_serials) do
    Logger.warning(
      "[receive-line] record.start user=#{mobile_user.id} org=#{mobile_user.organization_id} sscc=#{sscc}"
    )

    damaged = normalize_serials(damaged_serials)

    result =
      case platform_contents(sscc) do
        {:ok, contents} -> receive_platform_unit(mobile_user, sscc, contents, damaged)
        :none -> receive_flat_sscc(mobile_user, sscc, posting_key, damaged)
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

  # Pallets and shippers built in Thamani are received with their full
  # pallet -> shippers -> serials tree, so they can be shipped on whole or
  # split into shippers later.
  defp platform_contents(sscc) do
    case GoodsReceiptsSsccContents.resolve(sscc) do
      {:ok, %{source: :platform} = contents} -> {:ok, contents}
      _ -> :none
    end
  end

  defp receive_platform_unit(mobile_user, sscc, contents, damaged_serials) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_receive),
         %Site{} = site <- site!(mobile_user),
         {:ok, scope} <- receive_scope(mobile_user),
         {:ok, receipt} <-
           GoodsReceipts.receive_sscc(scope, site, contents, contents.origin, damaged_serials) do
      MobileInboundResolve.forget(mobile_user.id, sscc)

      {:ok,
       %{
         receipt_id: receipt.id,
         number: receipt.number,
         sscc: sscc,
         received_at: DateTime.to_iso8601(receipt.received_at)
       }}
    end
  end

  defp receive_flat_sscc(mobile_user, sscc, posting_key, damaged_serials) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_receive),
         %Site{id: site_id} <- site!(mobile_user),
         {:ok, shipper} <- lookup_sscc_for_receipt(mobile_user, sscc),
         :ok <- ensure_addressed_here(shipper, mobile_user),
         {:ok, items} <- sealed_items(shipper, site_id),
         {:ok, items} <- apply_damage(items, damaged_serials),
         {:ok, actor_id} <- receipt_actor_id(mobile_user.organization_id) do
      origin = receipt_origin(shipper, sscc)

      Logger.warning(
        "[receive-line] record.posting user=#{mobile_user.id} sscc=#{sscc} items=#{length(items)} origin_gln=#{origin && origin.gln}"
      )

      damage_opts = if damaged_serials == [], do: %{}, else: %{declare_damage: true}

      case GoodsReceipts.receive_delivery(
             mobile_user.organization_id,
             actor_id,
             items,
             posting_key,
             origin,
             damage_opts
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

  @doc """
  Customer returns and supplier returns for the packer's organization, newest
  first. `params["direction"]` is `"customer"` or `"supplier"`; anything else
  lists both, matching the returns page.
  """
  def list_returns(%MobileUser{} = mobile_user, params) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_returns),
         %Site{} <- site!(mobile_user) do
      organization_id = mobile_user.organization_id

      rows =
        (customer_return_rows(organization_id, mobile_user.site_id) ++
           supplier_return_rows(organization_id, mobile_user.site_id))
        |> Enum.sort_by(& &1.created_at, {:desc, DateTime})
        |> filter_return_direction(params["direction"])
        |> Enum.map(&return_row_json/1)

      {:ok, rows}
    end
  end

  def resolve_loose_unit(user, attrs), do: MobileUnits.resolve(user, attrs)
  def receive_loose_units(user, attrs), do: MobileUnits.post(user, attrs)
  def list_customer_returns(user), do: MobileReturns.list(user)
  def customer_return(user, id), do: MobileReturns.detail(user, id)
  def create_customer_return(user, attrs), do: MobileReturns.create(user, attrs)
  def add_customer_return_item(user, id, attrs), do: MobileReturns.add_item(user, id, attrs)

  def remove_customer_return_item(user, id, item_id),
    do: MobileReturns.remove_item(user, id, item_id)

  def receive_customer_return(user, id), do: MobileReturns.receive(user, id)

  def condition_customer_return_item(user, id, item_id, condition),
    do: MobileReturns.condition(user, id, item_id, condition)

  def inspect_customer_return(user, id), do: MobileReturns.inspect_return(user, id)
  def complete_customer_return(user, id), do: MobileReturns.complete(user, id)

  @doc """
  Creates the draft supplier return the portal form creates. `attrs` are
  `"site_id"`, `"reason"`, `"order_number"`, and either `"goods_receipt_id"`
  or `"destination_gln"`.
  """
  def create_supplier_return(%MobileUser{} = mobile_user, attrs) do
    with {:ok, shipment} <- Distributor.create_supplier_return(mobile_user, attrs) do
      shipment = Repo.preload(shipment, shippers: :items)

      {:ok,
       shipment
       |> ShipmentJson.shipment()
       |> Map.merge(%{
         is_return: shipment.is_return,
         return_reason: shipment.return_reason,
         goods_receipt_id: shipment.goods_receipt_id
       })}
    end
  end

  @doc "The shipment's pick list checked against what is packed so far."
  def shipment_pick_list(%MobileUser{} = mobile_user, id) do
    with {:ok, shipment} <- Distributor.get_shipment_for_mobile_user(mobile_user, id) do
      {:ok, ShipmentJson.pick_list(shipment)}
    end
  end

  @doc """
  Contents slip for one shipper. Refuses while any pick line for that
  shipper's sequence is still short or over. Does not mint an SSCC.
  """
  def packing_slip(%MobileUser{} = mobile_user, shipper_id) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_view),
         %Shipper{} = shipper <- owned_shipper(mobile_user, shipper_id),
         {:ok, shipment} <-
           Distributor.get_shipment_for_mobile_user(mobile_user, shipper.shipment_id) do
      shipper = Enum.find(shipment.shippers, &(&1.id == shipper.id)) || shipper
      lines = lines_for(shipment, shipper.sequence)

      if Enum.any?(lines, &(&1.status != "complete")) do
        {:error, :shipper_incomplete}
      else
        {:ok, ShipmentJson.packing_slip(shipment, shipper, lines)}
      end
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp owned_shipper(%MobileUser{} = mobile_user, shipper_id) do
    Repo.get_by(Shipper, id: shipper_id, organization_id: mobile_user.organization_id)
  end

  defp lines_for(shipment, sequence) do
    shipment
    |> Distributor.pick_list_check()
    |> Map.get(:lines, [])
    |> Enum.filter(&(&1.shipper_number == sequence))
  end

  def shipment_labels(%MobileUser{} = mobile_user, id) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_view),
         {:ok, shipment} <- Distributor.get_selected_shipment_for_mobile_user(mobile_user, id) do
      {:ok, ShipmentJson.labels(shipment)}
    end
  end

  def resolve_outbound_stock(%MobileUser{} = mobile_user, raw) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_pack_shipper),
         %Site{id: site_id} <- site!(mobile_user) do
      resolve_stock_at(mobile_user.organization_id, site_id, raw)
    end
  end

  @doc """
  Resolves a scan (SSCC label or unit DataMatrix) to the stock it represents
  at one site. Channel-neutral: also used by the Partner API.
  """
  def resolve_stock_at(organization_id, site_id, raw) do
    raw = String.trim(raw || "")

    case GS1Decoder.extract_sscc(raw) do
      {:ok, sscc} -> resolve_sscc_stock(organization_id, site_id, sscc)
      :error -> resolve_unit_stock(organization_id, site_id, raw)
    end
  end

  def import_stock_sscc(%MobileUser{} = mobile_user, shipment_id, sscc) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_pack_shipper),
         %Site{id: site_id} <- site!(mobile_user),
         {:ok, stock} <- resolve_sscc_stock(mobile_user.organization_id, site_id, sscc),
         {:ok, shipment} <- ensure_draft_shipment(mobile_user, shipment_id) do
      import_stock_into_shipment(mobile_user, shipment, stock)
    end
  end

  @doc """
  Received pallets and shippers at the packer's site that can go out whole
  in a draft shipment, for the "Ship received SSCC" choice.
  """
  def received_units(%MobileUser{} = mobile_user, shipment_id) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_pack_shipper),
         {:ok, shipment} <- ensure_draft_shipment(mobile_user, shipment_id) do
      units =
        shipment
        |> Distributor.Packing.received_units()
        |> Enum.map(fn unit ->
          unit
          |> Map.take([:id, :sscc, :packs, :shippers, :products, :batches, :expiry_date])
          |> Map.merge(%{
            kind: to_string(unit.kind),
            in_shipment: unit.in_shipment?,
            opened: unit.opened?,
            addable: not unit.in_shipment? and not unit.opened?
          })
        end)

      {:ok, units}
    end
  end

  def import_pallet_sscc(%MobileUser{} = mobile_user, shipment_id, sscc) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_pack_shipper),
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

  defp serial_on_hand?(_, _, _), do: false

  defp gtin_variants(normalized, raw) do
    Enum.uniq([normalized, raw, String.trim_leading(raw, "0"), String.pad_leading(raw, 14, "0")])
  end

  defp resolve_unit_stock(organization_id, site_id, raw) do
    with {:ok, parsed} <- GS1Decoder.parse(raw),
         {:ok, batch} <- stock_batch(organization_id, site_id, parsed) do
      {:ok,
       %{
         kind: "unit",
         gtin: parsed.gtin,
         batch: parsed.batch_no || batch.batch_no,
         batch_id: batch.id,
         expiry_date: batch.expiry_date,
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
        attrs = %{
          "raw_data_matrix" => item[:raw_data_matrix] || item["raw_data_matrix"],
          "line" => %{
            "gtin" => item[:gtin] || item["gtin"],
            "batch" => item[:batch] || item["batch"]
          }
        }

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

  defp import_stock_into_shipment(_mobile_user, _shipment, %{kind: "pallet"}),
    do:
      {:error,
       {:invalid,
        "Use import pallet for whole-pallet dispatch, or scan a case SSCC from the pallet."}}

  defp import_stock_into_shipment(_mobile_user, _shipment, _other),
    do: {:error, :invalid_scan}

  defp import_pallet_children(_mobile_user, _shipment, []),
    do: {:error, :pallet_has_no_shippers}

  # Each import returns the updated shipment as JSON; the last one is the result.
  defp import_pallet_children(mobile_user, %Shipment{} = shipment, children)
       when is_list(children) do
    Enum.reduce_while(children, nil, fn child, _previous ->
      sscc = Map.get(child, :sscc) || Map.get(child, "sscc")

      case import_child_sscc(mobile_user, shipment, sscc) do
        {:ok, _json} = ok -> {:cont, ok}
        {:error, _reason} = error -> {:halt, error}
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

  defp lookup_sscc(sscc, organization_id), do: Inbound.lookup(organization_id, sscc)

  defp lookup_sscc_for_receipt(%MobileUser{} = mobile_user, sscc) do
    case MobileInboundResolve.get(mobile_user.id, sscc) do
      {:ok, shipper} ->
        {:ok, shipper}

      :miss ->
        lookup_sscc(sscc, mobile_user.organization_id)
    end
  end

  defp receive_scope(%MobileUser{} = mobile_user),
    do: Inbound.receive_scope(mobile_user.organization_id, mobile_user.site_id)

  defp receipt_actor_id(organization_id), do: Inbound.receipt_actor_id(organization_id)

  defp site!(%MobileUser{site: %Site{} = site, site_id: id, organization_id: org})
       when not is_nil(id) and site.id == id and site.organization_id == org and site.is_active,
       do: site

  defp site!(%MobileUser{site_id: id, organization_id: org}) when is_integer(id) do
    case Repo.get_by(Site, id: id, organization_id: org, is_active: true) do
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

  defp sealed_items(shipper, site_id), do: Inbound.receipt_items(shipper, site_id)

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
      kind: kind_json(shipper),
      items: Enum.map(shipper.items || [], &inbound_item_json/1),
      contents_unavailable: shipper.items == [] && is_nil(shipper.unit_count)
    }
  end

  defp kind_json(%{kind: kind}) when kind in [:pallet, :case, "pallet", "case"],
    do: to_string(kind)

  defp kind_json(_shipper), do: nil

  # A pallet or shipper packed on Thamani is read from the local tree, so the
  # phone shows the serials that will actually be received. GS1 contents for
  # the same SSCC are often a flat list of zero-padded placeholders. A unit
  # already on a receipt is refused here, or a rescan looks like a new delivery.
  defp inbound_source(sscc, organization_id) do
    case GoodsReceiptsSsccContents.resolve(sscc) do
      {:ok, %{source: :platform} = contents} ->
        platform_inbound(sscc, organization_id, contents)

      {:error, :practice_sscc} ->
        {:error, :practice_sscc}

      _other ->
        open_lookup(sscc, organization_id)
    end
  end

  defp platform_inbound(sscc, organization_id, contents) do
    if GoodsReceipts.already_received?(organization_id, contents) do
      {:error, :already_received}
    else
      if GoodsReceiptsSsccContents.unit_count(contents) > 0 do
        {:ok, preview_shipper(contents)}
      else
        open_lookup(sscc, organization_id)
      end
    end
  end

  defp open_lookup(sscc, organization_id) do
    with {:ok, shipper} <- lookup_sscc(sscc, organization_id),
         :ok <- reject_received_sscc(organization_id, sscc) do
      {:ok, shipper}
    end
  end

  defp reject_received_sscc(organization_id, sscc) do
    if GoodsReceipts.already_received?(organization_id, %{sscc: sscc, cases: [], lines: []}),
      do: {:error, :already_received},
      else: :ok
  end

  defp preview_shipper(contents) do
    items =
      contents
      |> GoodsReceiptsSsccContents.all_lines()
      |> Enum.flat_map(fn line ->
        Enum.map(line.serials, fn serial ->
          %{
            gtin: line.gtin,
            batch: line.batch_no,
            serial: serial,
            production_date: line.production_date,
            expiry_date: line.expiry_date,
            product_name: line.product_name
          }
        end)
      end)

    names = items |> Enum.map(& &1.product_name) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    gtins = items |> Enum.map(& &1.gtin) |> Enum.uniq()
    batches = items |> Enum.map(& &1.batch) |> Enum.uniq()

    %{
      sscc: contents.sscc,
      kind: contents.kind,
      items: items,
      shipment: nil,
      gtin: if(length(gtins) == 1, do: hd(gtins), else: nil),
      batch: if(length(batches) == 1, do: hd(batches), else: nil),
      production_date: shared_value(items, :production_date),
      expiry_date: shared_value(items, :expiry_date),
      product_name: if(length(names) == 1, do: hd(names), else: nil),
      unit_count: length(items)
    }
  end

  defp shared_value(items, key) do
    values = items |> Enum.map(&Map.get(&1, key)) |> Enum.uniq()
    if items != [] and length(values) == 1, do: hd(values), else: nil
  end

  defp normalize_serials(serials) do
    serials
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

  defp apply_damage(items, []), do: {:ok, items}

  defp apply_damage(items, damaged) do
    wanted = MapSet.new(damaged)

    known =
      items
      |> Enum.map(&(&1.attrs["serial"] || &1.attrs[:serial]))
      |> Enum.filter(&(is_binary(&1) and &1 != ""))
      |> MapSet.new()

    cond do
      MapSet.size(known) == 0 ->
        {:error, {:invalid, "This SSCC has no serials to mark damaged."}}

      missing = Enum.find(damaged, &(not MapSet.member?(known, &1))) ->
        {:error, {:invalid, "#{missing} is not in this SSCC."}}

      true ->
        {:ok,
         Enum.map(items, fn item ->
           serial = item.attrs["serial"] || item.attrs[:serial]

           if MapSet.member?(wanted, serial),
             do: %{item | attrs: Map.put(item.attrs, "status", "quarantined")},
             else: item
         end)}
    end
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

  defp platform_party(%{from_gln: _} = shipper, :origin) do
    %{
      gln: shipper.from_gln,
      company: shipper.from_company_name,
      address: shipper.from_address
    }
  end

  defp platform_party(%{to_gln: _} = shipper, :destination) do
    %{
      gln: shipper.to_gln,
      company: shipper.to_company_name,
      address: shipper.to_address
    }
  end

  defp platform_party(_, _), do: nil

  defp ensure_addressed_here(shipper, %MobileUser{site: %Site{gln: site_gln}})
       when is_binary(site_gln) do
    case Inbound.destination_gln(shipper) do
      gln when is_binary(gln) and gln != "" and gln != site_gln ->
        {:error,
         {:invalid,
          "This SSCC was shipped to GLN #{gln}, not to this site. It can only be received there."}}

      _ ->
        :ok
    end
  end

  defp ensure_addressed_here(_shipper, _mobile_user), do: :ok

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

  defp receipt_origin(shipper, sscc), do: Inbound.origin(shipper, sscc)

  defp manufacturer_platform_shipper(sscc), do: Inbound.platform_unit(sscc)

  defp local_sscc_stock(organization_id, site_id, sscc) do
    unit = Repo.get_by(LogisticUnit, organization_id: organization_id, sscc: sscc)

    items =
      if unit && serials_tracked?(unit.id) do
        tracked_unit_items(organization_id, unit.id, site_id)
      else
        organization_id
        |> batches_for_sscc(site_id, sscc)
        |> batch_item_lines()
      end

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
      batch
      |> batch_serials()
      |> Enum.map(&batch_item_line(batch, &1))
    end)
  end

  defp batch_item_line(batch, serial) do
    %{
      gtin: batch.gtin,
      batch: batch.batch_no,
      serial: serial,
      production_date: date(batch.manufacture_date),
      expiry_date: date(batch.expiry_date),
      product_name: batch.product && batch.product.generic_name,
      raw_data_matrix: datamatrix(batch, serial)
    }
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

  # A batch can span several shippers, so the packs in one come from its
  # `StockSerial` rows. Stock received before those existed only has its batch.
  defp unit_items_json(organization_id, unit_id, site_id) do
    if serials_tracked?(unit_id),
      do: tracked_unit_items(organization_id, unit_id, site_id),
      else: batch_unit_items(organization_id, unit_id, site_id)
  end

  defp serials_tracked?(unit_id),
    do: Repo.exists?(from s in StockSerial, where: s.logistic_unit_id == ^unit_id)

  defp tracked_unit_items(organization_id, unit_id, site_id) do
    from(s in StockSerial,
      where: s.organization_id == ^organization_id and s.logistic_unit_id == ^unit_id,
      where: s.site_id == ^site_id and s.status == :in_stock,
      order_by: [asc: s.gtin, asc: s.serial],
      preload: [batch: :product]
    )
    |> Repo.all()
    |> Enum.map(&batch_item_line(&1.batch, &1.serial))
  end

  defp batch_unit_items(organization_id, unit_id, site_id) do
    from(b in Batch,
      where:
        b.organization_id == ^organization_id and b.logistic_unit_id == ^unit_id and
          b.site_id == ^site_id and b.remaining_quantity > 0,
      preload: [:product]
    )
    |> Repo.all()
    |> batch_item_lines()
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
              b.gtin == ^parsed.gtin and b.status == :active and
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

  defp customer_return_rows(organization_id, site_id) do
    Enum.map(
      Enum.filter(CustomerReturns.list_returns(organization_id), &(&1.site_id == site_id)),
      fn customer_return ->
        %{
          id: customer_return.id,
          direction: "customer",
          reference: "CR-#{customer_return.id}",
          party: customer_name(customer_return),
          reason: reason_text(customer_return.reason),
          status: to_string(customer_return.status),
          created_at: customer_return.inserted_at,
          units: customer_units(customer_return),
          shipment_id: customer_return.shipment_id,
          customer_return_id: customer_return.id
        }
      end
    )
  end

  defp supplier_return_rows(organization_id, site_id) do
    Enum.map(
      Enum.filter(
        Distributor.list_supplier_returns(organization_id),
        &(&1.origin_site_id == site_id)
      ),
      fn shipment ->
        %{
          id: shipment.id,
          direction: "supplier",
          reference: shipment.order_number || shipment.reference,
          party: shipment.destination_company || shipment.destination_gln,
          reason: reason_text(shipment.return_reason),
          status: to_string(shipment.status),
          created_at: shipment.inserted_at,
          units: supplier_units(shipment),
          shipment_id: shipment.id,
          customer_return_id: nil
        }
      end
    )
  end

  defp customer_name(%{customer: %{name: name}}), do: name
  defp customer_name(_return), do: nil

  defp reason_text(nil), do: nil
  defp reason_text(reason), do: to_string(reason)

  defp customer_units(%{items: items}) when is_list(items) do
    items |> Enum.map(&(&1.quantity || 0)) |> Enum.sum()
  end

  defp customer_units(_return), do: 0

  defp supplier_units(%{shippers: shippers}) when is_list(shippers) do
    shippers |> Enum.flat_map(&loaded_items/1) |> length()
  end

  defp supplier_units(_shipment), do: 0

  defp loaded_items(%{items: items}) when is_list(items), do: items
  defp loaded_items(_shipper), do: []

  defp filter_return_direction(rows, direction) when direction in ["customer", "supplier"] do
    Enum.filter(rows, &(&1.direction == direction))
  end

  defp filter_return_direction(rows, _direction), do: rows

  defp return_row_json(row), do: Map.put(row, :created_at, iso8601(row.created_at))

  defp iso8601(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp iso8601(_), do: nil

  defp date(%Date{} = value), do: Date.to_iso8601(value)
  defp date(_), do: nil
end
