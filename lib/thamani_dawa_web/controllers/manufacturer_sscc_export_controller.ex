defmodule ThamaniDawaWeb.ManufacturerSsccExportController do
  @moduledoc """
  Exports a shipper SSCC's packed serials as a one-column XLSX of GS1 element
  strings. Access is enforced by the `:require_manufacturer_user` plug; the SSCC is always
  looked up within the signed-in user's organization.
  """

  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Manufacturing

  plug ThamaniDawaWeb.Plugs.RequireCapability, :mfg_labels_print

  def show(conn, %{"id" => id}) do
    organization_id = conn.assigns.current_scope.organization_id
    sscc = Manufacturing.get_sscc_group!(organization_id, id)
    serials = shipper_serials(organization_id, sscc)
    Authorization.audit_export(conn.assigns.current_scope, "export_sscc", sscc.id)

    send_xlsx(conn, sscc, serials)
  end

  # Packed serials are the accurate SSCC contents in this context.
  defp shipper_serials(organization_id, sscc) do
    packed = sscc.packed_serials || []
    mirrored = for serial <- sscc.serials || [], do: serial.serial

    serial_values =
      cond do
        packed != [] ->
          packed

        mirrored != [] ->
          mirrored

        true ->
          organization_id
          |> Manufacturing.list_verified_shipper_serials(sscc.id)
          |> Enum.map(& &1.serial)
      end

    serial_values
    |> Enum.uniq()
    |> Enum.map(fn serial ->
      %{
        gtin: sscc.gtin,
        batch: sscc.batch,
        production_date: sscc.production_date,
        expiry_date: sscc.expiry_date,
        serial: serial
      }
    end)
  end

  defp send_xlsx(conn, sscc, serials) do
    filename = "sscc-#{safe_filename(sscc.code)}-serials.xlsx"
    body = ThamaniDawaWeb.Export.Xlsx.dump(Enum.map(serials, &[data_matrix(&1)]))

    conn
    |> put_resp_content_type("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{filename}"))
    |> send_resp(200, body)
  end

  defp data_matrix(serial) do
    [
      {"01", gtin14(serial.gtin)},
      {"10", serial.batch},
      {"11", ai_date(serial.production_date)},
      {"17", ai_date(serial.expiry_date)},
      {"21", serial.serial}
    ]
    |> Enum.reject(fn {_ai, value} -> value in [nil, ""] end)
    |> Enum.map_join(fn {ai, value} -> "(#{ai})#{value}" end)
  end

  defp gtin14(nil), do: nil
  defp gtin14(gtin), do: String.pad_leading(gtin, 14, "0")

  defp ai_date(nil), do: nil
  defp ai_date(date), do: Calendar.strftime(date, "%y%m%d")

  defp safe_filename(value), do: value |> to_string() |> String.replace(~r/[^A-Za-z0-9_-]/, "_")
end
