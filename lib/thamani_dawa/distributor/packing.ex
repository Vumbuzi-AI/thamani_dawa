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
  alias ThamaniDawa.Distributor.Shipment
  alias ThamaniDawa.Distributor.Shipper
  alias ThamaniDawa.Repo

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
          where: s.gtin == ^gtin and s.serial == ^serial and s.status == :in_stock,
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

  @doc "How many packs are still in stock in a received unit."
  def in_stock_count(nil), do: 0

  def in_stock_count(unit_id) do
    Repo.aggregate(
      from(s in StockSerial, where: s.logistic_unit_id == ^unit_id and s.status == :in_stock),
      :count
    )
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
    {empty_ids, opened_ids} = units |> Enum.map(& &1.id) |> Enum.split_with(&empty_unit?/1)

    mark_units!(empty_ids, :decommissioned)
    mark_units!(opened_ids, :disaggregated)

    Enum.map(units, &opened_entry(&1, serials, units))
  end

  defp empty_unit?(unit_id) do
    ids = [unit_id | child_unit_ids(unit_id)]

    not Repo.exists?(
      from s in StockSerial,
        where: s.logistic_unit_id in ^ids and s.status in [:in_stock, :reserved]
    )
  end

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
            where: s.status in [:in_stock, :reserved],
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
