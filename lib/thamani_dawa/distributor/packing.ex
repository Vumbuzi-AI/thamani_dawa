defmodule ThamaniDawa.Distributor.Packing do
  @moduledoc """
  How stock leaves a distributor warehouse inside a shipment.

  A received pallet or shipper can go out with the same contents, or its
  units can be scanned loose into a new shipper (break bulk). Every unit
  that leaves gets a new SSCC; the received SSCCs it came from are opened. Shippers of
  a shipment can be wrapped onto a new pallet. `StockSerial` rows say where
  every unit is, so this module answers which units a received SSCC still
  holds, and on approval which received units went out whole, which were
  opened, and moves the shipped serials out of stock.

  Every function here runs inside the caller's transaction.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor.SerialReservation
  alias ThamaniDawa.Distributor.Shipment
  alias ThamaniDawa.Distributor.ShipmentItem
  alias ThamaniDawa.Distributor.Shipper
  alias ThamaniDawa.Repo

  defmacrop unseen_count(status) do
    quote do
      fragment("count(*) FILTER (WHERE ? = 'unseen')", unquote(status))
    end
  end

  @doc """
  The received unit with `sscc` at `site_id`, with the in-stock serials it
  holds (its own and, for a pallet, its shippers'), or an error:
  `:unit_not_found`, `:unit_opened`, `:unit_shipped` or `:unit_empty`.
  """
  def whole_unit(organization_id, site_id, sscc) do
    unit =
      Repo.one(
        from u in LogisticUnit,
          where: u.organization_id == ^organization_id and u.sscc == ^sscc,
          where: u.site_id == ^site_id
      )

    with {:ok, unit} <- usable_unit(unit),
         {:ok, serials} <- unit_serials(organization_id, unit) do
      {:ok, unit, serials}
    end
  end

  defp usable_unit(nil), do: {:error, :unit_not_found}
  defp usable_unit(%LogisticUnit{status: :disaggregated}), do: {:error, :unit_opened}
  defp usable_unit(%LogisticUnit{status: :shipped}), do: {:error, :unit_shipped}
  defp usable_unit(%LogisticUnit{status: :decommissioned}), do: {:error, :unit_empty}
  defp usable_unit(unit), do: {:ok, unit}

  defp unit_serials(organization_id, unit) do
    unit_ids = [unit.id | child_unit_ids(unit.id)]

    if Repo.exists?(
         from s in StockSerial, where: s.logistic_unit_id in ^unit_ids and s.status == :unseen
       ),
       do: {:error, :unit_short},
       else: whole_unit_serials(organization_id, unit_ids)
  end

  defp whole_unit_serials(organization_id, unit_ids) do

    serials =
      Repo.all(
        from s in StockSerial,
          join: b in Batch,
          on: b.id == s.batch_id,
          left_join: p in assoc(b, :product),
          where: s.organization_id == ^organization_id and s.logistic_unit_id in ^unit_ids,
          where: s.status == :in_stock,
          order_by: [asc: s.gtin, asc: s.serial],
          select: %{
            gtin: s.gtin,
            serial: s.serial,
            batch_id: b.id,
            batch_no: b.batch_no,
            production_date: b.manufacture_date,
            expiry_date: b.expiry_date,
            product_id: b.product_id,
            product_name: p.generic_name
          }
      )

    if serials == [], do: {:error, :unit_empty}, else: {:ok, serials}
  end

  defp child_unit_ids(unit_id) do
    Repo.all(from u in LogisticUnit, where: u.parent_logistic_unit_id == ^unit_id, select: u.id)
  end

  @doc "The shippers on a received pallet."
  def child_units(%LogisticUnit{id: id}),
    do: Repo.all(from u in LogisticUnit, where: u.parent_logistic_unit_id == ^id, order_by: u.id)

  @doc """
  The in-stock pack `%{gtin, serial}` at `site_id`, with its batch and the
  SSCC it sits in (`source_sscc`, nil when loose), or `{:error, :not_in_stock}`.
  """
  def stock_pack(organization_id, site_id, %{gtin: gtin, serial: serial}) do
    pack =
      Repo.one(
        from s in StockSerial,
          join: b in Batch,
          on: b.id == s.batch_id,
          left_join: p in assoc(b, :product),
          left_join: u in LogisticUnit,
          on: u.id == s.logistic_unit_id,
          where: s.organization_id == ^organization_id and s.site_id == ^site_id,
          where: s.gtin == ^gtin and s.serial == ^serial and s.status in [:in_stock, :unseen],
          select: %{
            gtin: s.gtin,
            serial: s.serial,
            batch_id: b.id,
            batch_no: b.batch_no,
            production_date: b.manufacture_date,
            expiry_date: b.expiry_date,
            product_id: b.product_id,
            product_name: p.generic_name,
            logistic_unit_id: s.logistic_unit_id,
            source_sscc: u.sscc
          }
      )

    if pack, do: {:ok, pack}, else: {:error, :not_in_stock}
  end

  @doc """
  Products with free stock at `site_id` whose generic or brand name matches
  `term`, most stock first: `[%{id, name, brand_name, strength, packs}]`.
  Packs already in `shipment` or held by another shipment are not counted.
  """
  def search_products(%Shipment{} = shipment, term, limit \\ 8) do
    pattern = "%" <> escape_like(String.trim(term)) <> "%"

    shipment
    |> products_query()
    |> where([product: p], ilike(p.generic_name, ^pattern) or ilike(p.brand_name, ^pattern))
    |> product_totals()
    |> Enum.take(limit)
  end

  @doc "The product with `gtin` if it has free stock at the shipment's origin site, else nil."
  def product_by_gtin(%Shipment{} = shipment, gtin) do
    shipment
    |> products_query()
    |> where([product: p], p.gtin == ^gtin)
    |> product_totals()
    |> List.first()
  end

  defp products_query(shipment) do
    shipment
    |> free_serials_query()
    |> join(:inner, [batch: b], p in assoc(b, :product), as: :product)
    |> group_by([s, batch: b, product: p], [p.id, s.logistic_unit_id, b.id])
    |> select([s, batch: b, product: p], %{
      id: p.id,
      name: p.generic_name,
      brand_name: p.brand_name,
      strength: p.strength,
      unit_id: s.logistic_unit_id,
      packs: count(s.id),
      unseen: unseen_count(s.status)
    })
  end

  defp product_totals(query) do
    query
    |> Repo.all()
    |> less_shortfall()
    |> Enum.group_by(& &1.id)
    |> Enum.map(fn {_id, [first | _] = rows} ->
      first
      |> Map.take([:id, :name, :brand_name, :strength])
      |> Map.put(:packs, rows |> Enum.map(& &1.packs) |> Enum.sum())
    end)
    |> Enum.filter(&(&1.packs > 0))
    |> Enum.sort_by(& &1.packs, :desc)
  end

  defp less_shortfall(rows) do
    unit_ids =
      rows |> Enum.filter(&(&1.unseen > 0)) |> Enum.map(& &1.unit_id) |> Enum.uniq()

    shorts =
      if unit_ids == [],
        do: %{},
        else:
          Map.new(
            Repo.all(
              from u in LogisticUnit,
                where: u.id in ^unit_ids and u.short_count > 0,
                select: {u.id, u.short_count}
            )
          )

    Enum.map(rows, fn row ->
      short = min(Map.get(shorts, row.unit_id, 0), row.unseen)
      %{row | packs: max(row.packs - short, 0)}
    end)
  end

  defp escape_like(term), do: String.replace(term, ~r/[\\%_]/, "\\\\\\0")

  @doc """
  The received pallets and shippers at the shipment's origin site that still
  hold free packs, newest first, each one top-level unit (a shipper on a
  pallet counts toward its pallet):
  `[%{id, sscc, kind, packs, shippers, products, gtins, batches, expiry_date, in_shipment?, opened?}]`.
  `products` and `batches` are the distinct names and batch numbers inside;
  `expiry_date` is the soonest. `opened?` is true when some packs already
  left, so the unit can't go out whole.
  """
  def received_units(%Shipment{} = shipment) do
    rows =
      shipment
      |> free_serials_query()
      |> join(:inner, [batch: b], p in assoc(b, :product), as: :product)
      |> where([s], not is_nil(s.logistic_unit_id))
      |> group_by([s, batch: b, product: p], [s.logistic_unit_id, b.id, p.id])
      |> select([s, batch: b, product: p], %{
        unit_id: s.logistic_unit_id,
        batch_no: b.batch_no,
        expiry_date: b.expiry_date,
        product: p.generic_name,
        gtin: p.gtin,
        packs: count(s.id),
        unseen: unseen_count(s.status)
      })
      |> Repo.all()
      |> less_shortfall()
      |> Enum.filter(&(&1.packs > 0))

    units = rows |> Enum.map(& &1.unit_id) |> load_with_parents()
    taken = taken_unit_ids(shipment)

    rows
    |> Enum.group_by(fn row ->
      unit = Map.fetch!(units, row.unit_id)
      unit.parent_logistic_unit_id || unit.id
    end)
    |> Enum.map(fn {top_id, top_rows} ->
      top = Map.fetch!(units, top_id)

      %{
        id: top.id,
        sscc: top.sscc,
        kind: top.kind,
        packs: Enum.sum(Enum.map(top_rows, & &1.packs)),
        shippers:
          top_rows |> Enum.map(& &1.unit_id) |> Enum.uniq() |> Enum.count(&(&1 != top.id)),
        products: top_rows |> Enum.map(& &1.product) |> Enum.uniq(),
        gtins: top_rows |> Enum.map(& &1.gtin) |> Enum.uniq(),
        batches: top_rows |> Enum.map(& &1.batch_no) |> Enum.uniq(),
        expiry_date:
          top_rows
          |> Enum.map(& &1.expiry_date)
          |> Enum.reject(&is_nil/1)
          |> Enum.min(Date, fn -> nil end),
        in_shipment?: MapSet.member?(taken, top.id),
        opened?: top.status != :active or Enum.any?(top_rows, &(&1.unseen > 0)),
        inserted_at: top.inserted_at
      }
    end)
    |> Enum.sort_by(& &1.inserted_at, {:desc, DateTime})
  end

  @doc """
  Free stock of one product at the shipment's origin site, soonest expiry
  first, laid out the way it sits in the warehouse:
  `[%{batch_id, batch_no, expiry_date, packs, pallets, shippers, loose}]`.
  A pallet is `%{id, sscc, status, packs, in_shipment?, shippers}`, a shipper
  `%{id, sscc, status, packs, in_shipment?}`, and `loose` counts packs
  that sit in no unit.
  """
  def product_stock(%Shipment{} = shipment, product_id) do
    rows =
      shipment
      |> free_serials_query()
      |> where([batch: b], b.product_id == ^product_id)
      |> join(:left, [s], u in LogisticUnit, on: u.id == s.logistic_unit_id, as: :unit)
      |> group_by([s, batch: b, unit: u], [b.id, u.id])
      |> select([s, batch: b, unit: u], %{
        batch_id: b.id,
        batch_no: b.batch_no,
        expiry_date: b.expiry_date,
        unit_id: u.id,
        packs: count(s.id),
        unseen: unseen_count(s.status)
      })
      |> Repo.all()
      |> less_shortfall()
      |> Enum.filter(&(&1.packs > 0))

    units = rows |> Enum.map(& &1.unit_id) |> Enum.reject(&is_nil/1) |> load_with_parents()
    taken = taken_unit_ids(shipment)
    packed = packed_by_batch(shipment, product_id)

    rows
    |> Enum.group_by(&{&1.batch_id, &1.batch_no, &1.expiry_date})
    |> Enum.map(fn {{batch_id, batch_no, expiry}, batch_rows} ->
      batch_id
      |> layout_batch(batch_no, expiry, batch_rows, units, taken)
      |> Map.put(:in_shipment, Map.get(packed, batch_id, 0))
    end)
    |> Enum.sort_by(&{Date.to_iso8601(&1.expiry_date || ~D[9999-12-31]), &1.batch_no})
  end

  defp packed_by_batch(%Shipment{id: shipment_id}, product_id) do
    from(i in ShipmentItem,
      where: i.shipment_id == ^shipment_id and i.product_id == ^product_id,
      where: not is_nil(i.batch_id),
      group_by: i.batch_id,
      select: {i.batch_id, count(i.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp layout_batch(batch_id, batch_no, expiry, rows, units, taken) do
    {loose_rows, unit_rows} = Enum.split_with(rows, &is_nil(&1.unit_id))

    shippers =
      Enum.map(unit_rows, fn row ->
        unit = Map.fetch!(units, row.unit_id)

        %{
          id: unit.id,
          sscc: unit.sscc,
          kind: unit.kind,
          status: unit.status,
          parent_id: unit.parent_logistic_unit_id,
          packs: row.packs,
          in_shipment?: MapSet.member?(taken, unit.id)
        }
      end)

    {on_pallets, alone} =
      Enum.split_with(shippers, &(&1.kind == :case and not is_nil(&1.parent_id)))

    pallets =
      on_pallets
      |> Enum.group_by(& &1.parent_id)
      |> Enum.map(fn {pallet_id, children} ->
        pallet = Map.fetch!(units, pallet_id)

        %{
          id: pallet.id,
          sscc: pallet.sscc,
          status: pallet.status,
          packs: Enum.sum(Enum.map(children, & &1.packs)),
          in_shipment?: MapSet.member?(taken, pallet.id),
          shippers: Enum.sort_by(children, & &1.sscc)
        }
      end)

    {own_pallets, loose_shippers} = Enum.split_with(alone, &(&1.kind == :pallet))

    pallets =
      pallets ++
        Enum.map(own_pallets, &Map.merge(&1, %{shippers: []}))

    %{
      batch_id: batch_id,
      batch_no: batch_no,
      sscc_ok?: ThamaniDawa.GS1.BatchNumber.valid?(batch_no),
      expiry_date: expiry,
      packs: Enum.sum(Enum.map(rows, & &1.packs)),
      pallets: Enum.sort_by(pallets, & &1.sscc),
      shippers: Enum.sort_by(loose_shippers, & &1.sscc),
      loose: Enum.sum(Enum.map(loose_rows, & &1.packs))
    }
  end

  defp load_with_parents([]), do: %{}

  defp load_with_parents(ids) do
    units = Repo.all(from u in LogisticUnit, where: u.id in ^Enum.uniq(ids))

    parent_ids =
      units
      |> Enum.map(& &1.parent_logistic_unit_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    parents = Repo.all(from u in LogisticUnit, where: u.id in ^parent_ids)
    Map.new(units ++ parents, &{&1.id, &1})
  end

  defp taken_unit_ids(%Shipment{id: shipment_id}) do
    from(sh in Shipper,
      where: sh.shipment_id == ^shipment_id and not is_nil(sh.source_logistic_unit_id),
      select: sh.source_logistic_unit_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  @doc """
  Up to `count` free packs of `batch_id` at the shipment's origin site that
  sit in `logistic_unit_id` (nil for packs in no unit), in serial order.
  """
  def free_packs(%Shipment{} = shipment, batch_id, logistic_unit_id, count) do
    shipment
    |> free_serials_query()
    |> where([batch: b], b.id == ^batch_id)
    |> where([s], s.status == :in_stock)
    |> in_unit(logistic_unit_id)
    |> join(:left, [batch: b], p in assoc(b, :product), as: :product)
    |> order_by([s], asc: s.gtin, asc: s.serial)
    |> limit(^count)
    |> select([s, batch: b, product: p], %{
      gtin: s.gtin,
      serial: s.serial,
      batch_id: b.id,
      batch_no: b.batch_no,
      production_date: b.manufacture_date,
      expiry_date: b.expiry_date,
      product_id: b.product_id,
      product_name: p.generic_name,
      logistic_unit_id: s.logistic_unit_id
    })
    |> Repo.all()
  end

  defp in_unit(query, nil), do: where(query, [s], is_nil(s.logistic_unit_id))
  defp in_unit(query, unit_id), do: where(query, [s], s.logistic_unit_id == ^unit_id)

  @doc """
  Stock a pick list can draw on at `site_id`: active batches with remaining
  quantity, one row per product batch, ordered by product then soonest
  expiry (FEFO): `[%{product_id, gtin, product_name, batch_no, expiry_date, packs}]`.
  `packs` is the batch's remaining quantity. `shipment_id` is accepted for
  callers that edit an existing shipment; batch quantities only drop at
  approval, so a draft's own packed units are still counted.
  """
  def pick_stock(organization_id, site_id, shipment_id \\ nil)

  def pick_stock(_organization_id, nil, _shipment_id), do: []

  def pick_stock(organization_id, site_id, _shipment_id) do
    from(b in Batch,
      join: p in assoc(b, :product),
      where: b.organization_id == ^organization_id and b.site_id == ^site_id,
      where: b.status == :active and b.remaining_quantity > 0,
      select: %{
        product_id: p.id,
        gtin: p.gtin,
        generic_name: p.generic_name,
        brand_name: p.brand_name,
        strength: p.strength,
        batch_no: b.batch_no,
        expiry_date: b.expiry_date,
        packs: b.remaining_quantity
      }
    )
    |> Repo.all()
    |> Enum.group_by(&{&1.product_id, &1.batch_no})
    |> Enum.map(fn {_key, [row | _] = rows} ->
      name =
        [row.brand_name || row.generic_name, row.strength]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join(" ")

      row
      |> Map.take([:product_id, :gtin, :batch_no, :expiry_date])
      |> Map.put(:packs, rows |> Enum.map(& &1.packs) |> Enum.sum())
      |> Map.put(:product_name, if(name == "", do: row.gtin, else: name))
    end)
    |> Enum.sort_by(
      &{&1.product_name, &1.gtin, Date.to_iso8601(&1.expiry_date || ~D[9999-12-31]), &1.batch_no}
    )
  end

  defp free_serials_query(%Shipment{} = shipment) do
    from s in StockSerial,
      as: :serial,
      join: b in Batch,
      as: :batch,
      on: b.id == s.batch_id,
      where: s.organization_id == ^shipment.organization_id,
      where: s.site_id == ^shipment.origin_site_id and s.status in [:in_stock, :unseen],
      where:
        not exists(
          from i in ShipmentItem,
            where: i.shipment_id == ^shipment.id,
            where: i.gtin == parent_as(:serial).gtin and i.serial == parent_as(:serial).serial
        ),
      where:
        not exists(
          from r in SerialReservation,
            where: r.shipment_id != ^shipment.id,
            where: r.barcode == parent_as(:serial).gtin and r.serial == parent_as(:serial).serial
        )
  end

  @doc """
  The loose packs in a shipment's break-bulk shippers, grouped by where they
  were picked from: `[%{key, product_name, batch, source_sscc, items}]`,
  each item `%{id, serial}`. `source_sscc` is nil for packs that were in no
  received unit.
  """
  def loose_pack_sources(%Shipment{id: shipment_id, organization_id: organization_id}) do
    from(i in ShipmentItem,
      join: sh in Shipper,
      on: sh.id == i.shipper_id,
      left_join: s in StockSerial,
      on: s.organization_id == ^organization_id and s.gtin == i.gtin and s.serial == i.serial,
      left_join: u in LogisticUnit,
      on: u.id == s.logistic_unit_id,
      where: i.shipment_id == ^shipment_id and sh.kind == "new_shipper",
      order_by: [asc: i.product_name, asc: i.batch, asc: u.sscc, asc: i.serial],
      select: %{
        id: i.id,
        serial: i.serial,
        product_name: i.product_name,
        batch: i.batch,
        source_sscc: u.sscc
      }
    )
    |> Repo.all()
    |> Enum.chunk_by(&{&1.product_name, &1.batch, &1.source_sscc})
    |> Enum.map(fn [first | _] = items ->
      %{
        key: Enum.join([first.batch, first.source_sscc || "loose", first.id], "-"),
        product_name: first.product_name,
        batch: first.batch,
        source_sscc: first.source_sscc,
        items: Enum.map(items, &Map.take(&1, [:id, :serial]))
      }
    end)
  end

  @doc "True when `unit_id` came in short and still holds packs whose serials aren't confirmed."
  def short_unit?(nil), do: false

  def short_unit?(unit_id) do
    Repo.exists?(
      from s in StockSerial, where: s.logistic_unit_id == ^unit_id and s.status == :unseen
    )
  end

  @doc "How many packs are still in stock in a received unit."
  def in_stock_count(nil), do: 0

  def in_stock_count(unit_id) do
    {in_stock, unseen} =
      Repo.one(
        from s in StockSerial,
          where: s.logistic_unit_id == ^unit_id and s.status in [:in_stock, :unseen],
          select: {count(s.id) - unseen_count(s.status), unseen_count(s.status)}
      )

    short = Repo.one(from u in LogisticUnit, where: u.id == ^unit_id, select: u.short_count) || 0
    in_stock + max(unseen - short, 0)
  end

  @doc "The kind of shipper a received unit becomes when it ships whole."
  def whole_kind(%LogisticUnit{kind: :pallet}), do: "existing_pallet"
  def whole_kind(%LogisticUnit{}), do: "existing_shipper"

  @doc """
  The raw GS1 element string recorded for a unit that was not scanned by
  itself because it shipped inside a whole SSCC.
  """
  def element_string(serial) do
    dates = if serial.expiry_date, do: "17" <> yymmdd(serial.expiry_date), else: ""
    "01#{serial.gtin}#{dates}10#{serial.batch_no}\u001d21#{serial.serial}"
  end

  defp yymmdd(%Date{} = date), do: Calendar.strftime(date, "%y%m%d")

  @doc """
  Whether a unit (or the pallet it sits on, or a shipper on it) is already
  in `shipment` as a whole unit.
  """
  def unit_in_shipment?(%Shipment{id: shipment_id}, %LogisticUnit{} = unit) do
    related = Enum.reject([unit.id, unit.parent_logistic_unit_id], &is_nil/1)
    related = related ++ child_unit_ids(unit.id)

    Repo.exists?(
      from sh in Shipper,
        where: sh.shipment_id == ^shipment_id and sh.source_logistic_unit_id in ^related
    )
  end

  @doc """
  Moves a shipment's units out of stock on approval and settles the received
  units they came from. Every received unit that gave up contents is opened:
  it becomes `:decommissioned` once nothing is left in it, otherwise
  `:disaggregated` (shown as Opened). A pallet a shipper was taken from is
  opened the same way. Returns what was opened, for the unpacking events:
  `[%{unit: unit, children: [%{gtin, serial}], sscc_children: [sscc]}]`.
  """
  def settle!(%Shipment{} = shipment) do
    items = Enum.flat_map(shipment.shippers, & &1.items)
    serials = ship_serials!(shipment, items)

    touched_ids = serials |> Enum.map(& &1.logistic_unit_id) |> Enum.reject(&is_nil/1)
    touched = load_units(Enum.uniq(touched_ids))

    parent_ids =
      touched
      |> Enum.map(& &1.parent_logistic_unit_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    units = touched ++ load_units(parent_ids -- Enum.map(touched, & &1.id))
    Enum.each(touched, &settle_unseen!/1)
    {empty_ids, opened_ids} = units |> Enum.map(& &1.id) |> Enum.split_with(&empty_unit?/1)

    mark_units!(empty_ids, :decommissioned)
    mark_units!(opened_ids, :disaggregated)

    Enum.map(units, &opened_entry(&1, serials, units))
  end

  defp empty_unit?(unit_id) do
    ids = [unit_id | child_unit_ids(unit_id)]

    not Repo.exists?(
      from s in StockSerial,
        where: s.logistic_unit_id in ^ids and s.status in [:in_stock, :reserved, :unseen]
    )
  end

  defp settle_unseen!(%LogisticUnit{short_count: short} = unit) when short > 0 do
    unseen = from(s in StockSerial, where: s.logistic_unit_id == ^unit.id and s.status == :unseen)

    if Repo.aggregate(unseen, :count) == short do
      Repo.update_all(unseen, set: [status: :not_found, updated_at: DateTime.utc_now(:second)])
    end

    :ok
  end

  defp settle_unseen!(_unit), do: :ok

  defp ship_serials!(shipment, items) do
    now = DateTime.utc_now(:second)

    items
    |> Enum.group_by(& &1.gtin, & &1.serial)
    |> Enum.flat_map(fn {gtin, serials} ->
      {_count, rows} =
        Repo.update_all(
          from(s in StockSerial,
            where: s.organization_id == ^shipment.organization_id,
            where: s.gtin == ^gtin and s.serial in ^serials,
            where: s.status in [:in_stock, :reserved, :unseen],
            select: %{gtin: s.gtin, serial: s.serial, logistic_unit_id: s.logistic_unit_id}
          ),
          set: [status: :shipped, shipment_id: shipment.id, updated_at: now]
        )

      rows
    end)
  end

  defp mark_units!([], _status), do: :ok

  defp mark_units!(ids, status) do
    Repo.update_all(from(u in LogisticUnit, where: u.id in ^ids),
      set: [status: status, updated_at: DateTime.utc_now(:second)]
    )

    :ok
  end

  defp load_units([]), do: []
  defp load_units(ids), do: Repo.all(from u in LogisticUnit, where: u.id in ^ids)

  defp opened_entry(unit, serials, units) do
    children =
      serials
      |> Enum.filter(&(&1.logistic_unit_id == unit.id))
      |> Enum.map(&%{gtin: &1.gtin, serial: &1.serial})

    sscc_children =
      units
      |> Enum.filter(&(&1.parent_logistic_unit_id == unit.id))
      |> Enum.map(& &1.sscc)

    %{unit: unit, children: children, sscc_children: sscc_children}
  end
end
