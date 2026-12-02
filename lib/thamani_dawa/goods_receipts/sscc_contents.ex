defmodule ThamaniDawa.GoodsReceipts.SsccContents do
  @moduledoc """
  Resolves a scanned pallet or shipper SSCC into what it holds, for receiving.

  SSCCs packed on this platform (a manufacturer's pallet or shipper, or a
  distributor's own approved shipper) are read from the local tables, which
  keep the full pallet → shippers → serials tree. Any other SSCC is read
  from GS1 Kenya's `get_sscc_contents`, which today returns product → batch
  → serials with no shipper level, so it resolves to one unit holding lines.

  The result is a map:

      %{
        sscc: "...",
        kind: :pallet | :case | :unit,
        source: :platform | :gs1,
        origin: %{gln: ..., company: ..., address: ...} | nil,
        cases: [%{sscc: "...", lines: [line]}],
        lines: [line]
      }

  `lines` are held directly by the scanned unit; `cases` are its shippers.
  Each line is `%{gtin:, product_name:, batch_no:, production_date:,
  expiry_date:, serials: [...]}`.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Distributor.Shipper
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Gtin
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.Manufacturing.Product, as: ManufacturedProduct
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Repo

  def resolve(sscc, opts \\ []) when is_binary(sscc) do
    sscc = String.trim(sscc)

    if Sscc.valid?(sscc) do
      case platform_contents(sscc) do
        nil -> gs1_contents(sscc, opts)
        contents -> {:ok, contents}
      end
    else
      {:error, :invalid}
    end
  end

  def unit_count(%{cases: cases, lines: lines}) do
    Enum.sum(Enum.map(lines, &length(&1.serials))) +
      Enum.sum(Enum.map(cases, fn c -> Enum.sum(Enum.map(c.lines, &length(&1.serials))) end))
  end

  def all_lines(%{cases: cases, lines: lines}) do
    lines ++ Enum.flat_map(cases, & &1.lines)
  end

  defp platform_contents(sscc) do
    manufacturer_pallet(sscc) || manufacturer_shipper(sscc) || distributor_shipper(sscc)
  end

  defp manufacturer_pallet(sscc) do
    case Repo.one(from p in Pallet, where: p.code == ^sscc, limit: 1) do
      nil ->
        nil

      pallet ->
        shippers =
          Repo.all(
            from s in ShipperSscc,
              where: s.manufacturer_pallet_id == ^pallet.id,
              order_by: [asc: s.shipper_index, asc: s.id]
          )

        cases =
          shippers
          |> Enum.map(&%{sscc: &1.code, lines: manufacturer_shipper_lines(&1)})
          |> Enum.reject(&(&1.lines == []))

        if cases == [] do
          nil
        else
          %{
            sscc: sscc,
            kind: :pallet,
            source: :platform,
            origin: origin(pallet.from_gln, pallet.from_company_name, pallet.from_address),
            cases: cases,
            lines: []
          }
        end
    end
  end

  defp manufacturer_shipper(sscc) do
    case Repo.one(from s in ShipperSscc, where: s.code == ^sscc, limit: 1) do
      nil ->
        nil

      shipper ->
        case manufacturer_shipper_lines(shipper) do
          [] ->
            nil

          lines ->
            %{
              sscc: sscc,
              kind: :case,
              source: :platform,
              origin: origin(shipper.from_gln, shipper.from_company_name, shipper.from_address),
              cases: [],
              lines: lines
            }
        end
    end
  end

  defp manufacturer_shipper_lines(%ShipperSscc{packed_serials: serials} = shipper)
       when is_list(serials) and serials != [] do
    case Gtin.normalize(shipper.gtin) do
      {:ok, gtin} ->
        [
          %{
            gtin: gtin,
            product_name: manufactured_name(shipper.organization_id, gtin),
            batch_no: shipper.batch,
            production_date: shipper.production_date,
            expiry_date: shipper.expiry_date,
            serials: Enum.uniq(serials)
          }
        ]

      _ ->
        []
    end
  end

  defp manufacturer_shipper_lines(_shipper), do: []

  defp manufactured_name(organization_id, gtin) do
    Repo.one(
      from p in ManufacturedProduct,
        where: p.organization_id == ^organization_id and p.gtin == ^gtin,
        select: p.name,
        limit: 1
    )
  end

  defp distributor_shipper(sscc) do
    query =
      from s in Shipper,
        join: sh in assoc(s, :shipment),
        where: s.sscc == ^sscc and sh.status == "approved",
        preload: [:items, shipment: sh],
        limit: 1

    case Repo.one(query) do
      nil ->
        nil

      shipper ->
        case distributor_lines(shipper.items) do
          [] ->
            nil

          lines ->
            shipment = shipper.shipment

            %{
              sscc: sscc,
              kind: :case,
              source: :platform,
              origin:
                origin(shipment.origin_gln, shipment.origin_company, shipment.origin_address),
              cases: [],
              lines: lines
            }
        end
    end
  end

  defp distributor_lines(items) do
    items
    |> Enum.group_by(&{&1.gtin, &1.batch})
    |> Enum.sort_by(fn {key, _} -> key end)
    |> Enum.map(fn {{gtin, batch}, group} ->
      first = hd(group)

      %{
        gtin: gtin,
        product_name: first.product_name,
        batch_no: batch,
        production_date: first.production_date,
        expiry_date: first.expiry_date,
        serials: group |> Enum.map(& &1.serial) |> Enum.uniq()
      }
    end)
  end

  defp gs1_contents(sscc, opts) do
    case MemberApi.sscc_contents(sscc, opts) do
      {:ok, body} ->
        case gs1_lines(body) do
          [] ->
            {:error, :not_found}

          lines ->
            {:ok, %{sscc: sscc, kind: :unit, source: :gs1, origin: nil, cases: [], lines: lines}}
        end

      {:error, :not_found} ->
        {:error, :not_found}

      {:error, _reason} ->
        {:error, :unavailable}
    end
  end

  defp gs1_lines(body) when is_map(body) do
    body
    |> Map.get("products", [])
    |> List.wrap()
    |> Enum.flat_map(&gs1_product_lines/1)
  end

  defp gs1_lines(_body), do: []

  defp gs1_product_lines(%{"gtin" => raw_gtin} = product) do
    case Gtin.normalize(to_string(raw_gtin)) do
      {:ok, gtin} ->
        product
        |> Map.get("batches", [])
        |> List.wrap()
        |> Enum.map(&gs1_batch_line(&1, gtin, product["name"]))
        |> Enum.reject(&(&1.serials == []))

      _ ->
        []
    end
  end

  defp gs1_product_lines(_product), do: []

  defp gs1_batch_line(batch, gtin, name) do
    %{
      gtin: gtin,
      product_name: name,
      batch_no: batch["batch"],
      production_date: parse_date(batch["production_date"]),
      expiry_date: parse_date(batch["expiry_date"]),
      serials:
        batch
        |> Map.get("serials", [])
        |> List.wrap()
        |> Enum.map(&serial_value/1)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()
    }
  end

  defp serial_value(%{"serial" => value}) when is_binary(value) and value != "", do: value
  defp serial_value(value) when is_binary(value) and value != "", do: value
  defp serial_value(_value), do: nil

  defp parse_date(%Date{} = date), do: date

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(String.slice(value, 0, 10)) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_date(_value), do: nil

  defp origin(gln, company, address) do
    if Enum.all?([gln, company], &blank?/1),
      do: nil,
      else: %{gln: gln, company: company, address: address}
  end

  defp blank?(value), do: is_nil(value) or (is_binary(value) and String.trim(value) == "")
end
