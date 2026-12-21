defmodule ThamaniDawaWeb.ManufacturerSerialExportController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Manufacturing

  plug ThamaniDawaWeb.Plugs.RequireCapability, :mfg_labels_print

  def show(conn, %{"gtin" => gtin, "batch_id" => batch_no} = params) do
    organization_id = conn.assigns.current_scope.organization_id
    product = Manufacturing.get_product_by_gtin!(organization_id, gtin)

    case Manufacturing.get_batch_by_product_and_no(organization_id, product.id, batch_no) do
      %{} = batch ->
        format = params["format"] || "csv"
        Authorization.audit_export(conn.assigns.current_scope, "export_serials", batch.id)

        if format == "xlsx",
          do: send_xlsx(conn, organization_id, product, batch),
          else: send_csv(conn, organization_id, product, batch)

      _ ->
        conn
        |> put_flash(:error, "No locally generated serials are available for this batch.")
        |> redirect(to: ~p"/manufacturer/products/#{product.gtin}/serials")
    end
  end

  @doc """
  Every shipper of the batch with the serials packed in it: one row per serial,
  carrying its shipper SSCC and, when palletised, the pallet SSCC.
  """
  def shippers(conn, %{"gtin" => gtin, "batch_id" => batch_no}) do
    organization_id = conn.assigns.current_scope.organization_id
    product = Manufacturing.get_product_by_gtin!(organization_id, gtin)

    case Manufacturing.get_batch_by_product_and_no(organization_id, product.id, batch_no) do
      %{} = batch ->
        Authorization.audit_export(conn.assigns.current_scope, "export_shippers", batch.id)
        body = ThamaniDawaWeb.Export.Xlsx.dump(shipper_rows(organization_id, product, batch))

        conn
        |> put_resp_content_type(
          "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        )
        |> put_resp_header(
          "content-disposition",
          ~s(attachment; filename="#{safe_filename(product.gtin)}-#{safe_filename(batch.batch_no)}-shippers-serials.xlsx")
        )
        |> send_resp(200, body)

      _ ->
        conn
        |> put_flash(:error, "This batch was not found.")
        |> redirect(to: ~p"/manufacturer/batches")
    end
  end

  def labels(conn, %{"gtin" => gtin, "batch_id" => batch_no}) do
    organization_id = conn.assigns.current_scope.organization_id
    product = Manufacturing.get_product_by_gtin!(organization_id, gtin)

    case Manufacturing.get_batch_by_product_and_no(organization_id, product.id, batch_no) do
      %{} = batch ->
        json(conn, %{
          name: product.name,
          gtin: product.gtin,
          gtin14: String.pad_leading(product.gtin, 14, "0"),
          batch: batch.batch_no,
          production: ai_date(batch.production_date) || "",
          expiry: ai_date(batch.expiry_date) || "",
          production_label: label_date(batch.production_date),
          expiry_label: label_date(batch.expiry_date),
          serials:
            organization_id
            |> Manufacturing.list_issued_serial_codes(batch.id)
            |> Enum.map(& &1.serial)
        })

      _ ->
        conn
        |> put_status(:not_found)
        |> json(%{serials: []})
    end
  end

  defp send_csv(conn, organization_id, product, batch) do
    rows = csv_rows(organization_id, product, batch)

    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header(
      "content-disposition",
      ~s(attachment; filename="#{filename(product, batch, "csv")}")
    )
    |> send_chunked(200)
    |> stream_rows(rows)
  end

  defp send_xlsx(conn, organization_id, product, batch) do
    body = ThamaniDawaWeb.Export.Xlsx.dump(xlsx_rows(organization_id, product, batch))

    conn
    |> put_resp_content_type("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    |> put_resp_header(
      "content-disposition",
      ~s(attachment; filename="#{filename(product, batch, "xlsx")}")
    )
    |> send_resp(200, body)
  end

  defp shipper_rows(organization_id, product, batch) do
    {shippers, by_serial} =
      Manufacturing.list_batch_shippers(organization_id, product.gtin, batch.batch_no)

    pallet_codes =
      shippers
      |> Enum.map(& &1.manufacturer_pallet_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> then(&Manufacturing.list_pallets_by_ids(organization_id, &1))
      |> Map.new(&{&1.id, &1.code})

    serials_by_shipper =
      Enum.group_by(by_serial, fn {_serial, shipper} -> shipper.id end, &elem(&1, 0))

    rows =
      for shipper <- Enum.sort_by(shippers, & &1.code),
          serial <- Enum.sort(Map.get(serials_by_shipper, shipper.id, [nil])) do
        [
          shipper.code,
          Map.get(pallet_codes, shipper.manufacturer_pallet_id, ""),
          serial || "",
          if(serial, do: data_matrix(product, batch, serial), else: "")
        ]
      end

    [["Shipper SSCC", "Pallet SSCC", "Serial", "GS1 element string"] | rows]
  end

  defp csv_rows(organization_id, product, batch) do
    header = "gtin,batch,production_date,expiry_date,serial,status,sscc,shipper_index\r\n"

    Stream.concat(
      [header],
      stream_export_rows(organization_id, batch.id, fn row -> csv_line(product, batch, row) end)
    )
  end

  defp xlsx_rows(organization_id, product, batch) do
    organization_id
    |> stream_export_rows(batch.id, fn row ->
      [data_matrix(product, batch, row.serial)]
    end)
    |> Enum.to_list()
  end

  defp stream_export_rows(organization_id, batch_id, mapper) do
    Stream.resource(
      fn -> 0 end,
      fn offset ->
        rows =
          Manufacturing.export_serial_rows(organization_id, batch_id, limit: 1000, offset: offset)

        if rows == [], do: {:halt, offset}, else: {Enum.map(rows, mapper), offset + length(rows)}
      end,
      fn _ -> :ok end
    )
  end

  defp stream_rows(conn, rows) do
    Enum.reduce_while(rows, conn, fn row, conn ->
      case chunk(conn, row) do
        {:ok, conn} -> {:cont, conn}
        {:error, :closed} -> {:halt, conn}
      end
    end)
  end

  defp csv_line(product, batch, row) do
    [
      product.gtin,
      batch.batch_no,
      date(batch.production_date),
      date(batch.expiry_date),
      row.serial,
      row.status,
      row.sscc,
      row.shipper_index
    ]
    |> Enum.map_join(",", &csv_cell/1)
    |> Kernel.<>("\r\n")
  end

  defp data_matrix(product, batch, serial) do
    [
      {"01", String.pad_leading(to_string(product.gtin), 14, "0")},
      {"10", batch.batch_no},
      {"11", ai_date(batch.production_date)},
      {"17", ai_date(batch.expiry_date)},
      {"21", serial}
    ]
    |> Enum.reject(fn {_ai, value} -> value in [nil, ""] end)
    |> Enum.map_join(fn {ai, value} -> "(#{ai})#{value}" end)
  end

  defp ai_date(nil), do: nil
  defp ai_date(date), do: Calendar.strftime(date, "%y%m%d")

  defp label_date(nil), do: ""
  defp label_date(date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp date(nil), do: ""
  defp date(value), do: Date.to_iso8601(value)

  defp filename(product, batch, ext),
    do: "#{safe_filename(product.gtin)}-#{safe_filename(batch.batch_no)}-serials.#{ext}"

  defp safe_filename(value), do: String.replace(to_string(value), ~r/[^A-Za-z0-9_-]/, "_")

  defp csv_cell(value) do
    value = safe_cell(value)

    if String.contains?(value, [",", "\"", "\n", "\r"]),
      do: "\"" <> String.replace(value, "\"", "\"\"") <> "\"",
      else: value
  end

  defp safe_cell(nil), do: ""

  defp safe_cell(value) do
    value = to_string(value)
    if String.starts_with?(value, ["=", "+", "-", "@"]), do: "'" <> value, else: value
  end
end
