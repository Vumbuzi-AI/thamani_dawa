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

  @headers ~w(gtin batch production_date expiry_date serial sscc)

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
         [] <- @headers -- headers do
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
        |> Enum.reject(&Enum.all?(@headers, fn key -> blank?(&1[key]) end))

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
      @headers,
      ["06160000000000", "BATCH-001", "2026-01-01", "2028-01-01", "SERIAL-001", ""]
    ])
  end

  defp sync_rows(organization_id, rows) do
    opts = [api_token: Organizations.gs1_api_key(organization_id), receive_timeout: 120_000]

    with {:ok, gtins_result} <- upload_gtins(rows, opts),
         {:ok, batch_results} <- upload_batches(rows, opts),
         {:ok, serial_results} <- upload_serials(rows, opts) do
      {:ok, %{gtins: gtins_result, batches: batch_results, serials: serial_results}}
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
    |> call_chunks(fn chunk -> MemberApi.upload_gtins(chunk, opts) end)
  end

  defp upload_batches(rows, opts) do
    rows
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

  defp already_uploaded?(%{"gtins" => [_ | _] = rows}),
    do: Enum.all?(rows, &(&1["reason"] == "exists"))

  defp already_uploaded?(%{"errors" => [_ | _] = errors}),
    do:
      Enum.all?(errors, fn error ->
        message = String.downcase(to_string(error))

        String.contains?(message, "already been added") or
          String.contains?(message, "already been used")
      end)

  defp already_uploaded?(_body), do: false

  defp normalize_csv_rows(rows) do
    Enum.map(rows, fn row ->
      %{
        gtin: row["gtin"],
        name: nil,
        batch: row["batch"],
        production_date: row["production_date"],
        expiry_date: row["expiry_date"],
        sscc: row["sscc"],
        serials: if(blank?(row["serial"]), do: [], else: [row["serial"]])
      }
    end)
  end

  defp validate_rows([]), do: {:error, ["The CSV file has no data rows."]}

  defp validate_rows(rows) do
    errors =
      Enum.flat_map(rows, fn row ->
        prefix = "Row #{row["row"]}: "

        []
        |> required(row, "gtin", prefix)
        |> required(row, "batch", prefix)
        |> required(row, "production_date", prefix)
        |> required(row, "expiry_date", prefix)
        |> validate_date(row, "production_date", prefix)
        |> validate_date(row, "expiry_date", prefix)
        |> validate_serial(row, prefix)
      end)

    if errors == [], do: {:ok, rows}, else: {:error, Enum.take(errors, 25)}
  end

  defp required(errors, row, key, prefix),
    do: if(blank?(row[key]), do: errors ++ [prefix <> "#{key} is required."], else: errors)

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

  defp normalize_header(value),
    do: value |> String.trim() |> String.downcase() |> String.replace(~r/[\s-]+/, "_")

  defp value(row, key), do: Map.get(row, key) || Map.get(row, Atom.to_string(key))
  defp date_string(%Date{} = date), do: Date.to_iso8601(date)
  defp date_string(value), do: value
  defp put_if(map, _key, value) when value in [nil, ""], do: map
  defp put_if(map, key, value), do: Map.put(map, key, value)
  defp blank?(value), do: is_nil(value) or (is_binary(value) and String.trim(value) == "")
  defp blank_to_nil(value), do: if(blank?(value), do: nil, else: value)
end
