defmodule ThamaniDawa.Notifications.Content do
  @moduledoc "Loads the serial lines an event covers and turns them into email details and files."

  import Ecto.Query, warn: false

  alias ThamaniDawa.Manufacturing.{
    Batch,
    Pallet,
    Product,
    Serial,
    Shipment,
    ShipmentItem,
    ShipperSscc
  }

  alias ThamaniDawa.Repo

  @doc "Every serial line an event covers, with its product, batch, shipper and pallet."
  def lines(organization_id, "serials_created", %{"batch_id" => batch_id}) do
    organization_id
    |> line_query()
    |> where([s], s.manufacturer_batch_id == ^batch_id)
    |> Repo.all()
  end

  def lines(organization_id, "damaged", %{"declaration_id" => declaration_id}) do
    organization_id
    |> line_query()
    |> where([s], s.manufacturer_serial_declaration_id == ^declaration_id)
    |> Repo.all()
  end

  def lines(organization_id, "dispatched", %{"shipment_id" => shipment_id}) do
    items =
      Repo.all(
        from i in ShipmentItem,
          join: sh in Shipment,
          on: sh.id == i.manufacturer_shipment_id,
          where: sh.id == ^shipment_id and sh.organization_id == ^organization_id,
          select: {i.manufacturer_shipper_sscc_id, i.manufacturer_pallet_id}
      )

    shipper_ids = items |> Enum.map(&elem(&1, 0)) |> Enum.reject(&is_nil/1)
    pallet_ids = items |> Enum.map(&elem(&1, 1)) |> Enum.reject(&is_nil/1)

    organization_id
    |> line_query()
    |> where(
      [s, shipper: sh],
      s.manufacturer_shipper_sscc_id in ^shipper_ids or sh.manufacturer_pallet_id in ^pallet_ids
    )
    |> Repo.all()
  end

  def lines(organization_id, "shipment_dispatched", %{"distributor_shipment_id" => id}) do
    Repo.all(
      from i in ThamaniDawa.Distributor.ShipmentItem,
        join: shipment in ThamaniDawa.Distributor.Shipment,
        on: shipment.id == i.shipment_id and shipment.organization_id == i.organization_id,
        left_join: shipper in ThamaniDawa.Distributor.Shipper,
        on: shipper.id == i.shipper_id and shipper.organization_id == i.organization_id,
        left_join: pallet in ThamaniDawa.Distributor.Shipper,
        on: pallet.id == shipper.parent_shipper_id,
        where: i.organization_id == ^organization_id and shipment.id == ^id,
        order_by: [asc: i.gtin, asc: i.batch, asc: i.serial],
        select: %{
          product_id: i.product_id,
          product: i.product_name,
          gtin: i.gtin,
          batch: i.batch,
          expiry: i.expiry_date,
          serial: i.serial,
          shipper: shipper.sscc,
          pallet: pallet.sscc
        }
    )
  end

  def lines(organization_id, "stock_received", %{"goods_receipt_id" => id}) do
    Repo.all(
      from b in ThamaniDawa.Batches.Batch,
        join: p in ThamaniDawa.Products.Product,
        on: p.id == b.product_id and p.organization_id == b.organization_id,
        where: b.organization_id == ^organization_id and b.goods_receipt_id == ^id,
        order_by: [asc: b.gtin, asc: b.batch_no, asc: b.id],
        select: %{
          product_id: p.id,
          product: coalesce(p.brand_name, p.generic_name),
          gtin: b.gtin,
          batch: b.batch_no,
          expiry: b.expiry_date,
          serials: b.serials,
          quantity: b.quantity,
          shipper: b.sscc,
          pallet: nil
        }
    )
    |> Enum.flat_map(fn line ->
      {serials, line} = Map.pop(line, :serials)

      case serials do
        [_ | _] -> Enum.map(serials, &Map.merge(line, %{serial: &1, quantity: 1}))
        _ -> [Map.put(line, :serial, nil)]
      end
    end)
  end

  def lines(_organization_id, _trigger, _ref), do: []

  def shipment(organization_id, %{"shipment_id" => id}) do
    Repo.one(from s in Shipment, where: s.id == ^id and s.organization_id == ^organization_id)
  end

  def shipment(organization_id, %{"distributor_shipment_id" => id}) do
    Repo.one(
      from s in ThamaniDawa.Distributor.Shipment,
        where: s.id == ^id and s.organization_id == ^organization_id
    )
  end

  def shipment(_organization_id, _ref), do: nil

  defp line_query(organization_id) do
    from s in Serial,
      as: :serial,
      join: b in Batch,
      on: b.id == s.manufacturer_batch_id,
      join: p in Product,
      on: p.id == s.manufacturer_product_id,
      left_join: sh in ShipperSscc,
      as: :shipper,
      on: sh.id == s.manufacturer_shipper_sscc_id,
      left_join: pl in Pallet,
      on: pl.id == sh.manufacturer_pallet_id,
      where: s.organization_id == ^organization_id,
      order_by: [asc: p.name, asc: b.batch_no, asc: sh.code, asc: s.serial],
      select: %{
        product_id: p.id,
        product: p.name,
        gtin: p.gtin,
        batch: b.batch_no,
        production: b.production_date,
        expiry: b.expiry_date,
        serial: s.serial,
        shipper: sh.code,
        pallet: pl.code
      }
  end

  @doc "Lines grouped by product and batch with a quantity each."
  def summary(lines) do
    lines
    |> Enum.group_by(
      &{&1.product_id, &1.product, &1.gtin, &1.batch, Map.get(&1, :production), &1.expiry}
    )
    |> Enum.map(fn {{_id, product, gtin, batch, production, expiry}, rows} ->
      %{
        product: product,
        gtin: gtin,
        batch: batch,
        production: production,
        expiry: expiry,
        quantity: Enum.sum(Enum.map(rows, &Map.get(&1, :quantity, 1)))
      }
    end)
    |> Enum.sort_by(&{&1.product, &1.batch})
  end

  @doc "The files a rule asks for, as `{name, content_type, body}`."
  def files(rule, lines, ctx) do
    if rule.attach_csv, do: [csv_file(rule, lines, ctx)], else: []
  end

  defp csv_file(%{trigger: "shipper_packed", grouping: "together"}, lines, ctx) do
    rows =
      lines
      |> Enum.reject(&is_nil(&1.shipper))
      |> Enum.group_by(&{&1.shipper, &1.pallet, &1.gtin, &1.product, &1.batch, &1.expiry})
      |> Enum.map(fn {{shipper, pallet, gtin, product, batch, expiry}, rows} ->
        [shipper, pallet, gtin, product, batch, date(expiry), length(rows)]
      end)
      |> Enum.sort()

    csv(
      "shippers-#{ctx.slug}.csv",
      columns(%{trigger: "shipper_packed", grouping: "together"}),
      rows
    )
  end

  defp csv_file(%{trigger: "pallet_built", grouping: "together"}, lines, ctx) do
    rows =
      lines
      |> Enum.reject(&is_nil(&1.pallet))
      |> Enum.group_by(& &1.pallet)
      |> Enum.map(fn {pallet, rows} ->
        shippers = rows |> Enum.map(& &1.shipper) |> Enum.uniq() |> length()
        [pallet, shippers, length(rows)]
      end)
      |> Enum.sort()

    csv(
      "pallets-#{ctx.slug}.csv",
      columns(%{trigger: "pallet_built", grouping: "together"}),
      rows
    )
  end

  defp csv_file(rule, lines, ctx) do
    cols = columns(rule)
    rows = Enum.map(lines, fn l -> Enum.map(cols, &serial_value(l, &1)) end)
    csv("serials-#{ctx.slug}.csv", cols, rows)
  end

  defp serial_value(l, "quantity"), do: Map.get(l, :quantity, 1)
  defp serial_value(l, "serial"), do: l.serial
  defp serial_value(l, "gtin"), do: l.gtin
  defp serial_value(l, "product"), do: l.product
  defp serial_value(l, "batch"), do: l.batch
  defp serial_value(l, "production_date"), do: date(Map.get(l, :production))
  defp serial_value(l, "expiry"), do: date(l.expiry)
  defp serial_value(l, "human_readable"), do: human_readable(l)
  defp serial_value(l, "shipper_sscc"), do: l.shipper
  defp serial_value(l, "pallet_sscc"), do: l.pallet

  @doc "The CSV header for a rule. Only shipment files carry SSCCs."
  def columns(%{trigger: "shipper_packed", grouping: "together"}),
    do: ~w(shipper_sscc pallet_sscc gtin product batch expiry quantity)

  def columns(%{trigger: "pallet_built", grouping: "together"}),
    do: ~w(pallet_sscc shippers quantity)

  def columns(%{trigger: "stock_received"}),
    do: ~w(serial gtin product batch expiry shipper_sscc quantity)

  def columns(%{trigger: trigger})
      when trigger in ~w(dispatched shipper_packed pallet_built shipment_dispatched),
      do: ~w(serial gtin product batch expiry shipper_sscc pallet_sscc)

  def columns(_rule), do: ~w(serial gtin product batch production_date expiry human_readable)

  @doc "Three made-up rows in the rule's CSV format, for the setup screen."
  def sample_rows(rule, sample) do
    for n <- 1..3 do
      case columns(rule) do
        ["shipper_sscc" | _] ->
          [
            "06164005000000#{1233 + n}",
            "161640050000009876",
            sample.gtin,
            sample.product,
            sample.batch,
            date(sample.expiry),
            24
          ]

        ["pallet_sscc" | _] ->
          ["16164005000000987#{n}", 40, 960]

        cols ->
          line = %{
            serial: "SN#{String.pad_leading("#{4821 + n * 7}", 8, "0")}",
            gtin: sample.gtin,
            product: sample.product,
            batch: sample.batch,
            production: Map.get(sample, :production),
            expiry: sample.expiry,
            shipper: "06164005000000#{1233 + n}",
            pallet: "161640050000009876"
          }

          Enum.map(cols, &serial_value(line, &1))
      end
    end
  end

  defp csv(name, header, rows) do
    body =
      [header | rows]
      |> Enum.map(fn row -> Enum.map(row, &cell/1) end)
      |> NimbleCSV.RFC4180.dump_to_iodata()
      |> IO.iodata_to_binary()

    {name, "text/csv", body}
  end

  defp cell(nil), do: ""
  defp cell(value) when is_binary(value), do: guard_formula(value)
  defp cell(value), do: to_string(value)

  defp guard_formula(<<first, _::binary>> = value) when first in ~c"=+-@\t\r",
    do: "'" <> value

  defp guard_formula(value), do: value

  # GS1 element string, the same order the serials page prints:
  # (01) GTIN, (10) batch, (11) production, (17) expiry, (21) serial.
  defp human_readable(%{serial: serial} = l) when is_binary(serial) and serial != "" do
    [
      {"01", l.gtin && String.pad_leading(l.gtin, 14, "0")},
      {"10", l.batch},
      {"11", ai_date(Map.get(l, :production))},
      {"17", ai_date(l.expiry)},
      {"21", serial}
    ]
    |> Enum.reject(fn {_, v} -> v in [nil, ""] end)
    |> Enum.map_join(fn {ai, v} -> "(#{ai})#{v}" end)
  end

  defp human_readable(_), do: nil

  defp ai_date(nil), do: nil
  defp ai_date(%Date{} = d), do: Calendar.strftime(d, "%y%m%d")

  defp date(nil), do: nil
  defp date(%Date{} = d), do: Date.to_iso8601(d)
end
