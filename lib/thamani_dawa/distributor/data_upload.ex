defmodule ThamaniDawa.Distributor.DataUpload do
  @moduledoc """
  Publishes identifiers a distributor already holds to GS1 Data Upload.

  This is deliberately separate from serial generation: these calls do not
  consume the organization's serialisation balance.
  """

  import Ecto.Query

  alias ThamaniDawa.Batches.{Batch, StockSerial}
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Products.Product
  alias ThamaniDawa.Repo

  @required_headers ~w(gtin batch production_date expiry_date)
  @template_headers ~w(gtin batch production_date expiry_date serial shipper_sscc pallet_sscc
                       from_gln from_company_name from_address from_po_box
                       to_gln to_company_name to_address to_po_box)

  def inventory(organization_id) do
    batches =
      Repo.all(
        from b in Batch,
          join: p in Product,
          on: p.id == b.product_id,
          where: b.organization_id == ^organization_id and b.remaining_quantity > 0,
          order_by: [asc: p.gtin, asc: b.batch_no],
          select: %{
            gtin: p.gtin,
            name: coalesce(p.brand_name, p.generic_name),
            batch_id: b.id,
            batch: b.batch_no,
            production_date: b.manufacture_date,
            expiry_date: b.expiry_date,
            # An inbound SSCC may not yet exist in GS1 Data Upload. Uploading
            # the serials loose is safe; a spreadsheet can name an SSCC that
            # the distributor has already registered there.
            sscc: nil
          }
      )

    serials =
      Repo.all(
        from s in StockSerial,
          join: b in Batch,
          on: b.id == s.batch_id,
          where:
            s.organization_id == ^organization_id and
              s.status in [:in_stock, :reserved] and not is_nil(s.batch_id),
          select: %{batch_id: b.id, serial: s.serial}
      )
      |> Enum.group_by(& &1.batch_id, & &1.serial)

    all_rows = Enum.map(batches, &Map.put(&1, :serials, Map.get(serials, &1.batch_id, [])))

    {rows, incomplete} =
      Enum.split_with(all_rows, fn row ->
        not blank?(row.gtin) and not blank?(row.batch) and not is_nil(row.production_date) and
          not is_nil(row.expiry_date)
      end)

    %{
      rows: rows,
      gtins: rows |> Enum.map(& &1.gtin) |> Enum.reject(&blank?/1) |> Enum.uniq() |> length(),
      batches: length(rows),
      serials: Enum.sum(Enum.map(rows, &length(&1.serials))),
      incomplete: length(incomplete)
    }
  end

  def parse_csv(csv) when is_binary(csv) do
    with [headers | values] <- NimbleCSV.RFC4180.parse_string(csv, skip_headers: false),
         headers = Enum.map(headers, &normalize_header/1),
         [] <- @required_headers -- headers do
      rows =
        values
        |> Enum.with_index(2)
        |> Enum.map(fn {values, number} ->
          row =
            headers
            |> Enum.zip(values)
            |> Map.new(fn {key, value} -> {key, String.trim(value)} end)

          Map.put(row, "row", number)
        end)
        |> Enum.reject(&Enum.all?(@template_headers, fn key -> blank?(&1[key]) end))

      validate_rows(rows)
    else
      [] ->
        {:error, ["The CSV file is empty."]}

      missing when is_list(missing) ->
        {:error, ["Missing columns: #{Enum.join(missing, ", ")}."]}

      _ ->
        {:error, ["The CSV file could not be read."]}
    end
  rescue
    _ -> {:error, ["The CSV file could not be read."]}
  end

  def sync_inventory(organization_id) do
    inventory = inventory(organization_id)
    sync_rows(organization_id, inventory.rows)
  end

  def sync_csv(organization_id, rows), do: sync_rows(organization_id, normalize_csv_rows(rows))

  def template do
    NimbleCSV.RFC4180.dump_to_iodata([
      @template_headers,
      [
        "",
        "",
        "",
        "",
        "",
        "061600000000000012",
        "061600000000000029",
        "0614141000784",
        "Origin Distributor",
        "Nairobi",
        "P.O. Box 1",
        "0614141000456",
        "Destination Facility",
        "Mombasa",
        "P.O. Box 2"
      ],
      [
        "06160000000000",
        "BATCH-001",
        "2026-01-01",
        "2028-01-01",
        "SERIAL-001",
        "061600000000000012",
        "061600000000000029",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        ""
      ]
    ])
  end

  defp sync_rows(organization_id, rows) do
    opts = [api_token: Organizations.gs1_api_key(organization_id), receive_timeout: 120_000]

    with {:ok, accepted, skipped} <- upload_gtins(rows, opts),
         rows =
           Enum.filter(
             rows,
             &(blank?(value(&1, :gtin)) or gtin_key(value(&1, :gtin)) in accepted)
           ),
         {:ok, batch_results} <- upload_batches(rows, opts),
         {:ok, sscc_results} <- upload_ssccs(rows, opts),
         {:ok, serial_results} <- upload_serials(rows, opts) do
      {:ok,
       %{
         gtins: MapSet.size(accepted),
         skipped: skipped,
         batches: batch_results,
         ssccs: sscc_results,
         serials: serial_results
       }}
    end
  end

  defp upload_gtins(rows, opts) do
    gtins =
      rows
      |> Enum.map(fn row ->
        %{"gtin" => value(row, :gtin)}
        |> put_if("name", value(row, :name))
        |> put_if("description", value(row, :name))
      end)
      |> Enum.uniq_by(& &1["gtin"])
      |> Enum.reject(&blank?(&1["gtin"]))

    gtins
    |> Enum.chunk_every(500)
    |> Enum.reduce_while({:ok, MapSet.new(), []}, fn chunk, {:ok, accepted, skipped} ->
      case MemberApi.upload_gtins(chunk, opts) do
        {:ok, body} ->
          {:cont, classify_gtins(chunk, body, accepted, skipped)}

        {:error, {:invalid, %{"gtins" => [_ | _]} = body}} ->
          {:cont, classify_gtins(chunk, body, accepted, skipped)}

        error ->
          {:halt, error}
      end
    end)
  end

  defp classify_gtins(chunk, body, accepted, skipped) do
    results =
      Map.new(List.wrap(body["gtins"]), fn result -> {gtin_key(result["gtin"]), result} end)

    Enum.reduce(chunk, {:ok, accepted, skipped}, fn %{"gtin" => gtin}, {:ok, accepted, skipped} ->
      case results[gtin_key(gtin)] do
        %{"status" => "failed"} = result ->
          if gtin_already_added?(result),
            do: {:ok, MapSet.put(accepted, gtin_key(gtin)), skipped},
            else:
              {:ok, accepted,
               skipped ++ [%{"gtin" => gtin, "message" => result["message"] || result["reason"]}]}

        _created_or_unlisted ->
          {:ok, MapSet.put(accepted, gtin_key(gtin)), skipped}
      end
    end)
  end

  defp gtin_already_added?(result),
    do: String.contains?(String.downcase(to_string(result["message"])), "already been added")

  defp gtin_key(gtin) when is_binary(gtin),
    do: gtin |> String.trim() |> String.pad_leading(14, "0")

  defp gtin_key(gtin), do: gtin

  defp upload_batches(rows, opts) do
    rows
    |> Enum.reject(&blank?(value(&1, :gtin)))
    |> Enum.group_by(&value(&1, :gtin))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.reduce_while({:ok, []}, fn {gtin, rows}, {:ok, results} ->
      batches =
        rows
        |> Enum.map(fn row ->
          %{
            "batch" => value(row, :batch),
            "production_date" => date_string(value(row, :production_date)),
            "expiry_date" => date_string(value(row, :expiry_date))
          }
        end)
        |> Enum.uniq_by(&String.upcase(&1["batch"] || ""))

      case call_chunks(Enum.chunk_every(batches, 10_000), fn chunk ->
             MemberApi.upload_batches(gtin, chunk, opts)
           end) do
        {:ok, uploaded} -> {:cont, {:ok, results ++ uploaded}}
        error -> {:halt, error}
      end
    end)
  end

  defp upload_serials(rows, opts) do
    rows
    |> Enum.flat_map(fn row ->
      Enum.map(List.wrap(value(row, :serials)), fn serial ->
        {value(row, :gtin), value(row, :batch), value(row, :sscc), serial}
      end)
    end)
    |> Enum.reject(fn {_gtin, _batch, _sscc, serial} -> blank?(serial) end)
    |> Enum.group_by(fn {gtin, batch, sscc, _serial} -> {gtin, batch, sscc} end, &elem(&1, 3))
    |> Enum.reduce_while({:ok, []}, fn {{gtin, batch, sscc}, serials}, {:ok, results} ->
      case call_chunks(Enum.chunk_every(Enum.uniq(serials), 10_000), fn chunk ->
             MemberApi.upload_serials(gtin, batch, chunk, blank_to_nil(sscc), opts)
           end) do
        {:ok, uploaded} -> {:cont, {:ok, results ++ uploaded}}
        error -> {:halt, error}
      end
    end)
  end

  defp upload_ssccs(rows, opts) do
    rows
    |> Enum.reject(&blank?(value(&1, :shipper_sscc)))
    |> Enum.group_by(&value(&1, :shipper_sscc))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.reject(fn {_sscc, shipper_rows} -> sscc_gtins(shipper_rows) == [] end)
    |> Enum.reduce_while({:ok, []}, fn {shipper_sscc, shipper_rows}, {:ok, results} ->
      first = Enum.find(shipper_rows, &complete_parties?/1) || List.first(shipper_rows)

      payload =
        %{
          "sscc" => shipper_sscc,
          "from" => party(first, :from),
          "to" => party(first, :to),
          "gtins" => sscc_gtins(shipper_rows)
        }
        |> put_if("pallet_sscc", value(first, :pallet_sscc))

      case MemberApi.upload_sscc(payload, opts) do
        {:ok, result} ->
          {:cont, {:ok, results ++ [result]}}

        {:error, {:invalid, body}} ->
          if already_uploaded?(body),
            do: {:cont, {:ok, results ++ [Map.put(body, "already_uploaded", true)]}},
            else: {:halt, {:error, {:invalid, body}}}

        error ->
          {:halt, error}
      end
    end)
  end

  defp sscc_gtins(rows) do
    rows
    |> Enum.reject(&blank?(value(&1, :gtin)))
    |> Enum.group_by(&value(&1, :gtin))
    |> Enum.map(fn {gtin, gtin_rows} ->
      batches =
        gtin_rows
        |> Enum.map(fn row ->
          %{
            "batch" => value(row, :batch),
            "production_date" => date_string(value(row, :production_date)),
            "expiry_date" => date_string(value(row, :expiry_date))
          }
        end)
        |> Enum.uniq_by(&String.upcase(&1["batch"] || ""))

      %{"gtin" => gtin, "batches" => batches}
    end)
  end

  defp party(row, side) do
    %{
      "gln" => value(row, String.to_existing_atom("#{side}_gln")),
      "company_name" => value(row, String.to_existing_atom("#{side}_company_name")),
      "address" => value(row, String.to_existing_atom("#{side}_address")),
      "po_box" => value(row, String.to_existing_atom("#{side}_po_box"))
    }
  end

  defp call_chunks(chunks, fun) do
    Enum.reduce_while(chunks, {:ok, []}, fn chunk, {:ok, results} ->
      case fun.(chunk) do
        {:ok, result} ->
          {:cont, {:ok, results ++ [result]}}

        {:error, {:invalid, body}} ->
          if already_uploaded?(body),
            do: {:cont, {:ok, results ++ [Map.put(body, "already_uploaded", true)]}},
            else: {:halt, {:error, {:invalid, body}}}

        error ->
          {:halt, error}
      end
    end)
  end

  @doc false
  def already_uploaded?(%{"gtins" => [_ | _] = rows}),
    do:
      Enum.all?(rows, fn row ->
        row["reason"] == "exists" and
          String.contains?(String.downcase(to_string(row["message"])), "already been added")
      end)

  def already_uploaded?(%{"errors" => [_ | _] = errors}),
    do:
      Enum.all?(errors, fn error ->
        message = String.downcase(to_string(error))

        String.contains?(message, "already been added") or
          String.contains?(message, "already been used")
      end)

  def already_uploaded?(_body), do: false

  defp normalize_csv_rows(rows) do
    Enum.map(rows, fn row ->
      %{
        gtin: row["gtin"],
        name: nil,
        batch: row["batch"],
        production_date: row["production_date"],
        expiry_date: row["expiry_date"],
        sscc: row["shipper_sscc"],
        shipper_sscc: row["shipper_sscc"],
        pallet_sscc: row["pallet_sscc"],
        from_gln: row["from_gln"],
        from_company_name: row["from_company_name"],
        from_address: row["from_address"],
        from_po_box: row["from_po_box"],
        to_gln: row["to_gln"],
        to_company_name: row["to_company_name"],
        to_address: row["to_address"],
        to_po_box: row["to_po_box"],
        serials: if(blank?(row["serial"]), do: [], else: [row["serial"]])
      }
    end)
  end

  defp validate_rows([]), do: {:error, ["The CSV file has no data rows."]}

  defp validate_rows(rows) do
    declared_ssccs =
      rows
      |> Enum.filter(&(not blank?(&1["shipper_sscc"]) and complete_parties?(&1)))
      |> MapSet.new(& &1["shipper_sscc"])

    errors =
      Enum.flat_map(rows, fn row ->
        prefix = "Row #{row["row"]}: "

        row
        |> validate_product_line(prefix)
        |> validate_serial(row, prefix)
        |> validate_sscc(row, prefix, declared_ssccs)
      end)

    if errors == [], do: {:ok, rows}, else: {:error, Enum.take(errors, 25)}
  end

  defp required(errors, row, key, prefix),
    do: if(blank?(row[key]), do: errors ++ [prefix <> "#{key} is required."], else: errors)

  defp validate_product_line(row, prefix) do
    product_values = Enum.map(~w(gtin batch production_date expiry_date serial), &row[&1])

    if Enum.all?(product_values, &blank?/1) and not blank?(row["shipper_sscc"]) do
      []
    else
      []
      |> required(row, "gtin", prefix)
      |> required(row, "batch", prefix)
      |> required(row, "production_date", prefix)
      |> required(row, "expiry_date", prefix)
      |> validate_date(row, "production_date", prefix)
      |> validate_date(row, "expiry_date", prefix)
    end
  end

  defp validate_date(errors, row, key, prefix) do
    case Date.from_iso8601(row[key] || "") do
      {:ok, _date} -> errors
      _ -> errors ++ [prefix <> "#{key} must use YYYY-MM-DD."]
    end
  end

  defp validate_serial(errors, row, prefix) do
    serial = row["serial"]

    if blank?(serial) or Regex.match?(~r/\A[A-Za-z0-9\-\/.]{1,20}\z/, serial),
      do: errors,
      else: errors ++ [prefix <> "serial must be 1–20 letters, numbers, dashes, slashes or dots."]
  end

  defp validate_sscc(errors, row, prefix, declared_ssccs) do
    shipper = row["shipper_sscc"]

    cond do
      blank?(shipper) ->
        errors

      not valid_sscc?(shipper) ->
        errors ++ [prefix <> "shipper_sscc must be a valid 18-digit SSCC."]

      not MapSet.member?(declared_ssccs, shipper) ->
        errors ++
          [
            prefix <>
              "shipper_sscc needs one container row with complete from and to details (GLN, company name, address and P.O. Box)."
          ]

      not blank?(row["pallet_sscc"]) and not valid_sscc?(row["pallet_sscc"]) ->
        errors ++ [prefix <> "pallet_sscc must be a valid 18-digit SSCC."]

      true ->
        errors
    end
  end

  defp valid_sscc?(value) do
    Regex.match?(~r/\A\d{18}\z/, value) and
      String.last(value) ==
        value
        |> String.slice(0, 17)
        |> ThamaniDawa.GS1.Sscc.mod10_check_digit()
        |> Integer.to_string()
  end

  defp complete_parties?(row) do
    Enum.all?(
      ~w(from_gln from_company_name from_address from_po_box to_gln to_company_name to_address to_po_box),
      fn key ->
        not blank?(value(row, key))
      end
    )
  end

  defp normalize_header(value),
    do: value |> String.trim() |> String.downcase() |> String.replace(~r/[\s-]+/, "_")

  defp value(row, key) when is_binary(key),
    do: Map.get(row, key) || Map.get(row, String.to_existing_atom(key))

  defp value(row, key), do: Map.get(row, key) || Map.get(row, Atom.to_string(key))
  defp date_string(%Date{} = date), do: Date.to_iso8601(date)
  defp date_string(value), do: value
  defp put_if(map, _key, value) when value in [nil, ""], do: map
  defp put_if(map, key, value), do: Map.put(map, key, value)
  defp blank?(value), do: is_nil(value) or (is_binary(value) and String.trim(value) == "")
  defp blank_to_nil(value), do: if(blank?(value), do: nil, else: value)
end
