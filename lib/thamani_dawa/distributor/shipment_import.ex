defmodule ThamaniDawa.Distributor.ShipmentImport do
  @moduledoc """
  Bulk-creates draft distributor shipments from CSV or XLSX files.

  One row per pick line. Rows sharing an `order_number` become one
  shipment; its shipment columns (origin, destination) come from the first
  row that fills them, so later rows of the same order may leave them blank.

  The destination is either `destination_gln` or an address
  (`destination_company`, `destination_address`, `destination_city`, plus
  optional country/contact). `origin_gln` is optional and falls back to the
  importer's current site. Pick columns (`pick_gtin`, `pick_batch`,
  `pick_quantity`, `pick_shipper_number`) are optional: a row with no
  `pick_gtin` adds no pick line. Pick lines must be in stock at the origin
  site; a blank `pick_batch` is split across batches first-expiry-first-out
  when the shipment is created.

  In the `:simple` format only the shipment columns are read: one row per
  shipment, no pick lines (pick columns, if present, are ignored).

  `preview/3` validates every order without touching the database's GLN
  resolution; `import/5` creates each valid order as its own draft, skipping
  and reporting the ones that fail.
  """

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Shipment
  alias ThamaniDawa.Distributor.Xlsx

  NimbleCSV.define(__MODULE__.Parser, separator: ",", escape: "\"")

  @shipment_columns ~w(order_number origin_gln destination_gln destination_company
                       destination_address destination_city destination_country
                       destination_contact_name destination_contact_phone)
  @pick_columns ~w(pick_gtin pick_batch pick_quantity pick_shipper_number)
  @columns @shipment_columns ++ @pick_columns

  @max_rows 5_000

  @gs1_invoice_columns %{
    "nofacl" => "order_number",
    "nomcli" => "destination_company",
    "ruecli" => "destination_address",
    "vilcli" => "destination_city",
    "ntelc1" => "destination_contact_phone"
  }

  def columns, do: @columns

  @doc "Columns for the given format: `:full` (with pick lines) or `:simple` (shipment only)."
  def columns(:full), do: @columns
  def columns(:simple), do: @shipment_columns

  @doc "A CSV template for the given format (`:full`, the default, or `:simple`)."
  def template(format \\ :full)

  def template(:simple) do
    rows = [
      @shipment_columns,
      ["PO-1001", "", "6164000000017", "", "", "", "", "", ""],
      [
        "PO-1002",
        "",
        "",
        "Mwangaza Pharmacy",
        "Moi Avenue, Shop 4",
        "Nairobi",
        "KE",
        "Jane Wanjiku",
        "+254700000000"
      ]
    ]

    rows |> __MODULE__.Parser.dump_to_iodata() |> IO.iodata_to_binary()
  end

  def template(:full) do
    rows = [
      @columns,
      [
        "PO-1001",
        "",
        "6164000000017",
        "",
        "",
        "",
        "",
        "",
        "",
        "06161234567890",
        "LOT-A",
        "50",
        "1"
      ],
      ["PO-1001", "", "", "", "", "", "", "", "", "06161234567890", "LOT-B", "30", "2"],
      ["PO-1001", "", "", "", "", "", "", "", "", "06169876543210", "", "20", ""],
      [
        "PO-1002",
        "",
        "",
        "Mwangaza Pharmacy",
        "Moi Avenue, Shop 4",
        "Nairobi",
        "KE",
        "Jane Wanjiku",
        "+254700000000",
        "06161234567890",
        "",
        "10",
        ""
      ],
      ["PO-1003", "", "6164000000024", "", "", "", "", "", "", "", "", "", ""]
    ]

    rows |> __MODULE__.Parser.dump_to_iodata() |> IO.iodata_to_binary()
  end

  @doc """
  Parses and groups a CSV into orders. Returns `{:ok, orders}` or
  `{:error, :empty_file | :malformed_csv | :missing_order_number_column | :too_many_rows}`.

  Each order: `%{order_number, rows, attrs, errors}` where `rows` are the
  1-based line numbers in the file (header is line 1), `attrs` are form
  params for `Distributor.create_shipment/5`, and `errors` is a list of
  messages (empty means it can be imported).
  """
  def preview(content, default_origin_gln, format \\ :full)
      when is_binary(content) and format in [:full, :simple] do
    with {:ok, [header | rows]} <- parse_csv(content),
         {:ok, header, rows} <- normalize_rows(header, rows),
         {:ok, index} <- header_index(header) do
      preview_rows(rows, index, default_origin_gln, format)
    end
  end

  @doc "Parses an XLSX workbook using the standard or GS1 invoice sample headings."
  def preview_xlsx(content, default_origin_gln, format \\ :simple)
      when is_binary(content) and format in [:full, :simple] do
    with {:ok, [header | rows]} <- Xlsx.rows(content),
         {:ok, header, rows} <- normalize_rows(header, rows),
         {:ok, index} <- header_index(header) do
      preview_rows(rows, index, default_origin_gln, format)
    else
      {:ok, []} -> {:error, :empty_file}
      error -> error
    end
  end

  defp preview_rows(rows, index, default_origin_gln, format) do
    rows =
      rows
      |> Enum.with_index(2)
      |> Enum.reject(fn {row, _line} -> Enum.all?(row, &(String.trim(&1) == "")) end)

    cond do
      rows == [] -> {:error, :empty_file}
      length(rows) > @max_rows -> {:error, :too_many_rows}
      true -> {:ok, build_orders(rows, index, default_origin_gln, columns(format))}
    end
  end

  defp parse_csv(content) do
    content = String.replace_prefix(content, "﻿", "")

    case __MODULE__.Parser.parse_string(content, skip_headers: false) do
      [] -> {:error, :empty_file}
      [_header] -> {:error, :empty_file}
      rows -> {:ok, rows}
    end
  rescue
    NimbleCSV.ParseError -> {:error, :malformed_csv}
  end

  defp normalize_rows(header, rows) do
    normalized_header = Enum.map(header, &normalize_heading/1)

    if "nofacl" in normalized_header do
      mapped_header = Enum.map(normalized_header, &Map.get(@gs1_invoice_columns, &1, &1))

      rows =
        Enum.reject(rows, fn row ->
          cell_by_heading(row, normalized_header, "breaklvl") == "0" and
            blank_destination?(row, normalized_header)
        end)

      {:ok, mapped_header, rows}
    else
      {:ok, header, rows}
    end
  end

  defp normalize_heading(value) do
    value
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
    |> String.trim("_")
  end

  defp cell_by_heading(row, headings, heading) do
    case Enum.find_index(headings, &(&1 == heading)) do
      nil -> nil
      index -> row |> Enum.at(index, "") |> String.trim()
    end
  end

  defp blank_destination?(row, headings) do
    Enum.all?(~w(nomcli ruecli vilcli ntelc1), fn heading ->
      cell_by_heading(row, headings, heading) in [nil, ""]
    end)
  end

  defp header_index(header) do
    index =
      header
      |> Enum.map(&normalize_heading/1)
      |> Enum.with_index()
      |> Map.new()

    if Map.has_key?(index, "order_number"),
      do: {:ok, index},
      else: {:error, :missing_order_number_column}
  end

  defp build_orders(rows, index, default_origin_gln, columns) do
    {orders, order_numbers} =
      Enum.reduce(rows, {%{}, []}, fn {row, line}, {orders, keys} ->
        values = Map.new(columns, &{&1, cell(row, index, &1)})
        key = values["order_number"] || "(row #{line})"

        case orders do
          %{^key => _} -> {Map.update!(orders, key, &[{line, values} | &1]), keys}
          _ -> {Map.put(orders, key, [{line, values}]), [key | keys]}
        end
      end)

    order_numbers
    |> Enum.reverse()
    |> Enum.map(fn key ->
      build_order(key, Enum.reverse(orders[key]), default_origin_gln)
    end)
  end

  defp build_order(key, rows, default_origin_gln) do
    lines = Enum.map(rows, &elem(&1, 0))

    shipment_attrs =
      Map.new(@shipment_columns, fn column ->
        {column, Enum.find_value(rows, fn {_line, values} -> values[column] end)}
      end)

    shipment_attrs =
      if shipment_attrs["origin_gln"],
        do: shipment_attrs,
        else: Map.put(shipment_attrs, "origin_gln", default_origin_gln)

    shipment_attrs =
      if shipment_attrs["destination_gln"],
        do: shipment_attrs,
        else:
          Map.update(shipment_attrs, "destination_country", "KE", fn country ->
            country || "KE"
          end)

    pick_list =
      rows
      |> Enum.filter(fn {_line, values} -> values["pick_gtin"] end)
      |> Enum.with_index()
      |> Map.new(fn {{_line, values}, i} ->
        {Integer.to_string(i),
         %{
           "gtin" => values["pick_gtin"],
           "batch" => values["pick_batch"],
           "quantity" => values["pick_quantity"],
           "shipper_number" => values["pick_shipper_number"]
         }}
      end)

    attrs = Map.put(shipment_attrs, "pick_list", pick_list)

    %{
      order_number: shipment_attrs["order_number"] || key,
      rows: lines,
      attrs: attrs,
      destination: destination_label(shipment_attrs),
      pick_count: map_size(pick_list),
      errors: order_errors(attrs, rows)
    }
  end

  defp order_errors(attrs, rows) do
    conflicts =
      for column <- @shipment_columns,
          values = rows |> Enum.map(fn {_l, v} -> v[column] end) |> Enum.reject(&is_nil/1),
          length(Enum.uniq(values)) > 1,
          do: "#{column} differs between rows of this order"

    pick_without_gtin =
      for {line, values} <- rows,
          is_nil(values["pick_gtin"]),
          values["pick_quantity"] || values["pick_batch"] || values["pick_shipper_number"],
          do: "Row #{line}: pick_gtin is required when other pick columns are filled"

    changeset_errors =
      %Shipment{}
      |> Distributor.change_shipment(attrs)
      |> changeset_messages()

    conflicts ++ pick_without_gtin ++ changeset_errors
  end

  @doc "Turns a changeset into readable `field: message` strings, including pick lines."
  def changeset_messages(%Ecto.Changeset{} = changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
    |> Enum.flat_map(fn
      {:pick_list, lines} ->
        lines
        |> Enum.with_index(1)
        |> Enum.flat_map(fn {errors, n} ->
          Enum.flat_map(errors, fn {field, messages} ->
            Enum.map(messages, &"Pick line #{n} #{field}: #{&1}")
          end)
        end)

      {field, messages} ->
        Enum.map(messages, &"#{field}: #{&1}")
    end)
  end

  @doc """
  Creates each valid order as a draft shipment. Returns
  `%{created: [shipment], failed: [%{order_number, errors}]}`; orders with
  preview errors are reported as failed without being attempted.
  """
  def import(scope, organization_id, user, orders, participant_tier \\ "distributor") do
    Enum.reduce(orders, %{created: [], failed: []}, fn
      %{errors: [_ | _]} = order, acc ->
        %{acc | failed: acc.failed ++ [%{order_number: order.order_number, errors: order.errors}]}

      order, acc ->
        case Distributor.create_shipment(
               scope,
               organization_id,
               user,
               order.attrs,
               participant_tier
             ) do
          {:ok, shipment} ->
            %{acc | created: acc.created ++ [shipment]}

          {:error, %Ecto.Changeset{} = changeset} ->
            failure = %{order_number: order.order_number, errors: changeset_messages(changeset)}
            %{acc | failed: acc.failed ++ [failure]}

          {:error, reason} ->
            failure = %{order_number: order.order_number, errors: [humanize(reason)]}
            %{acc | failed: acc.failed ++ [failure]}
        end
    end)
  end

  defp humanize(:forbidden), do: "You don't have permission to create shipments."
  defp humanize(reason), do: "Could not be created (#{inspect(reason)})."

  defp destination_label(%{"destination_gln" => gln}) when is_binary(gln), do: "GLN #{gln}"

  defp destination_label(attrs) do
    [attrs["destination_company"], attrs["destination_city"]]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(", ")
    |> case do
      "" -> "—"
      label -> label
    end
  end

  defp cell(row, index, column) do
    with i when is_integer(i) <- Map.get(index, column),
         value when is_binary(value) <- Enum.at(row, i),
         trimmed when trimmed != "" <- String.trim(value) do
      trimmed
    else
      _ -> nil
    end
  end
end
