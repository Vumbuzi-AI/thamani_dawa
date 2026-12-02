defmodule ThamaniDawa.Partners.ManifestCSV do
  alias ThamaniDawa.{GS1Decoder, Gtin}

  @headers ~w(external_order_id external_shipment_id external_parcel_id ship_from_gln destination_gln sscc scan gtin serial)
  @required @headers -- ~w(sscc scan gtin serial)
  @max_rows 10_000

  def decode(<<239, 187, 191, csv::binary>>), do: decode(csv)

  def decode(csv) when is_binary(csv) do
    with true <- String.valid?(csv),
         [headers | rows] <- NimbleCSV.RFC4180.parse_string(csv, skip_headers: false),
         true <- valid_headers?(headers),
         :ok <- bounded_rows(rows) do
      {:ok, entries(Enum.with_index(rows, 2), headers)}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, {:validation, "csv", "Use valid UTF-8 and the Distributor manifest headers."}}
    end
  rescue
    NimbleCSV.ParseError -> {:error, {:validation, "csv", "The CSV has invalid quoting."}}
  end

  def result_csv(results) do
    header = ~w(row external_order_id external_shipment_id state parcels error)

    rows =
      Enum.map(results, fn result ->
        Enum.map(header, fn field ->
          result |> Map.get(field) |> cell()
        end)
      end)

    NimbleCSV.RFC4180.dump_to_iodata([header | rows])
  end

  defp valid_headers?(headers) do
    length(headers) == length(Enum.uniq(headers)) and @required -- headers == [] and
      headers -- @headers == [] and
      ("scan" in headers or Enum.all?(~w(gtin serial), &(&1 in headers)))
  end

  defp bounded_rows([]),
    do: {:error, {:validation, "csv", "The CSV must include at least one item row."}}

  defp bounded_rows(rows) when length(rows) > @max_rows, do: {:error, :too_large}
  defp bounded_rows(_rows), do: :ok

  defp entries(rows, headers) do
    rows =
      Enum.map(rows, fn {cells, index} ->
        row = Map.new(Enum.zip(headers, cells))
        {index, row, length(cells) == length(headers)}
      end)

    by_order =
      Enum.group_by(rows, fn {_index, row, _valid} ->
        {row["external_order_id"], row["ship_from_gln"], row["destination_gln"]}
      end)

    rows
    |> Enum.group_by(fn {index, row, _valid} ->
      if row["external_shipment_id"] in [nil, ""],
        do: {nil, index},
        else: {row["ship_from_gln"], row["external_shipment_id"]}
    end)
    |> Map.values()
    |> Enum.sort_by(fn [{index, _row, _valid} | _rest] -> index end)
    |> Enum.map(&entry(&1, by_order))
  end

  defp entry([{index, first, _valid} | _rest] = rows, by_order) do
    order_key = {first["external_order_id"], first["ship_from_gln"], first["destination_gln"]}
    lines = by_order |> Map.fetch!(order_key) |> line_quantities()
    {parcels, parcel_errors} = parcels(rows)

    errors =
      Enum.flat_map(rows, fn {number, row, valid} ->
        key = {row["external_order_id"], row["ship_from_gln"], row["destination_gln"]}

        cond do
          not valid ->
            [row_error(number, "Column count does not match the header.")]

          key != order_key ->
            [row_error(number, "All shipment rows must use the same order and GLNs.")]

          Enum.any?(@required, &(row[&1] in [nil, ""])) ->
            [row_error(number, "A required reference or GLN is blank.")]

          is_nil(item(row)) ->
            [row_error(number, "Provide one valid GS1 scan or a GTIN and serial.")]

          true ->
            []
        end
      end)

    %{
      "row" => index,
      "errors" => errors ++ parcel_errors,
      "order" => %{
        "external_order_id" => first["external_order_id"],
        "ship_from_gln" => first["ship_from_gln"],
        "destination_gln" => first["destination_gln"],
        "lines" => lines
      },
      "shipment" => %{
        "external_shipment_id" => first["external_shipment_id"],
        "parcels" => parcels
      }
    }
  end

  defp line_quantities(rows) do
    rows
    |> Enum.map(fn {_number, row, _valid} -> gtin(row) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.map(fn {gtin, quantity} -> %{"gtin" => gtin, "quantity" => quantity} end)
  end

  defp parcels(rows) do
    rows
    |> Enum.group_by(fn {_number, row, _valid} -> row["external_parcel_id"] end)
    |> Enum.sort_by(fn {_key, [{number, _row, _valid} | _rest]} -> number end)
    |> Enum.map_reduce([], fn {reference, [{number, _row, _valid} | _rest] = group}, errors ->
      ssccs =
        group
        |> Enum.map(fn {_number, row, _valid} -> nonempty(row["sscc"]) end)
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq()

      errors =
        if length(ssccs) > 1,
          do: errors ++ [row_error(number, "A parcel has more than one SSCC.")],
          else: errors

      items = Enum.map(group, fn {_number, row, _valid} -> item(row) end)

      {%{"external_parcel_id" => reference, "sscc" => List.first(ssccs), "items" => items},
       errors}
    end)
  end

  defp item(row) do
    case {nonempty(row["scan"]), gtin(row), nonempty(row["serial"])} do
      {nil, gtin, serial} when is_binary(gtin) and is_binary(serial) ->
        %{"gtin" => gtin, "serial" => serial}

      {scan, gtin, _serial} when is_binary(scan) and is_binary(gtin) ->
        case GS1Decoder.parse(scan) do
          {:ok, %{serial: serial}} when is_binary(serial) and serial != "" -> %{"scan" => scan}
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp gtin(row) do
    value =
      case nonempty(row["scan"]) do
        nil ->
          row["gtin"]

        scan ->
          case GS1Decoder.parse(scan) do
            {:ok, %{gtin: gtin}} -> gtin
            _ -> nil
          end
      end

    case Gtin.normalize(value) do
      {:ok, gtin} -> gtin
      {:error, _reason} -> nil
    end
  end

  defp nonempty(value) when value in [nil, ""], do: nil
  defp nonempty(value), do: value

  defp row_error(row, message), do: %{"row" => row, "message" => message}

  defp cell(nil), do: ""
  defp cell(value) when is_list(value) or is_map(value), do: Jason.encode!(value)
  defp cell(value) when is_integer(value), do: Integer.to_string(value)

  defp cell(value) when is_binary(value) do
    if Regex.match?(~r/\A(?:[\t\r\n]|\s*[=+@-])/, value), do: "'" <> value, else: value
  end
end
