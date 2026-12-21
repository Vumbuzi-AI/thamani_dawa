defmodule ThamaniDawaWeb.UserManualPdf do
  @moduledoc "Renders the current portal manual in an isolated temporary directory."

  alias ThamaniDawaWeb.UserManual
  alias ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel
  alias ThamaniDawaWeb.ManufacturerSsccLive.Label, as: ShipperLabel

  def render(portal) when portal in [:manufacturer, :distributor, :headquarters] do
    directory = Path.join(System.tmp_dir!(), "td-manual-#{System.unique_integer([:positive])}")
    File.mkdir_p!(directory)

    try do
      sections =
        portal
        |> UserManual.sections()
        |> Enum.map(&serialize_section/1)

      File.write!(Path.join(directory, "#{portal}.json"), Jason.encode!(sections))
      script = Application.app_dir(:thamani_dawa, "priv/manuals/render.py")

      python =
        System.get_env("TD_MANUAL_PYTHON") ||
          System.find_executable("python3") ||
          System.find_executable("python") ||
          raise "Python 3 is required to render the manual PDF"

      case System.cmd(python, [script, directory, Atom.to_string(portal)], stderr_to_stdout: true) do
        {_, 0} -> File.read(Path.join(directory, "#{portal}.pdf"))
        {output, _} -> {:error, output}
      end
    rescue
      error -> {:error, Exception.message(error)}
    after
      File.rm_rf!(directory)
    end
  end

  defp serialize_section(section) do
    section
    |> Map.update(:terms, [], fn terms -> Enum.map(terms, &Tuple.to_list/1) end)
    |> Map.update(:phone_flows, [], fn flows ->
      Enum.map(flows, fn {title, phones} ->
        %{title: title, screens: Enum.map(phones, &serialize_screen/1)}
      end)
    end)
  end

  defp serialize_screen({path, caption}) when is_binary(path),
    do: %{image: path, caption: caption}

  defp serialize_screen({screen, caption}) do
    {heading, kind, sample} = UserManual.mobile_label(screen)

    {rows, payload} =
      case kind do
        :pallet ->
          label = PalletLabel.label(sample)

          {[
             [["SSCC", sample.code], ["Quantity", label.shipper_count]],
             [["Content", label.content], ["Expiry", label.expiry]],
             [["Batch/Lot", label.batch], ["Prod date", label.production]],
             [["Order number", label.order_number], nil]
           ], PalletLabel.barcode_payload(sample.code, label)}

        :shipper ->
          {[
             [["SSCC", sample.code], ["Quantity", sample.count_of_trade_items]],
             [["Content", sample.gtin], ["Expiry", label_date(sample.expiry_date)]],
             [["Batch/Lot", sample.batch], ["Prod date", label_date(sample.production_date)]],
             [["Material description", "Ceftriaxone 1 g"], ["Order number", sample.order_number]]
           ], ShipperLabel.barcode_payload(sample)}
      end

    %{
      caption: caption,
      label: %{
        heading: heading,
        rows: [
          [
            ["From Address", [sample.from_company_name, sample.from_address]],
            ["To Address", [sample.to_company_name, sample.to_address]]
          ]
          | rows
        ],
        barcode: payload
      }
    }
  end

  defp label_date(date), do: Calendar.strftime(date, "%y%m%d")
end
