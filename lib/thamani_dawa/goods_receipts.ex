defmodule ThamaniDawa.GoodsReceipts do
  @moduledoc "Distributor goods receipts and their atomically posted batch lines."

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.BusinessDate
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.GoodsReceipts.Attachment
  alias ThamaniDawa.GoodsReceipts.Consignment
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.GoodsReceipts.ReceivingDiscrepancy
  alias ThamaniDawa.GoodsReceipts.WriteOff
  alias ThamaniDawa.GoodsReceipts.ReceivingDraft
  alias ThamaniDawa.GoodsReceipts.ReceivingDraftAttachment
  alias ThamaniDawa.GoodsReceipts.SsccContents
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawa.Manufacturing.ShipmentItem
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Products
  alias ThamaniDawa.Products.Product
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawa.Uploads

  def get_receiving_draft(organization_id, user_id) do
    Repo.one(
      from draft in ReceivingDraft,
        where: draft.organization_id == ^organization_id and draft.user_id == ^user_id,
        preload: [:attachments]
    )
  end

  def ensure_receiving_draft(organization_id, user_id) do
    case get_receiving_draft(organization_id, user_id) do
      %ReceivingDraft{} = draft ->
        draft

      nil ->
        %ReceivingDraft{}
        |> ReceivingDraft.changeset(%{
          organization_id: organization_id,
          user_id: user_id,
          posting_key: Ecto.UUID.generate()
        })
        |> Repo.audited_insert!()
    end
  end

  def save_draft_origin!(%ReceivingDraft{} = draft, origin) do
    draft
    |> ReceivingDraft.changeset(%{origin: origin})
    |> Repo.audited_update!()
    |> Repo.preload(:attachments)
  end

  def store_draft_attachment!(%ReceivingDraft{} = draft, doc_type, tmp_path, entry)
      when doc_type in [:delivery_note, :invoice, :po, :other] do
    dir = Path.join(Uploads.dir("receiving_drafts"), to_string(draft.id))
    File.mkdir_p!(dir)

    stored_filename = "#{Ecto.UUID.generate()}-#{entry.client_name}"
    dest = Path.join(dir, stored_filename)
    File.cp!(tmp_path, dest)

    attachments_to_replace =
      if doc_type == :other do
        []
      else
        Repo.all(
          from attachment in ReceivingDraftAttachment,
            where: attachment.receiving_draft_id == ^draft.id and attachment.doc_type == ^doc_type
        )
      end

    transaction_result =
      Repo.transaction(fn ->
        if attachments_to_replace != [] do
          attachment_ids = Enum.map(attachments_to_replace, & &1.id)

          from(attachment in ReceivingDraftAttachment, where: attachment.id in ^attachment_ids)
          |> Repo.delete_all()
        end

        %ReceivingDraftAttachment{}
        |> ReceivingDraftAttachment.changeset(%{
          doc_type: doc_type,
          filename: entry.client_name,
          path: dest,
          content_type: entry.client_type,
          byte_size: entry.client_size,
          receiving_draft_id: draft.id
        })
        |> Repo.audited_insert!()
      end)

    attachment =
      case transaction_result do
        {:ok, attachment} ->
          attachment

        {:error, reason} ->
          File.rm(dest)
          raise reason
      end

    Enum.each(attachments_to_replace, &File.rm(&1.path))
    attachment
  end

  def delete_draft_attachment!(%ReceivingDraft{} = draft, attachment_id) do
    case Repo.get_by(ReceivingDraftAttachment,
           id: attachment_id,
           receiving_draft_id: draft.id
         ) do
      nil ->
        :not_found

      attachment ->
        File.rm(attachment.path)
        Repo.delete!(attachment)
        :ok
    end
  end

  def attach_draft_attachments!(
        %ReceivingDraft{} = draft,
        %GoodsReceipt{} = receipt,
        uploaded_by_id
      ) do
    draft = Repo.preload(draft, :attachments)

    Enum.each(draft.attachments, fn attachment ->
      dir = Path.join(Uploads.dir("goods_receipts"), to_string(receipt.id))
      File.mkdir_p!(dir)
      stored_filename = "#{Ecto.UUID.generate()}-#{attachment.filename}"
      dest = Path.join(dir, stored_filename)
      File.cp!(attachment.path, dest)

      %Attachment{}
      |> Attachment.changeset(%{
        doc_type: attachment.doc_type,
        filename: attachment.filename,
        path: "/uploads/goods_receipts/#{receipt.id}/#{stored_filename}",
        content_type: attachment.content_type,
        byte_size: attachment.byte_size,
        goods_receipt_id: receipt.id,
        uploaded_by_id: uploaded_by_id
      })
      |> Repo.audited_insert!()
    end)
  end

  def delete_receiving_draft!(%ReceivingDraft{} = draft) do
    File.rm_rf(Path.join(Uploads.dir("receiving_drafts"), to_string(draft.id)))
    Repo.delete!(draft)
  end

  def list_receipts(organization_id) do
    receipts =
      Repo.all(
        from receipt in GoodsReceipt,
          where: receipt.organization_id == ^organization_id,
          order_by: [desc: receipt.received_at, desc: receipt.id],
          preload: [items: [:site, :supplier, :product], discrepancies: [], received_by: []]
      )

    Enum.map(receipts, &with_consignment_lines/1)
  end

  @doc """
  The source shipment and latest EPCIS receiving event of a receipt that came
  from an own-site shipment, or `nil` for any other receipt.
  """
  def consignment_context(%GoodsReceipt{manufacturer_shipment_id: nil}), do: nil

  def consignment_context(%GoodsReceipt{} = receipt) do
    %{
      shipment: Repo.get(Shipment, receipt.manufacturer_shipment_id),
      reporting_event:
        Repo.one(
          from e in ThamaniDawa.Epcis.OutboxEvent,
            where:
              e.organization_id == ^receipt.organization_id and
                e.source_type == "goods_receipt" and e.source_id == ^receipt.id,
            order_by: [desc: e.id],
            limit: 1
        )
    }
  end

  def get_receipt!(organization_id, id) do
    receipt =
      Repo.one!(
        from receipt in GoodsReceipt,
          where: receipt.organization_id == ^organization_id and receipt.id == ^id,
          preload: [
            items: [:product, :site, :supplier],
            discrepancies: [:product],
            write_offs: [:product, :site],
            received_by: [],
            attachments: []
          ]
      )

    receipt
    |> with_consignment_lines()
    |> with_unit_lines()
    |> with_write_offs()
  end

  defp with_write_offs(%GoodsReceipt{write_offs: [_ | _] = write_offs} = receipt) do
    kept = Enum.reject(receipt.items, &(&1.status in [:damaged, :expired, :quarantined]))

    written_off =
      Enum.map(write_offs, fn w ->
        %Batch{
          id: -w.id,
          organization_id: w.organization_id,
          goods_receipt_id: receipt.id,
          product_id: w.product_id,
          product: w.product,
          site_id: w.site_id,
          site: w.site,
          supplier_id: nil,
          supplier: nil,
          gtin: w.gtin,
          batch_no: w.batch_no,
          sscc: w.sscc,
          expiry_date: w.expiry_date,
          quantity: w.quantity,
          remaining_quantity: w.quantity,
          serials: [],
          status: w.kind
        }
      end)

    %{receipt | items: kept ++ written_off}
  end

  defp with_write_offs(receipt), do: receipt

  defp with_unit_lines(%GoodsReceipt{} = receipt) do
    units =
      Repo.all(
        from u in LogisticUnit,
          where:
            u.organization_id == ^receipt.organization_id and u.goods_receipt_id == ^receipt.id,
          order_by: [asc: u.id]
      )

    serials =
      Repo.all(
        from s in StockSerial,
          where: s.logistic_unit_id in ^Enum.map(units, & &1.id),
          order_by: [asc: s.id],
          where: s.status != :not_found,
          select: {s.logistic_unit_id, s.batch_id, s.serial, s.status}
      )

    batches =
      Repo.all(
        from b in Batch,
          where: b.id in ^(serials |> Enum.map(&elem(&1, 1)) |> Enum.uniq()),
          preload: [:site, :supplier, :product]
      )
      |> Map.new(&{&1.id, &1})

    items =
      for unit <- units,
          {batch_id, rows} <-
            serials
            |> Enum.filter(&(elem(&1, 0) == unit.id))
            |> Enum.group_by(&elem(&1, 1)),
          batch = Map.get(batches, batch_id),
          batch != nil do
        unseen? = Enum.any?(rows, &(elem(&1, 3) == :unseen))
        quantity = length(rows) - if(unseen?, do: unit.short_count, else: 0)

        %{
          batch
          | quantity: max(quantity, 0),
            serials: for({_, _, serial, status} <- rows, status != :unseen, do: serial),
            sscc: unit.sscc,
            goods_receipt_id: receipt.id
        }
      end

    shown = MapSet.new(items, & &1.id)
    unserialised = Enum.reject(receipt.items, &MapSet.member?(shown, &1.id))

    if items == [], do: receipt, else: %{receipt | items: items ++ unserialised}
  end

  @doc """
  Receives a dispatched manufacturer shipment into the organization's own
  distribution `site` without scanning. Posts every line recorded on its
  shipper SSCCs, adding to a lot already active at the site, and queues the
  distributor receiving event for the SSCCs as shipped. All or nothing.
  """
  def receive_consignment(%Scope{} = scope, %Site{} = site, shipment_id) do
    with :ok <- Authorization.authorize(scope, :dist_receive) do
      Repo.transaction(fn -> post_consignment!(scope, site, shipment_id) end)
    end
  end

  defp post_consignment!(%Scope{organization_id: organization_id} = scope, site, shipment_id) do
    shipment = locked_consignment_shipment(organization_id, site, shipment_id)
    ensure_consignment_receivable(organization_id, site, shipment)

    shipment = Consignment.preload(shipment)
    lines = consignment_lines!(shipment)
    ensure_consignment_lines_valid(organization_id, shipment, lines)

    receipt = insert_consignment_receipt!(scope, shipment)

    Enum.each(lines, fn line ->
      batch = post_consignment_line!(scope, site, receipt, line)
      unit_id = line.sscc && ensure_unit!(organization_id, site, receipt, line.sscc, :case, nil)
      put_stock_serials!(organization_id, site, receipt, batch, unit_id, line)
    end)

    record_consignment_receipt(receipt, site, shipment)
  end

  defp locked_consignment_shipment(organization_id, site, shipment_id) do
    Repo.one(
      from s in Shipment,
        where:
          s.id == ^shipment_id and s.organization_id == ^organization_id and
            s.status == "approved" and s.transfer_kind == "own_site" and
            s.destination_site_id == ^site.id,
        lock: "FOR UPDATE"
    ) || Repo.rollback(:not_found)
  end

  defp ensure_consignment_receivable(organization_id, site, shipment) do
    if site.organization_id != organization_id, do: Repo.rollback(:not_found)

    if Repo.exists?(from r in GoodsReceipt, where: r.manufacturer_shipment_id == ^shipment.id),
      do: Repo.rollback(:already_received)

    :ok
  end

  defp consignment_lines!(shipment) do
    case Consignment.lines(shipment) do
      {:ok, lines} -> lines
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp ensure_consignment_lines_valid(organization_id, shipment, lines) do
    today = BusinessDate.today()

    if Enum.any?(lines, &(Date.compare(&1.expiry_date, today) != :gt)),
      do: Repo.rollback(:expired_stock)

    if received_by_scan?(organization_id, shipment), do: Repo.rollback(:already_received)

    :ok
  end

  defp record_consignment_receipt(receipt, site, shipment) do
    case ThamaniDawa.Epcis.record_consignment_receipt(
           receipt,
           site,
           Consignment.shipped_ssccs(shipment)
         ) do
      {:ok, _event} ->
        ThamaniDawa.Partners.Webhooks.Publisher.receipt(receipt, "receipt.created")
        receipt

      {:error, reason} ->
        Repo.rollback({:epcis, reason})
    end
  end

  @doc """
  Shipment ids whose pallet or shipper SSCC is already in stock for this
  organization, because it was received by scanning the label. The incoming
  list uses this so those shipments are not offered again.
  """
  def scanned_shipment_ids(organization_id) do
    from item in ShipmentItem,
      join: shipper in ShipperSscc,
      as: :received_shipper,
      on: shipper.id == item.manufacturer_shipper_sscc_id,
      left_join: pallet in Pallet,
      as: :received_pallet,
      on: pallet.id == shipper.manufacturer_pallet_id,
      where:
        exists(
          from u in LogisticUnit,
            where:
              u.organization_id == ^organization_id and
                (u.sscc == parent_as(:received_shipper).code or
                   u.sscc == parent_as(:received_pallet).code)
        ) or
          exists(
            from b in Batch,
              where:
                b.organization_id == ^organization_id and
                  (b.sscc == parent_as(:received_shipper).code or
                     b.sscc == parent_as(:received_pallet).code)
          ),
      select: item.manufacturer_shipment_id
  end

  def shipment_received_by_scan?(organization_id, shipment_id) when is_integer(shipment_id) do
    Repo.exists?(
      where(
        scanned_shipment_ids(organization_id),
        [item],
        item.manufacturer_shipment_id == ^shipment_id
      )
    )
  end

  defp received_by_scan?(organization_id, shipment) do
    shipment_received_by_scan?(organization_id, shipment.id)
  end

  defp insert_consignment_receipt!(%Scope{organization_id: organization_id} = scope, shipment) do
    origin_site = Repo.get_by(Site, organization_id: organization_id, gln: shipment.origin_gln)

    %GoodsReceipt{}
    |> GoodsReceipt.changeset(%{
      number: next_number!(organization_id),
      posting_key: Ecto.UUID.generate(),
      received_at: DateTime.utc_now(:second),
      received_by_id: scope.user.id
    })
    |> Ecto.Changeset.change(%{
      organization_id: organization_id,
      manufacturer_shipment_id: shipment.id,
      origin_gln: shipment.origin_gln,
      origin_company: shipment.origin_company,
      origin_address: shipment.origin_address,
      origin_site_id: origin_site && origin_site.id
    })
    |> Repo.audited_insert!()
  end

  defp post_consignment_line!(
         %Scope{organization_id: organization_id} = scope,
         site,
         receipt,
         line,
         status \\ :active
       ) do
    product = consignment_product!(organization_id, line.gtin)

    existing =
      Repo.one(
        from b in Batch,
          where:
            b.organization_id == ^organization_id and b.product_id == ^product.id and
              b.site_id == ^site.id and b.batch_no == ^line.batch_no and b.status == ^status,
          lock: "FOR UPDATE"
      )

    case existing do
      nil -> create_consignment_batch!(scope, site, receipt, product, line, status)
      batch -> add_to_batch!(scope, batch, line)
    end
  end

  defp create_consignment_batch!(scope, site, receipt, product, line, status \\ :active) do
    attrs = %{
      "product_id" => product.id,
      "site_id" => site.id,
      "gtin" => line.gtin,
      "batch_no" => line.batch_no,
      "manufacture_date" => line.production_date,
      "expiry_date" => line.expiry_date,
      "quantity" => line.quantity,
      "serials" => line.serials,
      "sscc" => line.sscc,
      "goods_receipt_id" => receipt.id,
      "status" => Atom.to_string(status)
    }

    with {:ok, batch} <- Batches.create_batch(scope.organization_id, attrs),
         {:ok, received} <-
           Batches.receive_batch(
             batch,
             portal_receiver_id(scope.user),
             mobile_receiver_attrs(scope.user)
           ) do
      received
    else
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp add_to_batch!(scope, %Batch{} = batch, line) do
    if batch.expiry_date != line.expiry_date or is_nil(batch.received_at),
      do: Repo.rollback(:lot_conflict)

    batch
    |> Ecto.Changeset.change(
      quantity: batch.quantity + line.quantity,
      remaining_quantity: batch.remaining_quantity + line.quantity,
      serials: Enum.uniq(batch.serials ++ line.serials),
      approver_id: batch.approver_id || portal_receiver_id(scope.user)
    )
    |> Repo.audited_update!()
  end

  defp portal_receiver_id(%MobileUser{}), do: nil
  defp portal_receiver_id(%User{id: id}), do: id
  defp mobile_receiver_attrs(%MobileUser{id: id}), do: %{"received_by_mobile_user_id" => id}
  defp mobile_receiver_attrs(_), do: %{}

  defp consignment_product!(organization_id, gtin) do
    forms = gtin_forms(gtin)

    product_for_gtin(organization_id, forms) ||
      create_consignment_product!(organization_id, storage_gtin(forms, gtin))
  end

  # Canonical GTIN-14, the same code with leading zeros removed (13-digit
  # GTIN-13, and shorter GTIN-12/8 forms), and the raw scan. Lookup and insert
  # must agree: a 13-digit scan missed the stored GTIN-14 row, then
  # `Product.changeset` padded the insert and collided on
  # `products_organization_id_gtin_index`.
  defp gtin_forms(gtin) when is_binary(gtin) do
    canonical =
      case ThamaniDawa.Gtin.normalize(gtin) do
        {:ok, normalized} -> normalized
        {:error, _} -> nil
      end

    short =
      case canonical do
        value when is_binary(value) ->
          case String.trim_leading(value, "0") do
            "" -> nil
            trimmed -> trimmed
          end

        _ ->
          nil
      end

    [canonical, gtin, short]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
  end

  defp gtin_forms(_gtin), do: []

  defp storage_gtin(forms, raw) do
    Enum.find(forms, &(is_binary(&1) and String.length(&1) == 14)) || raw
  end

  defp product_for_gtin(_organization_id, []), do: nil

  defp product_for_gtin(organization_id, forms) do
    products =
      Repo.all(
        from p in Product,
          where: p.organization_id == ^organization_id and p.gtin in ^forms,
          order_by: [asc: p.id]
      )

    Enum.find(products, &(String.length(&1.gtin) == 14)) || List.first(products)
  end

  defp create_consignment_product!(organization_id, gtin) do
    manufactured =
      organization_id
      |> Manufacturing.list_products()
      |> Enum.find(&(ThamaniDawa.Gtin.normalize(&1.gtin) == {:ok, gtin}))

    attrs = %{
      generic_name: (manufactured && manufactured.name) || "GTIN #{gtin}",
      gtin: gtin,
      uom: "EA",
      price: 0
    }

    case Products.create_product(organization_id, attrs) do
      {:ok, product} ->
        product

      {:error, changeset} ->
        if gtin_taken?(changeset) do
          product_for_gtin(organization_id, gtin_forms(gtin)) || Repo.rollback(changeset)
        else
          Repo.rollback(changeset)
        end
    end
  end

  defp gtin_taken?(%Ecto.Changeset{} = changeset) do
    Enum.any?(changeset.errors, fn
      {:gtin, {_message, opts}} -> Keyword.get(opts, :constraint) == :unique
      _ -> false
    end)
  end

  defp with_consignment_lines(%GoodsReceipt{manufacturer_shipment_id: nil} = receipt), do: receipt

  defp with_consignment_lines(%GoodsReceipt{} = receipt) do
    shipment = Shipment |> Repo.get!(receipt.manufacturer_shipment_id) |> Consignment.preload()

    case Consignment.lines(shipment) do
      {:ok, lines} ->
        items = Enum.flat_map(lines, &received_line(receipt, shipment.destination_site_id, &1))
        %{receipt | items: items}

      {:error, _reason} ->
        receipt
    end
  end

  defp received_line(receipt, site_id, line) do
    query =
      from b in Batch,
        join: p in assoc(b, :product),
        where:
          b.organization_id == ^receipt.organization_id and b.site_id == ^site_id and
            b.batch_no == ^line.batch_no and p.gtin == ^line.gtin,
        order_by: [asc: b.id],
        limit: 1

    case Repo.one(query) do
      nil ->
        []

      batch ->
        batch = Repo.preload(batch, [:site, :supplier, :product])

        [
          %{
            batch
            | quantity: line.quantity,
              serials: line.serials,
              sscc: line.sscc,
              goods_receipt_id: receipt.id
          }
        ]
    end
  end

  @doc """
  Receives a scanned pallet or shipper into `site`. `contents` comes from
  `ThamaniDawa.GoodsReceipts.SsccContents.resolve/2` (resolved before the
  transaction, so no GS1 call holds a lock) and `origin` from
  `ThamaniDawa.Distributor.GlnLookup.resolve_party/1`. The scanned unit and
  its shippers are kept as logistic units under their original SSCCs, every
  serial gets a `StockSerial` row, and the receiving event is queued. All or
  nothing.

  `damaged_serials` are serials inside this delivery. They are posted on
  their own quarantined batch and then marked damaged, which queues the TNT
  decommissioning event. The rest stay sellable. An unknown serial is refused
  before anything is posted.
  """
  def receive_sscc(scope, site, contents, origin, damaged_serials \\ [])

  def receive_sscc(%Scope{} = scope, %Site{} = site, contents, origin, damaged_serials)
      when is_map(contents) and is_list(damaged_serials),
      do: receive_ssccs(scope, site, [contents], origin, damaged_serials)

  @doc """
  Receives several scanned pallets or shippers from one sender as a single
  goods receipt, like `receive_sscc/4`. One receiving event lists every
  scanned SSCC. All or nothing.
  """
  def receive_ssccs(scope, site, deliveries, origin, damaged_serials \\ [])

  def receive_ssccs(scope, site, deliveries, origin, damaged_serials)
      when is_list(damaged_serials),
      do: receive_counted(scope, site, deliveries, origin, %{}, damaged_serials)

  @doc """
  Receives scanned SSCCs like `receive_ssccs/5`, with what was counted at
  the door. `counts` maps `line_key/2` to `%{received: n, damaged: n}`. A
  line without an entry is taken as all received. Serials past the
  received count are recorded as one open missing discrepancy for the
  line. Damaged serials are posted quarantined and marked damaged. A line
  whose batch has expired is posted quarantined and marked expired, so it
  never enters sellable stock.
  """
  def receive_counted(scope, site, deliveries, origin, counts, damaged_serials \\ [])

  def receive_counted(
        %Scope{} = scope,
        %Site{} = site,
        [_ | _] = deliveries,
        origin,
        counts,
        damaged_serials
      )
      when is_map(counts) and is_list(damaged_serials) do
    damaged = damaged_serials |> Enum.map(&to_string/1) |> MapSet.new()

    with :ok <- Authorization.authorize(scope, :dist_receive),
         :ok <- ensure_site(scope, site),
         :ok <- ensure_origin(origin),
         :ok <- ensure_addressed_here(deliveries, site),
         :ok <- ensure_known_damage(deliveries, damaged),
         :ok <- ensure_valid_counts(deliveries, counts) do
      fn -> post_ssccs!(scope, site, deliveries, origin, {damaged, counts}) end
      |> Repo.transaction()
      |> notify(scope.organization_id)
    end
  end

  def receive_counted(_scope, _site, [], _origin, _counts, _damaged_serials),
    do: {:error, :empty_delivery}

  @doc "The key of the `index`th line held directly by the unit `sscc`."
  def line_key(sscc, index), do: "#{sscc}:#{index}"

  @doc "Every line in `deliveries` with its shipper SSCC and `line_key/2`."
  def counted_lines(deliveries) do
    Enum.flat_map(deliveries, fn contents ->
      units = [{contents.sscc, contents.lines} | Enum.map(contents.cases, &{&1.sscc, &1.lines})]

      for {sscc, lines} <- units, {line, i} <- Enum.with_index(lines) do
        %{key: line_key(sscc, i), sscc: sscc, line: line}
      end
    end)
  end

  @doc "True when the batch on `line` has expired by today."
  def expired_line?(%{expiry_date: %Date{} = date}),
    do: Date.compare(date, BusinessDate.today()) != :gt

  def expired_line?(_line), do: false

  defp ensure_valid_counts(deliveries, counts) do
    bad =
      deliveries
      |> counted_lines()
      |> Enum.find(fn %{key: key, line: line} ->
        case Map.get(counts, key) do
          nil ->
            false

          %{received: received, damaged: damaged} ->
            expected = length(line.serials)

            not (is_integer(received) and is_integer(damaged) and received in 0..expected//1 and
                   damaged in 0..received//1)
        end
      end)

    if bad, do: {:error, :invalid_count}, else: :ok
  end

  @doc """
  True unless the sender addressed this scanned unit to a GLN other than the
  receiving site's. Units with no known destination pass.
  """
  def addressed_to_site?(contents, %Site{gln: site_gln}) do
    case Map.get(contents, :destination_gln) do
      gln when is_binary(gln) and gln != "" -> gln == site_gln
      _ -> true
    end
  end

  defp ensure_addressed_here(deliveries, site) do
    case Enum.find(deliveries, &(not addressed_to_site?(&1, site))) do
      nil -> :ok
      contents -> {:error, {:wrong_destination, contents.destination_gln}}
    end
  end

  @doc """
  Receives stock entered by hand because GS1 Kenya did not know its SSCC.
  The receipt is flagged `needs_review`. `entry` holds `product_id`,
  `batch_no`, `expiry_date`, optional `production_date`, `sscc` and
  `serials`, and `quantity` (taken from the serials when they are given).
  """
  def receive_manual(%Scope{} = scope, %Site{} = site, entry, origin) when is_map(entry) do
    with :ok <- Authorization.authorize(scope, :dist_receive),
         :ok <- ensure_site(scope, site),
         :ok <- ensure_origin(origin),
         {:ok, line} <- manual_line(scope.organization_id, entry) do
      fn -> post_manual!(scope, site, line, origin) end
      |> Repo.transaction()
      |> notify(scope.organization_id)
    end
  end

  @doc """
  Posts already verified, loose, serialised units as one site receipt. No
  synthetic SSCC or EPCIS SSCC receiving event is generated. The receipt is
  flagged for review until class-level reporting has an approved contract.
  """
  def receive_mobile_units(%MobileUser{} = operator, %Site{} = site, lines, origin, posting_key)
      when is_list(lines) and is_binary(posting_key) do
    with :ok <- Authorization.authorize_packer(operator, :dist_receive),
         true <- operator.organization_id == site.organization_id and operator.site_id == site.id,
         true <- lines != [] do
      identity =
        lines
        |> Enum.map(&{&1.gtin, &1.serial})
        |> Enum.sort()

      if Enum.uniq(identity) != identity do
        {:error, :duplicate_scan}
      else
        fingerprint =
          :crypto.hash(
            :sha256,
            :erlang.term_to_binary(
              {site.id, origin.gln,
               lines
               |> Enum.map(
                 &Map.take(&1, [:gtin, :serial, :batch_no, :expiry_date, :production_date])
               )
               |> Enum.sort_by(&{&1.gtin, &1.serial})}
            )
          )
          |> Base.encode16(case: :lower)

        Repo.with_audit_actor(operator, fn ->
          Repo.transaction(fn ->
            keys =
              [
                "mobile-receipt:#{operator.organization_id}:#{posting_key}"
                | Enum.map(identity, fn {gtin, serial} ->
                    "mobile-serial:#{operator.organization_id}:#{gtin}:#{serial}"
                  end)
              ]

            keys
            |> Enum.uniq()
            |> Enum.sort()
            |> Enum.each(fn key ->
              Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [key])
            end)

            case Repo.get_by(GoodsReceipt,
                   organization_id: operator.organization_id,
                   posting_key: posting_key
                 ) do
              %GoodsReceipt{} = prior ->
                if prior.posting_fingerprint == fingerprint and
                     prior.received_by_mobile_user_id == operator.id,
                   do: preload_receipt(prior),
                   else: Repo.rollback(:idempotency_conflict)

              nil ->
                post_mobile_units!(operator, site, lines, origin, posting_key, fingerprint)
            end
          end)
        end)
        |> notify(operator.organization_id)
      end
    else
      false -> {:error, :not_assigned}
      error -> error
    end
  end

  defp post_mobile_units!(operator, site, lines, origin, posting_key, fingerprint) do
    if Enum.any?(lines, fn line ->
         Repo.exists?(
           from s in StockSerial,
             where:
               s.organization_id == ^operator.organization_id and
                 s.gtin == ^line.gtin and s.serial == ^line.serial
         )
       end),
       do: Repo.rollback(:already_received)

    ensure_not_expired!(lines)

    receipt =
      %GoodsReceipt{}
      |> GoodsReceipt.changeset(%{
        number: next_number!(operator.organization_id),
        posting_key: posting_key,
        posting_fingerprint: fingerprint,
        received_at: DateTime.utc_now(:second),
        received_by_mobile_user_id: operator.id
      })
      |> Ecto.Changeset.change(%{
        organization_id: operator.organization_id,
        needs_review: true,
        origin_gln: origin.gln,
        origin_company: Map.get(origin, :company),
        origin_address: Map.get(origin, :address)
      })
      |> Repo.audited_insert!()

    scope = %Scope{
      user: operator,
      organization_id: operator.organization_id,
      current_site_id: site.id
    }

    Enum.each(lines, fn line ->
      batch =
        post_consignment_line!(scope, site, receipt, %{
          gtin: line.gtin,
          batch_no: line.batch_no,
          production_date: line.production_date,
          expiry_date: line.expiry_date,
          quantity: 1,
          serials: [line.serial],
          sscc: nil
        })

      now = DateTime.utc_now(:second)

      {inserted, _} =
        Repo.insert_all(
          StockSerial,
          [
            %{
              organization_id: operator.organization_id,
              site_id: site.id,
              batch_id: batch.id,
              goods_receipt_id: receipt.id,
              gtin: line.gtin,
              serial: line.serial,
              status: :in_stock,
              inserted_at: now,
              updated_at: now
            }
          ],
          on_conflict: :nothing,
          conflict_target: [:organization_id, :gtin, :serial]
        )

      if inserted != 1, do: Repo.rollback(:already_received)
    end)

    notify_received(receipt)
    preload_receipt(receipt)
  end

  @doc "Marks a receipt flagged for review as reviewed."
  def mark_reviewed(%Scope{} = scope, %GoodsReceipt{} = receipt) do
    with :ok <- Authorization.authorize(scope, :dist_receive),
         :ok <- same_org(scope, receipt),
         :ok <- flagged(receipt) do
      receipt
      |> Ecto.Changeset.change(
        needs_review: false,
        reviewed_at: DateTime.utc_now(:second),
        reviewed_by_id: scope.user.id
      )
      |> Repo.audited_update()
      |> ThamaniDawa.Partners.Webhooks.Publisher.receipt_result("receipt.reviewed")
      |> notify(scope.organization_id)
    end
  end

  @doc "Subscribes to receipts posted or reviewed in an organization."
  def subscribe(organization_id),
    do: Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, "goods_receipts:#{organization_id}")

  defp notify({:ok, _value} = result, organization_id) do
    Phoenix.PubSub.broadcast(
      ThamaniDawa.PubSub,
      "goods_receipts:#{organization_id}",
      {:goods_receipt, :changed}
    )

    result
  end

  defp notify(result, _organization_id), do: result

  defp same_org(%Scope{organization_id: id}, %GoodsReceipt{organization_id: id}), do: :ok
  defp same_org(_scope, _receipt), do: {:error, :not_found}

  defp flagged(%GoodsReceipt{needs_review: true}), do: :ok
  defp flagged(_receipt), do: {:error, :not_flagged}

  @doc "Receipts for the distributor list, newest first. `tab` is :all or :review."
  def list_distributor_receipts(organization_id, tab \\ :all) do
    organization_id |> distributor_receipts_query(tab) |> Repo.all()
  end

  @doc "One page of `list_distributor_receipts/2`."
  def paginate_distributor_receipts(organization_id, tab, page) do
    result =
      organization_id
      |> distributor_receipts_query(tab)
      |> Repo.paginate(page: page, page_size: 10)

    %{result | entries: Enum.map(result.entries, &(&1 |> with_unit_lines() |> with_write_offs()))}
  end

  defp distributor_receipts_query(organization_id, tab) do
    query =
      from receipt in GoodsReceipt,
        where: receipt.organization_id == ^organization_id,
        order_by: [desc: receipt.received_at, desc: receipt.id],
        preload: [
          :received_by,
          :discrepancies,
          write_offs: [:product, :site],
          items: [:product, :site]
        ]

    if tab == :review, do: where(query, [r], r.needs_review), else: query
  end

  def count_distributor_receipts(organization_id) do
    Repo.aggregate(from(r in GoodsReceipt, where: r.organization_id == ^organization_id), :count)
  end

  def count_receipts_to_review(organization_id) do
    Repo.aggregate(
      from(r in GoodsReceipt, where: r.organization_id == ^organization_id and r.needs_review),
      :count
    )
  end

  defp ensure_site(%Scope{organization_id: id}, %Site{organization_id: id}), do: :ok
  defp ensure_site(_scope, _site), do: {:error, :not_found}

  defp ensure_origin(%{gln: gln}) when is_binary(gln) and gln != "", do: :ok
  defp ensure_origin(_origin), do: {:error, :origin_required}

  defp post_ssccs!(
         %Scope{organization_id: organization_id} = scope,
         site,
         deliveries,
         origin,
         {damaged, counts}
       ) do
    ssccs = Enum.flat_map(deliveries, &[&1.sscc | Enum.map(&1.cases, fn c -> c.sscc end)])
    lines = Enum.flat_map(deliveries, &SsccContents.all_lines/1)

    if lines == [], do: Repo.rollback(:empty_delivery)
    if Enum.uniq(ssccs) != ssccs, do: Repo.rollback(:duplicate_sscc)
    ensure_not_received!(organization_id, ssccs, lines)
    if Enum.any?(lines, &is_nil(&1.expiry_date)), do: Repo.rollback(:expired_stock)

    [first | _] = deliveries

    receipt =
      insert_receipt!(scope, origin, false, %{sscc: first.sscc, sscc_kind: top_kind(first)})

    Enum.each(deliveries, &post_unit!(scope, site, receipt, &1, {damaged, counts}))
    declare_receiving_problems!(receipt)

    record_receipt_event!(receipt, site, Enum.map(deliveries, & &1.sscc))
  end

  defp top_kind(%{kind: :pallet}), do: :pallet
  defp top_kind(_contents), do: :case

  defp post_unit!(
         %Scope{organization_id: organization_id} = scope,
         site,
         receipt,
         contents,
         checks
       ) do
    top_id = ensure_unit!(organization_id, site, receipt, contents.sscc, top_kind(contents), nil)
    post_unit_lines!(scope, site, receipt, top_id, contents.sscc, contents.lines, checks)

    Enum.each(contents.cases, fn %{sscc: sscc, lines: case_lines} ->
      case_id = ensure_unit!(organization_id, site, receipt, sscc, :case, top_id)
      post_unit_lines!(scope, site, receipt, case_id, sscc, case_lines, checks)
    end)
  end

  defp post_unit_lines!(scope, site, receipt, unit_id, sscc, lines, {damaged, counts}) do
    lines
    |> Enum.with_index()
    |> Enum.each(fn {line, i} ->
      count = Map.get(counts, line_key(sscc, i))
      post_lines!(scope, site, receipt, unit_id, line, sscc, damaged, count)
    end)
  end

  defp post_lines!(scope, site, receipt, unit_id, %{serials: []} = line, sscc, _damaged, _count) do
    status = if expired_line?(line), do: :quarantined, else: :active
    post_line!(scope, site, receipt, unit_id, line, sscc, status)
  end

  defp post_lines!(scope, site, receipt, unit_id, line, sscc, damaged, count) do
    cond do
      expired_line?(line) ->
        {received, missing} = Enum.split(line.serials, received_count(count, line.serials))

        if received != [],
          do:
            post_line!(
              scope,
              site,
              receipt,
              unit_id,
              %{line | serials: received},
              sscc,
              :quarantined
            )

        if missing != [], do: record_missing!(scope, site, receipt, line, sscc, length(missing))

      count && (count.received < length(line.serials) or count.damaged > 0) ->
        post_short_line!(scope, site, receipt, unit_id, line, sscc, count)

      true ->
        {bad, good} = Enum.split_with(line.serials, &MapSet.member?(damaged, &1))

        if good != [],
          do: post_line!(scope, site, receipt, unit_id, %{line | serials: good}, sscc)

        if bad != [],
          do:
            post_line!(scope, site, receipt, unit_id, %{line | serials: bad}, sscc, :quarantined)
    end
  end

  defp post_short_line!(scope, site, receipt, unit_id, line, sscc, count) do
    good = count.received - count.damaged
    missing = length(line.serials) - count.received
    counted = line |> Map.put(:serials, []) |> Map.delete(:product_id)

    batch =
      if good > 0,
        do: post_line!(scope, site, receipt, unit_id, Map.put(counted, :quantity, good), sscc)

    if count.damaged > 0,
      do:
        post_line!(
          scope,
          site,
          receipt,
          unit_id,
          Map.put(counted, :quantity, count.damaged),
          sscc,
          :quarantined
        )

    if missing > 0, do: record_missing!(scope, site, receipt, line, sscc, missing)

    if batch,
      do: put_stock_serials!(scope.organization_id, site, receipt, batch, unit_id, line, :unseen)

    short = missing + count.damaged

    if unit_id && short > 0 do
      Repo.update_all(from(u in LogisticUnit, where: u.id == ^unit_id),
        inc: [short_count: short]
      )
    end
  end

  defp received_count(nil, serials), do: length(serials)
  defp received_count(%{received: received}, _serials), do: received

  defp record_missing!(scope, site, receipt, line, sscc, quantity) do
    product = consignment_product!(scope.organization_id, line.gtin)

    create_discrepancy!(scope.organization_id, receipt.id, %{
      "sscc" => sscc,
      "gtin" => line.gtin,
      "batch_no" => line.batch_no,
      "expiry_date" => line.expiry_date,
      "quantity" => quantity,
      "product_id" => product.id,
      "site_id" => site.id
    })
  end

  defp ensure_known_damage(deliveries, %MapSet{} = damaged) do
    if MapSet.size(damaged) == 0 do
      :ok
    else
      known =
        deliveries
        |> Enum.flat_map(&SsccContents.all_lines/1)
        |> Enum.flat_map(& &1.serials)
        |> MapSet.new()

      case Enum.find(damaged, &(not MapSet.member?(known, &1))) do
        nil -> :ok
        serial -> {:error, {:invalid, "#{serial} is not in this SSCC."}}
      end
    end
  end

  defp declare_receiving_problems!(%GoodsReceipt{} = receipt) do
    batches =
      Repo.all(
        from b in Batch,
          where: b.goods_receipt_id == ^receipt.id and b.status == :quarantined
      )

    Enum.each(batches, fn batch ->
      result =
        if expired_line?(batch),
          do: Batches.mark_expired(batch, nil),
          else:
            Batches.mark_damaged(batch, "Flagged damaged at receiving — #{receipt.number}", nil)

      case result do
        {:ok, _} -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp post_manual!(%Scope{organization_id: organization_id} = scope, site, line, origin) do
    ssccs = Enum.reject([line.sscc], &is_nil/1)
    ensure_not_received!(organization_id, ssccs, [line])
    ensure_not_expired!([line])

    receipt =
      insert_receipt!(scope, origin, true, %{sscc: line.sscc, sscc_kind: line.sscc && :case})

    unit_id = line.sscc && ensure_unit!(organization_id, site, receipt, line.sscc, :case, nil)

    post_line!(scope, site, receipt, unit_id, line, line.sscc)
    record_receipt_event!(receipt, site, ssccs)
  end

  defp notify_received(receipt) do
    ThamaniDawa.Partners.Webhooks.Publisher.receipt(receipt, "receipt.created")

    ThamaniDawa.Notifications.event(receipt.organization_id, "stock_received", %{
      "goods_receipt_id" => receipt.id
    })
  end

  defp record_receipt_event!(receipt, _site, []) do
    notify_received(receipt)
    preload_receipt(receipt)
  end

  defp record_receipt_event!(receipt, site, ssccs) do
    case ThamaniDawa.Epcis.record_consignment_receipt(receipt, site, ssccs) do
      {:ok, _event} ->
        notify_received(receipt)
        preload_receipt(receipt)

      {:error, reason} ->
        Repo.rollback({:epcis, reason})
    end
  end

  defp insert_receipt!(
         %Scope{organization_id: organization_id} = scope,
         origin,
         needs_review,
         unit
       ) do
    %GoodsReceipt{}
    |> GoodsReceipt.changeset(%{
      number: next_number!(organization_id),
      posting_key: Ecto.UUID.generate(),
      received_at: DateTime.utc_now(:second),
      received_by_id: scope.user.id
    })
    |> Ecto.Changeset.change(%{
      organization_id: organization_id,
      needs_review: needs_review,
      sscc: unit.sscc,
      sscc_kind: unit.sscc_kind,
      origin_gln: origin.gln,
      origin_company: Map.get(origin, :company),
      origin_address: Map.get(origin, :address),
      origin_po_box: Map.get(origin, :po_box),
      origin_site_id: own_site_id(organization_id, Map.get(origin, :site_id))
    })
    |> Repo.audited_insert!()
  end

  defp own_site_id(_organization_id, nil), do: nil

  defp own_site_id(organization_id, site_id) do
    if Repo.exists?(
         from s in Site, where: s.id == ^site_id and s.organization_id == ^organization_id
       ),
       do: site_id
  end

  @doc """
  True when the scanned unit, one of its shippers, or a serial in it is
  already received into `organization_id`, so receiving it would be refused.
  """
  def already_received?(organization_id, %{sscc: sscc, cases: cases} = contents) do
    ssccs = [sscc | Enum.map(cases, & &1.sscc)]
    received?(organization_id, ssccs, SsccContents.all_lines(contents))
  end

  @doc "True when the organization already received this SSCC."
  def sscc_received?(organization_id, sscc) do
    Repo.exists?(
      from u in LogisticUnit, where: u.organization_id == ^organization_id and u.sscc == ^sscc
    )
  end

  defp ensure_not_received!(organization_id, ssccs, lines) do
    if received?(organization_id, ssccs, lines), do: Repo.rollback(:already_received)
  end

  defp received?(organization_id, ssccs, lines) do
    (ssccs != [] and
       Repo.exists?(
         from u in LogisticUnit,
           where: u.organization_id == ^organization_id and u.sscc in ^ssccs
       )) or
      Enum.any?(lines, fn line ->
        line.serials != [] and
          Repo.exists?(
            from s in StockSerial,
              where:
                s.organization_id == ^organization_id and s.gtin == ^line.gtin and
                  s.serial in ^line.serials and s.status in [:in_stock, :reserved]
          )
      end)
  end

  defp ensure_not_expired!(lines) do
    today = BusinessDate.today()

    if Enum.any?(lines, &(is_nil(&1.expiry_date) or Date.compare(&1.expiry_date, today) != :gt)),
      do: Repo.rollback(:expired_stock)
  end

  defp ensure_unit!(organization_id, site, receipt, sscc, kind, parent_id) do
    {:ok, _} =
      %LogisticUnit{}
      |> LogisticUnit.changeset(%{
        organization_id: organization_id,
        sscc: sscc,
        kind: kind,
        source: :inbound,
        site_id: site.id,
        goods_receipt_id: receipt.id,
        parent_logistic_unit_id: parent_id
      })
      |> Repo.insert(on_conflict: :nothing, conflict_target: [:organization_id, :sscc])

    Repo.get_by!(LogisticUnit, organization_id: organization_id, sscc: sscc).id
  end

  defp post_line!(scope, site, receipt, unit_id, line, sscc, status \\ :active) do
    quantity = if line.serials == [], do: Map.get(line, :quantity, 0), else: length(line.serials)
    if quantity <= 0, do: Repo.rollback(:empty_delivery)

    posting = %{
      gtin: line.gtin,
      batch_no: line.batch_no,
      production_date: line.production_date,
      expiry_date: line.expiry_date,
      quantity: quantity,
      serials: line.serials,
      sscc: sscc
    }

    batch =
      case Map.get(line, :product_id) do
        nil -> post_consignment_line!(scope, site, receipt, posting, status)
        product_id -> post_product_line!(scope, site, receipt, product_id, posting)
      end

    # Damaged serials stay on the receipt batch. They are not stock, so a
    # later pack or scan cannot treat them as sellable.
    if status == :active,
      do: put_stock_serials!(scope.organization_id, site, receipt, batch, unit_id, line)

    if status == :quarantined,
      do: record_write_off!(scope.organization_id, site, receipt, batch, posting)

    batch
  end

  defp record_write_off!(organization_id, site, receipt, batch, posting) do
    Repo.insert!(%WriteOff{
      organization_id: organization_id,
      goods_receipt_id: receipt.id,
      product_id: batch.product_id,
      site_id: site.id,
      kind: if(expired_line?(posting), do: :expired, else: :damaged),
      gtin: posting.gtin,
      batch_no: posting.batch_no,
      sscc: posting.sscc,
      expiry_date: posting.expiry_date,
      quantity: posting.quantity
    })
  end

  defp post_product_line!(scope, site, receipt, product_id, line) do
    organization_id = scope.organization_id
    product = Repo.get_by!(Product, id: product_id, organization_id: organization_id)

    existing =
      Repo.one(
        from b in Batch,
          where:
            b.organization_id == ^organization_id and b.product_id == ^product.id and
              b.site_id == ^site.id and b.batch_no == ^line.batch_no and b.status == :active,
          lock: "FOR UPDATE"
      )

    case existing do
      nil -> create_consignment_batch!(scope, site, receipt, product, line)
      batch -> add_to_batch!(scope, batch, line)
    end
  end

  defp put_stock_serials!(
         organization_id,
         site,
         receipt,
         batch,
         unit_id,
         line,
         status \\ :in_stock
       )

  defp put_stock_serials!(
         _organization_id,
         _site,
         _receipt,
         _batch,
         _unit_id,
         %{serials: []},
         _status
       ),
       do: :ok

  defp put_stock_serials!(organization_id, site, receipt, %Batch{} = batch, unit_id, line, status) do
    now = DateTime.utc_now(:second)

    rows =
      Enum.map(line.serials, fn serial ->
        %{
          organization_id: organization_id,
          site_id: site.id,
          batch_id: batch.id,
          logistic_unit_id: unit_id,
          goods_receipt_id: receipt.id,
          gtin: line.gtin,
          serial: serial,
          status: status,
          inserted_at: now,
          updated_at: now
        }
      end)

    Repo.insert_all(StockSerial, rows,
      on_conflict:
        {:replace,
         [:site_id, :batch_id, :logistic_unit_id, :goods_receipt_id, :status, :updated_at]},
      conflict_target: [:organization_id, :gtin, :serial]
    )

    :ok
  end

  defp manual_line(organization_id, entry) do
    serials = manual_serials(Map.get(entry, :serials, []))
    sscc = blank_to_nil(Map.get(entry, :sscc))
    product = manual_product(organization_id, entry[:product_id])
    quantity = entry[:quantity] || 0

    with :ok <- manual_check(is_nil(product), :product_required),
         :ok <- manual_check(sscc && not ThamaniDawa.GS1.Sscc.valid?(sscc), :invalid_sscc),
         :ok <- manual_check(blank?(entry[:batch_no]), :batch_required),
         :ok <- manual_check(is_nil(entry[:expiry_date]), :expiry_required),
         :ok <- manual_check(serials == [] and quantity <= 0, :quantity_required) do
      {:ok,
       %{
         product_id: product.id,
         gtin: product.gtin,
         batch_no: String.trim(entry[:batch_no]),
         production_date: entry[:production_date],
         expiry_date: entry[:expiry_date],
         quantity: if(serials == [], do: quantity, else: length(serials)),
         serials: serials,
         sscc: sscc
       }}
    end
  end

  defp manual_check(true, reason), do: {:error, reason}
  defp manual_check(_failed, _reason), do: :ok

  defp manual_serials(serials) do
    serials |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq()
  end

  defp manual_product(_organization_id, nil), do: nil

  defp manual_product(organization_id, product_id),
    do: Repo.get_by(Product, id: product_id, organization_id: organization_id)

  defp blank_to_nil(value) do
    case value |> to_string() |> String.trim() do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank?(value), do: is_nil(value) or (is_binary(value) and String.trim(value) == "")

  @doc """
  Copies a consumed upload entry's temp file to
  `goods_receipts/<receipt_id>/` under the uploads root (see
  `ThamaniDawa.Uploads`) and records it as an
  `Attachment`. Called once the `GoodsReceipt` row exists (its id names the
  storage directory).
  """
  def store_attachment!(%GoodsReceipt{} = receipt, doc_type, tmp_path, entry, uploaded_by_id)
      when doc_type in [:delivery_note, :invoice, :coa, :po, :other] do
    dir = Path.join(Uploads.dir("goods_receipts"), to_string(receipt.id))
    File.mkdir_p!(dir)

    stored_filename = "#{Ecto.UUID.generate()}-#{entry.client_name}"
    dest = Path.join(dir, stored_filename)
    File.cp!(tmp_path, dest)

    %Attachment{}
    |> Attachment.changeset(%{
      doc_type: doc_type,
      filename: entry.client_name,
      path: "/uploads/goods_receipts/#{receipt.id}/#{stored_filename}",
      content_type: entry.client_type,
      byte_size: entry.client_size,
      goods_receipt_id: receipt.id,
      uploaded_by_id: uploaded_by_id
    })
    |> Repo.audited_insert!()
  end

  @doc """
  Posts a delivery's staged line items as one goods receipt. `origin` is
  `nil` for the pharmacy/lab org portal (which still records a supplier per
  line, cast directly onto each item's attrs) — or the GLN resolved live
  via `ThamaniDawa.Distributor.GlnLookup.resolve_party/1` for the
  distributor portal, snapshotted once onto the receipt header.
  """
  def receive_delivery(
        organization_id,
        user_id,
        items,
        posting_key,
        origin \\ nil,
        return_opts \\ %{}
      )
      when is_list(items) and is_binary(posting_key) do
    Repo.transaction(fn ->
      lock_delivery_ssccs(organization_id, items)

      case Repo.get_by(GoodsReceipt, organization_id: organization_id, posting_key: posting_key) do
        %GoodsReceipt{} = receipt ->
          preload_receipt(receipt)

        nil ->
          case received_sscc_receipt(organization_id, items) do
            %GoodsReceipt{} = receipt ->
              preload_receipt(receipt)

            nil ->
              create_and_post(organization_id, user_id, items, posting_key, origin, return_opts)
          end
      end
    end)
  end

  defp lock_delivery_ssccs(organization_id, items) do
    items
    |> Enum.map(&item_sscc/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.each(fn sscc ->
      key = "goods-receipt:#{organization_id}:#{sscc}"
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [key])
    end)
  end

  # A repeat scan of SSCCs already stored for this organization is the receipt
  # that first took them in. Creating another receipt would hit
  # `logistic_units_organization_id_sscc_index` or add the same units twice.
  defp received_sscc_receipt(_organization_id, []), do: nil

  defp received_sscc_receipt(organization_id, items) do
    ssccs = items |> Enum.map(&item_sscc/1) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    if ssccs == [] do
      nil
    else
      by_sscc =
        organization_id
        |> logistic_units_for_ssccs(ssccs)
        |> Map.new(&{&1.sscc, &1})

      with true <-
             Enum.all?(ssccs, fn sscc ->
               match?(%LogisticUnit{goods_receipt_id: id} when is_integer(id), by_sscc[sscc])
             end),
           %LogisticUnit{goods_receipt_id: receipt_id} <- by_sscc[hd(ssccs)] do
        Repo.get(GoodsReceipt, receipt_id)
      else
        _ -> nil
      end
    end
  end

  defp logistic_units_for_ssccs(organization_id, ssccs) do
    Repo.all(
      from u in LogisticUnit,
        where: u.organization_id == ^organization_id and u.sscc in ^ssccs
    )
  end

  defp create_and_post(organization_id, user_id, items, posting_key, origin, return_opts) do
    if items == [], do: Repo.rollback(:empty_delivery)

    items = maybe_tag_return_status(items, return_opts)

    case insert_posted_receipt(organization_id, user_id, posting_key, origin, return_opts) do
      {:ok, %GoodsReceipt{id: nil}} ->
        organization_id
        |> receipt_for_posting_key!(posting_key)
        |> preload_receipt()

      {:ok, receipt} ->
        units = create_logistic_units!(organization_id, receipt.id, items)
        Enum.each(items, &post_item!(organization_id, user_id, receipt.id, &1, units))
        if return_opts[:declare_damage], do: declare_receiving_problems!(receipt)

        case ThamaniDawa.Epcis.record_goods_receipt(receipt) do
          {:ok, _events} ->
            notify_received(receipt)
            preload_receipt(receipt)

          {:error, reason} ->
            Repo.rollback(reason)

          other ->
            Repo.rollback(other)
        end

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp insert_posted_receipt(
         organization_id,
         user_id,
         posting_key,
         origin,
         return_opts,
         attempts \\ 2
       ) do
    changeset =
      %GoodsReceipt{}
      |> GoodsReceipt.changeset(%{
        number: next_number!(organization_id),
        posting_key: posting_key,
        received_at: DateTime.utc_now() |> DateTime.truncate(:second),
        received_by_id: user_id,
        is_return: Map.get(return_opts, :is_return, false)
      })
      |> Ecto.Changeset.put_change(:organization_id, organization_id)
      |> maybe_put_origin(origin)

    case Repo.audited_insert(changeset,
           on_conflict: :nothing,
           conflict_target: [:organization_id, :posting_key]
         ) do
      {:error, changeset} = error ->
        if attempts > 0 and constraint_taken?(changeset, :number) do
          insert_posted_receipt(
            organization_id,
            user_id,
            posting_key,
            origin,
            return_opts,
            attempts - 1
          )
        else
          error
        end

      result ->
        result
    end
  end

  defp maybe_tag_return_status(items, %{status: status}) when is_binary(status) do
    Enum.map(items, fn item -> %{item | attrs: Map.put(item.attrs, "status", status)} end)
  end

  defp maybe_tag_return_status(items, _return_opts), do: items

  defp maybe_put_origin(changeset, nil), do: changeset

  defp maybe_put_origin(changeset, origin) do
    attrs = %{
      origin_gln: origin.gln,
      origin_company: origin.company,
      origin_address: origin.address,
      origin_site_id: Map.get(origin, :site_id)
    }

    attrs =
      case Map.get(origin, :po_box) do
        po_box when is_binary(po_box) and po_box != "" ->
          Map.put(attrs, :origin_po_box, po_box)

        _missing_or_blank ->
          attrs
      end

    Ecto.Changeset.change(changeset, attrs)
  end

  defp next_number!(organization_id) do
    {1, _} =
      Repo.update_all(
        from(o in Organization, where: o.id == ^organization_id),
        inc: [next_goods_receipt_number: 1]
      )

    organization = Repo.get!(Organization, organization_id)

    "GRN-" <>
      String.pad_leading(Integer.to_string(organization.next_goods_receipt_number), 6, "0")
  end

  defp preload_receipt(receipt),
    do:
      Repo.preload(receipt,
        items: [:product, :site, :supplier],
        received_by: [],
        attachments: []
      )

  defp receipt_for_posting_key!(organization_id, posting_key) do
    Repo.get_by!(GoodsReceipt, organization_id: organization_id, posting_key: posting_key)
  end

  defp create_logistic_units!(organization_id, receipt_id, items) do
    items
    |> Enum.group_by(&item_sscc/1)
    |> Enum.reject(fn {sscc, _group} -> is_nil(sscc) end)
    |> Map.new(fn {sscc, group} ->
      {sscc, find_or_create_logistic_unit!(organization_id, receipt_id, sscc, group)}
    end)
  end

  defp find_or_create_logistic_unit!(organization_id, receipt_id, sscc, group) do
    site_id = group |> List.first() |> item_site_id()

    {:ok, _} =
      %LogisticUnit{}
      |> LogisticUnit.changeset(%{
        organization_id: organization_id,
        sscc: sscc,
        kind: :case,
        source: :inbound,
        site_id: site_id,
        goods_receipt_id: receipt_id
      })
      |> Repo.insert(on_conflict: :nothing, conflict_target: [:organization_id, :sscc])

    Repo.get_by!(LogisticUnit, organization_id: organization_id, sscc: sscc).id
  end

  defp item_sscc(%{attrs: attrs}), do: normalize_sscc(Map.get(attrs, "sscc"))

  defp item_site_id(%{attrs: attrs}) do
    case Map.get(attrs, "site_id") do
      id when id in [nil, ""] -> nil
      id -> id
    end
  end

  defp normalize_sscc(sscc) when is_binary(sscc) do
    case String.trim(sscc) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_sscc(_sscc), do: nil

  defp post_item!(organization_id, user_id, receipt_id, %{attrs: attrs} = item, units) do
    attrs = Map.put(attrs, "goods_receipt_id", receipt_id)
    unit_id = item_sscc(item) && Map.get(units, item_sscc(item))

    attrs =
      if is_integer(unit_id),
        do: Map.put(attrs, "logistic_unit_id", unit_id),
        else: attrs

    result =
      cond do
        already_posted_unit?(organization_id, unit_id, receipt_id) ->
          {:ok, :already_posted}

        attrs["site_id"] in [nil, ""] ->
          post_org_batch!(organization_id, Map.delete(attrs, "site_id"))

        true ->
          attrs = ensure_line_product!(organization_id, attrs)
          post_site_batch!(organization_id, user_id, attrs)
      end

    case result do
      {:ok, _batch} -> :ok
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp ensure_line_product!(organization_id, attrs) do
    if attrs["product_id"] in [nil, ""] do
      Map.put(attrs, "product_id", consignment_product!(organization_id, attrs["gtin"]).id)
    else
      attrs
    end
  end

  # `on_conflict: :nothing` keeps the logistic unit that already owns this
  # SSCC. Its goods receipt is the one that posted the stock; adding the
  # quantity again would double the lot.
  defp already_posted_unit?(_organization_id, nil, _receipt_id), do: false

  defp already_posted_unit?(organization_id, unit_id, receipt_id) do
    case Repo.get_by(LogisticUnit, id: unit_id, organization_id: organization_id) do
      %LogisticUnit{goods_receipt_id: other_id}
      when is_integer(other_id) and other_id != receipt_id ->
        true

      _unit ->
        false
    end
  end

  defp post_site_batch!(organization_id, user_id, attrs) do
    product_id = attr_id(attrs, "product_id")
    site_id = attr_id(attrs, "site_id")
    batch_no = line_batch_no(attrs)
    status = line_status(attrs)

    case lock_site_batch(organization_id, product_id, site_id, batch_no, status) do
      %Batch{} = batch ->
        merge_or_reject_duplicate_site_batch!(organization_id, user_id, batch, attrs)

      nil ->
        case Batches.create_batch(organization_id, attrs) do
          {:ok, batch} ->
            Batches.receive_batch(batch, user_id)

          {:error, changeset} = error ->
            if constraint_taken?(
                 changeset,
                 :batch_no,
                 "batches_org_product_site_batch_no_status_index"
               ) do
              case lock_site_batch(organization_id, product_id, site_id, batch_no, status) do
                %Batch{} = batch ->
                  merge_or_reject_duplicate_site_batch!(organization_id, user_id, batch, attrs)

                nil ->
                  error
              end
            else
              error
            end
        end
    end
  end

  defp post_org_batch!(organization_id, attrs) do
    attrs = ensure_line_product!(organization_id, attrs)
    product_id = attr_id(attrs, "product_id")
    batch_no = line_batch_no(attrs)
    status = line_status(attrs)

    case lock_org_batch(organization_id, product_id, batch_no) do
      %Batch{status: ^status} = batch ->
        merge_or_reject_duplicate_org_batch!(organization_id, batch, attrs)

      %Batch{} ->
        {:error, :lot_conflict}

      nil ->
        case Batches.receive_into_org_stock(organization_id, attrs) do
          {:ok, _batch} = ok ->
            ok

          {:error, changeset} = error ->
            if constraint_taken?(
                 changeset,
                 :batch_no,
                 "batches_org_product_batch_no_undispatched_index"
               ) do
              case lock_org_batch(organization_id, product_id, batch_no) do
                %Batch{status: ^status} = batch ->
                  merge_or_reject_duplicate_org_batch!(organization_id, batch, attrs)

                _missing_or_other_status ->
                  error
              end
            else
              error
            end
        end
    end
  end

  defp merge_or_reject_duplicate_site_batch!(organization_id, user_id, batch, attrs) do
    if merge_received_line?(batch, attrs) do
      add_received_batch!(batch, user_id, attrs)
    else
      case Batches.create_batch(organization_id, attrs) do
        {:ok, created} -> Batches.receive_batch(created, user_id)
        {:error, _} = error -> error
      end
    end
  end

  defp merge_or_reject_duplicate_org_batch!(organization_id, batch, attrs) do
    if merge_received_line?(batch, attrs) do
      add_received_batch!(batch, nil, attrs)
    else
      Batches.receive_into_org_stock(organization_id, attrs)
    end
  end

  # A later delivery of the same lot adds onto the site batch. A sealed case
  # also posts one line per serial against the receipt that just created that
  # batch; the unique index cannot store those as separate rows, so a new
  # serial joins the row. A second line with no new serial still fails the
  # insert and rolls the receipt back.
  defp merge_received_line?(batch, attrs) do
    incoming_merges_into_receipt_batch?(batch, attrs) or new_serials_for_batch?(batch, attrs)
  end

  defp incoming_merges_into_receipt_batch?(batch, attrs) do
    case attr_id(attrs, "goods_receipt_id") do
      receipt_id when is_integer(receipt_id) -> batch.goods_receipt_id != receipt_id
      _ -> true
    end
  end

  defp new_serials_for_batch?(batch, attrs) do
    existing = known_serials(batch)
    Enum.any?(line_serials(attrs), &(&1 not in existing))
  end

  defp known_serials(%Batch{serial: serial, serials: serials}) do
    [serial | serials || []]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
  end

  defp lock_site_batch(organization_id, product_id, site_id, batch_no, status)
       when is_integer(product_id) and is_integer(site_id) and is_binary(batch_no) do
    Repo.one(
      from b in Batch,
        where:
          b.organization_id == ^organization_id and b.product_id == ^product_id and
            b.site_id == ^site_id and b.batch_no == ^batch_no and b.status == ^status,
        lock: "FOR UPDATE"
    )
  end

  defp lock_site_batch(_organization_id, _product_id, _site_id, _batch_no, _status), do: nil

  defp lock_org_batch(organization_id, product_id, batch_no)
       when is_integer(product_id) and is_binary(batch_no) do
    Repo.one(
      from b in Batch,
        where:
          b.organization_id == ^organization_id and is_nil(b.site_id) and
            b.product_id == ^product_id and b.batch_no == ^batch_no,
        lock: "FOR UPDATE"
    )
  end

  defp lock_org_batch(_organization_id, _product_id, _batch_no), do: nil

  # Same org, product, site, batch number, and status — the key behind
  # `batches_org_product_site_batch_no_status_index`. A different site or a
  # different status is a different row and is inserted, not folded in.
  # A different expiry on that same key cannot be stored beside it, so it
  # stays an error instead of mixing two lots.
  defp add_received_batch!(%Batch{} = batch, user_id, attrs) do
    incoming_expiry = line_date(attrs, "expiry_date")
    same_site? = is_nil(batch.site_id) or batch.site_id == attr_id(attrs, "site_id")

    cond do
      not same_site? or batch.status != line_status(attrs) ->
        {:error, :lot_conflict}

      not is_nil(incoming_expiry) and batch.expiry_date != incoming_expiry ->
        {:error, :lot_conflict}

      true ->
        merge_received_batch!(batch, user_id, attrs)
    end
  end

  defp merge_received_batch!(%Batch{} = batch, user_id, attrs) do
    quantity = line_quantity(attrs)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    changes = %{
      quantity: batch.quantity + quantity,
      remaining_quantity: (batch.remaining_quantity || 0) + quantity,
      serials: Enum.uniq(known_serials(batch) ++ line_serials(attrs)),
      goods_receipt_id: attr_id(attrs, "goods_receipt_id") || batch.goods_receipt_id,
      logistic_unit_id: attr_id(attrs, "logistic_unit_id") || batch.logistic_unit_id,
      sscc: normalize_sscc(Map.get(attrs, "sscc") || Map.get(attrs, :sscc)) || batch.sscc,
      approver_id: batch.approver_id || user_id,
      received_at: batch.received_at || now
    }

    batch
    |> Ecto.Changeset.change(changes)
    |> Repo.audited_update()
  end

  defp constraint_taken?(%Ecto.Changeset{} = changeset, field, constraint_name \\ nil) do
    Enum.any?(changeset.errors, fn
      {^field, {_message, opts}} ->
        Keyword.get(opts, :constraint) == :unique and
          (is_nil(constraint_name) or Keyword.get(opts, :constraint_name) == constraint_name)

      _other ->
        false
    end)
  end

  defp attr_id(attrs, key) do
    atom_key =
      case key do
        key when is_atom(key) ->
          key

        key when is_binary(key) ->
          try do
            String.to_existing_atom(key)
          rescue
            ArgumentError -> nil
          end
      end

    raw = Map.get(attrs, key) || (atom_key && Map.get(attrs, atom_key))

    case raw do
      id when is_integer(id) ->
        id

      id when is_binary(id) ->
        case Integer.parse(id) do
          {parsed, ""} -> parsed
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp line_batch_no(attrs) do
    value = Map.get(attrs, "batch_no") || Map.get(attrs, :batch_no)

    case value do
      batch_no when is_binary(batch_no) ->
        case String.trim(batch_no) do
          "" -> nil
          trimmed -> trimmed
        end

      _ ->
        nil
    end
  end

  defp line_status(attrs) do
    raw = Map.get(attrs, "status") || Map.get(attrs, :status) || :active

    cond do
      is_atom(raw) and raw in Batch.statuses() ->
        raw

      is_binary(raw) ->
        Enum.find(Batch.statuses(), :active, &(Atom.to_string(&1) == raw))

      true ->
        :active
    end
  end

  defp line_quantity(attrs) do
    raw = Map.get(attrs, "quantity") || Map.get(attrs, :quantity) || 0

    cond do
      is_integer(raw) ->
        raw

      is_binary(raw) ->
        case Integer.parse(String.trim(raw)) do
          {parsed, ""} -> parsed
          _ -> 0
        end

      true ->
        0
    end
  end

  defp line_serials(attrs) do
    listed = Map.get(attrs, "serials") || Map.get(attrs, :serials) || []
    listed = if is_list(listed), do: listed, else: []
    single = Map.get(attrs, "serial") || Map.get(attrs, :serial)
    extra = if is_binary(single) and single != "", do: [single], else: []

    (listed ++ extra)
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
  end

  defp line_date(attrs, key) do
    raw = Map.get(attrs, key) || Map.get(attrs, to_existing_date_key(key))
    parse_line_date(raw)
  end

  defp to_existing_date_key("expiry_date"), do: :expiry_date
  defp to_existing_date_key("manufacture_date"), do: :manufacture_date
  defp to_existing_date_key(_key), do: nil

  defp parse_line_date(%Date{} = date), do: date

  defp parse_line_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_line_date(_value), do: nil

  @doc """
  Records a discrepancy for an expected SSCC/serial that wasn't physically
  confirmed at receiving. Never creates a `Batch` or fires an EPCIS event —
  there's no physical stock behind it, and the receiving org was never
  confirmed to be in possession of it. Investigation later closes it out
  as `found`, `lost`, or `stolen`.
  """
  def create_discrepancy!(organization_id, goods_receipt_id, attrs) do
    %ReceivingDiscrepancy{}
    |> ReceivingDiscrepancy.changeset(
      attrs
      |> Map.put("organization_id", organization_id)
      |> Map.put("goods_receipt_id", goods_receipt_id)
    )
    |> Repo.audited_insert!()
  end

  @doc "Open discrepancies awaiting investigation, newest first."
  def list_open_discrepancies(organization_id) do
    Repo.all(
      from d in ReceivingDiscrepancy,
        where: d.organization_id == ^organization_id and d.status == :open,
        order_by: [desc: d.inserted_at],
        preload: [goods_receipt: []]
    )
  end

  def get_discrepancy!(organization_id, id) do
    Repo.get_by!(ReceivingDiscrepancy, organization_id: organization_id, id: id)
  end

  @doc """
  Closes out a discrepancy as `found` (it turned up, no further action),
  `lost`, or `stolen`. The latter two require a `resolution_reference` — an
  investigation's conclusion, not a receiving clerk's guess — and, only at
  this point, create a minimal `Batch` scoped to exactly the resolved
  quantity/serial so `Batches.mark_lost/3`/`mark_stolen/3` can fire the
  correct EPCIS event. Nothing was ever reported before this; the receiving
  org was never confirmed to be in possession of it until now.
  """
  def resolve_discrepancy(%ReceivingDiscrepancy{} = discrepancy, resolver_id, attrs) do
    Repo.transaction(fn ->
      discrepancy
      |> split_discrepancy!(attrs)
      |> ReceivingDiscrepancy.resolve_changeset(Map.put(attrs, "resolved_by_id", resolver_id))
      |> Repo.audited_update()
      |> case do
        {:ok, resolved} -> finish_discrepancy_resolution(resolved, resolver_id)
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp split_discrepancy!(%ReceivingDiscrepancy{quantity: total} = discrepancy, attrs) do
    case parse_split(Map.get(attrs, "quantity"), total) do
      nil ->
        discrepancy

      quantity ->
        discrepancy
        |> Map.take([
          :sscc,
          :gtin,
          :batch_no,
          :serial,
          :expiry_date,
          :reason,
          :product_id,
          :site_id
        ])
        |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)
        |> Map.put("quantity", total - quantity)
        |> then(
          &create_discrepancy!(discrepancy.organization_id, discrepancy.goods_receipt_id, &1)
        )

        discrepancy |> Ecto.Changeset.change(quantity: quantity) |> Repo.audited_update!()
    end
  end

  defp parse_split(value, total) when is_integer(value) and value > 0 and value < total,
    do: value

  defp parse_split(value, total) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {int, ""} -> parse_split(int, total)
      _ -> nil
    end
  end

  defp parse_split(_value, _total), do: nil

  defp finish_discrepancy_resolution(resolved, resolver_id) do
    case escalate_if_needed(resolved, resolver_id) do
      {:ok, _batch} -> resolved
      :ok -> resolved
      {:error, reason} -> Repo.rollback(reason)
      other -> Repo.rollback(other)
    end
  end

  defp escalate_if_needed(%ReceivingDiscrepancy{status: status} = discrepancy, resolver_id)
       when status in [:lost, :stolen] do
    attrs = %{
      "product_id" => discrepancy.product_id,
      "site_id" => discrepancy.site_id,
      "gtin" => discrepancy.gtin,
      "batch_no" => discrepancy.batch_no,
      "expiry_date" => discrepancy.expiry_date,
      "quantity" => discrepancy.quantity,
      "serials" => if(discrepancy.serial, do: [discrepancy.serial], else: []),
      "status" => "quarantined",
      "received_at" => DateTime.utc_now(),
      "approver_id" => resolver_id
    }

    with {:ok, batch} <- Batches.create_batch(discrepancy.organization_id, attrs) do
      case status do
        :lost -> Batches.mark_lost(batch, discrepancy.resolution_reference, resolver_id)
        :stolen -> Batches.mark_stolen(batch, discrepancy.resolution_reference, resolver_id)
      end
    end
  end

  defp escalate_if_needed(%ReceivingDiscrepancy{status: :found} = discrepancy, resolver_id) do
    existing =
      Repo.one(
        from b in Batch,
          where:
            b.organization_id == ^discrepancy.organization_id and
              b.product_id == ^discrepancy.product_id and b.site_id == ^discrepancy.site_id and
              b.batch_no == ^discrepancy.batch_no and b.status == :active,
          lock: "FOR UPDATE"
      )

    result =
      case existing do
        nil ->
          Batches.create_batch(discrepancy.organization_id, %{
            "product_id" => discrepancy.product_id,
            "site_id" => discrepancy.site_id,
            "gtin" => discrepancy.gtin,
            "batch_no" => discrepancy.batch_no,
            "expiry_date" => discrepancy.expiry_date,
            "quantity" => discrepancy.quantity,
            "goods_receipt_id" => discrepancy.goods_receipt_id,
            "status" => "active",
            "received_at" => DateTime.utc_now(),
            "approver_id" => resolver_id
          })

        batch ->
          batch
          |> Ecto.Changeset.change(
            quantity: batch.quantity + discrepancy.quantity,
            remaining_quantity: batch.remaining_quantity + discrepancy.quantity
          )
          |> Repo.audited_update()
      end

    with {:ok, _batch} <- result do
      Repo.update_all(
        from(u in LogisticUnit,
          where:
            u.organization_id == ^discrepancy.organization_id and u.sscc == ^discrepancy.sscc and
              u.short_count >= ^discrepancy.quantity
        ),
        inc: [short_count: -discrepancy.quantity]
      )

      :ok
    end
  end

  defp escalate_if_needed(_discrepancy, _resolver_id), do: :ok
end
