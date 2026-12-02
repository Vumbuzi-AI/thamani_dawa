defmodule ThamaniDawa.Distributor.Inventory do
  @moduledoc """
  Stock on hand by batch for the distributor Inventory page: how much is
  left, where, how it is packed (a received pallet or shipper, several
  shippers, or loose units) and whether a unit holding it has been opened.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.BusinessDate
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Repo

  @near_days 90

  def near_days, do: @near_days

  @doc """
  Batches with stock left, soonest expiry first. `filter` is `:all`,
  `:near` (expiring within #{@near_days} days) or `:low` (the product's
  total on hand is below its reorder level).
  """
  def list(organization_id, filter \\ :all) do
    organization_id
    |> base_query()
    |> apply_filter(organization_id, filter)
    |> Repo.all()
    |> with_packing()
  end

  @doc "Distinct products with stock on hand."
  def product_count(organization_id) do
    organization_id
    |> base_query()
    |> exclude(:order_by)
    |> exclude(:select)
    |> select([product: p], count(p.id, :distinct))
    |> Repo.one()
  end

  @doc "Products with the most units on hand."
  def top_products(organization_id, limit \\ 5) do
    organization_id
    |> base_query()
    |> exclude(:order_by)
    |> exclude(:select)
    |> group_by([product: p], p.id)
    |> select(
      [batch: b, product: p],
      {%{id: p.id, generic_name: p.generic_name, brand_name: p.brand_name},
       sum(b.remaining_quantity)}
    )
    |> order_by([batch: b], desc: sum(b.remaining_quantity))
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Counts for the filter tabs."
  def counts(organization_id) do
    %{
      all: organization_id |> base_query() |> Repo.aggregate(:count),
      near:
        organization_id
        |> base_query()
        |> apply_filter(organization_id, :near)
        |> Repo.aggregate(:count),
      low:
        organization_id
        |> base_query()
        |> apply_filter(organization_id, :low)
        |> Repo.aggregate(:count)
    }
  end

  defp base_query(organization_id) do
    from b in Batch,
      as: :batch,
      join: p in assoc(b, :product),
      as: :product,
      join: s in assoc(b, :site),
      as: :site,
      where: :distribution in s.activities,
      left_join: r in GoodsReceipt,
      on: r.id == b.goods_receipt_id,
      where: b.organization_id == ^organization_id,
      where: b.status == :active and b.remaining_quantity > 0,
      where: not is_nil(b.received_at),
      order_by: [asc: b.expiry_date, asc: p.generic_name, asc: b.id],
      select: %{
        id: b.id,
        product_name: p.generic_name,
        batch_no: b.batch_no,
        site_name: s.name,
        expiry_date: b.expiry_date,
        units: b.remaining_quantity,
        needs_review: coalesce(r.needs_review, false)
      }
  end

  defp apply_filter(query, _organization_id, :near) do
    cutoff = Date.add(BusinessDate.today(), @near_days)
    where(query, [batch: b], b.expiry_date <= ^cutoff)
  end

  defp apply_filter(query, organization_id, :low) do
    low_products =
      from b in Batch,
        join: p in assoc(b, :product),
        join: s in assoc(b, :site),
        where: :distribution in s.activities,
        where: b.organization_id == ^organization_id,
        where: b.status == :active and not is_nil(b.received_at),
        where: not is_nil(p.reorder_level),
        group_by: [p.id, p.reorder_level],
        having: sum(b.remaining_quantity) < p.reorder_level,
        select: p.id

    where(query, [product: p], p.id in subquery(low_products))
  end

  defp apply_filter(query, _organization_id, _filter), do: query

  defp with_packing(rows) do
    ids = Enum.map(rows, & &1.id)

    query =
      from s in StockSerial,
        join: u in LogisticUnit,
        on: u.id == s.logistic_unit_id,
        where: s.batch_id in ^ids and s.status == :in_stock,
        distinct: true,
        select: {s.batch_id, %{sscc: u.sscc, kind: u.kind, status: u.status}}

    units = query |> Repo.all() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    Enum.map(rows, fn row ->
      batch_units = Map.get(units, row.id, [])
      Map.merge(row, %{packed_as: packed_as(batch_units), opened?: opened?(batch_units)})
    end)
  end

  defp packed_as([]), do: "Loose"
  defp packed_as([%{kind: :pallet, sscc: sscc}]), do: "Pallet …" <> String.slice(sscc, -4, 4)
  defp packed_as([%{sscc: sscc}]), do: "Shipper …" <> String.slice(sscc, -4, 4)

  defp packed_as(units) do
    count = Enum.count(units, &(&1.kind == :case))
    if count > 0, do: "#{count} shippers", else: "#{length(units)} units"
  end

  defp opened?(units), do: Enum.any?(units, &(&1.status == :disaggregated))

  @doc "The status shown for a row: Needs review, Opened, Near expiry or In stock."
  def status(%{needs_review: true}), do: {"warning", "Needs review"}
  def status(%{opened?: true}), do: {"info", "Opened"}

  def status(%{expiry_date: %Date{} = expiry}) do
    if Date.diff(expiry, BusinessDate.today()) <= @near_days,
      do: {"expiry", "Near expiry"},
      else: {"success", "In stock"}
  end

  def status(_row), do: {"success", "In stock"}
end
