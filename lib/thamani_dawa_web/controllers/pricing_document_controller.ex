defmodule ThamaniDawaWeb.PricingDocumentController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawaWeb.PageHTML

  def show(conn, _params) do
    send_download(conn, {:binary, document()},
      filename: "thamani-dawa-pricing.pdf",
      content_type: "application/pdf"
    )
  end

  defp document do
    pages = [rates(:manufacturer), rates(:distributor)]
    page_ids = [5, 7]

    objects = [
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [5 0 R 7 0 R] /Count 2 >>",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
    ]

    objects =
      objects ++
        Enum.flat_map(Enum.zip(pages, page_ids), fn {lines, page_id} ->
          stream = page_stream(lines)

          [
            "<< /Length #{byte_size(stream)} >>\nstream\n#{stream}\nendstream",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 842 595] /Resources << /Font << /F1 3 0 R >> >> /Contents #{page_id - 1} 0 R >>"
          ]
        end)

    {body, offsets} =
      objects
      |> Enum.with_index(1)
      |> Enum.reduce({"%PDF-1.4\n", []}, fn {object, id}, {body, offsets} ->
        {body <> "#{id} 0 obj\n#{object}\nendobj\n", offsets ++ [byte_size(body)]}
      end)

    xref =
      Enum.map_join(offsets, "", &(String.pad_leading(to_string(&1), 10, "0") <> " 00000 n \n"))

    body <>
      "xref\n0 8\n0000000000 65535 f \n" <>
      xref <> "trailer\n<< /Size 8 /Root 1 0 R >>\nstartxref\n#{byte_size(body)}\n%%EOF\n"
  end

  defp rates(type) do
    {title, tiers, services, notes} =
      case type do
        :manufacturer ->
          {"Manufacturers",
           [
             {"First 1M", 0.20},
             {"1M to 5M", 0.125},
             {"5M to 20M", 0.06},
             {"20M to 100M", 0.03},
             {"Above 100M", 0.02}
           ],
           [
             both: "Both",
             serialisation: "Serialisation only",
             track_and_trace: "Track & Trace only"
           ],
           [
             "Both includes GS1 serials, DataMatrix codes and Track & Trace reporting.",
             "Shipper and pallet labels are included. Serialisation only excludes reporting.",
             "Track & Trace only reports units that already have a serial."
           ]}

        :distributor ->
          {"Distributors",
           [
             {"First 5M", 0.10},
             {"5M to 20M", 0.05},
             {"20M to 100M", 0.02},
             {"Above 100M", 0.015}
           ], [both: "Both", serialisation: "Labels only", track_and_trace: "Shipping only"],
           [
             "Charged per unit inside each shipment. Both includes new labels and Track & Trace.",
             "Labels only excludes reporting. Shipping only sends shippers on as received.",
             "Receiving, unpacking and reprints are free."
           ]}
      end

    %{title: title, tiers: tiers, services: services, notes: notes, type: type}
  end

  defp number(value) do
    value
    |> Kernel./(1)
    |> :erlang.float_to_binary(decimals: 6)
    |> String.trim_trailing("0")
    |> String.trim_trailing(".")
  end

  defp page_stream(page) do
    [
      rect(0, 583, 842, 12, :accent),
      text("Thamani Dawa", 40, 548, 15, :accent),
      text("Pricing / #{page.title}", 40, 510, 28),
      text(
        "KES per unit  |  Annual volume bands  |  Prices exclude 16% VAT",
        40,
        485,
        11,
        :muted
      ),
      table(page, "Flex", 450, false),
      table(page, "Prepay - save 10%", 271, true),
      text("What is included", 40, 100, 12, :accent),
      Enum.with_index(page.notes, fn note, index ->
        text(note, 40, 81 - index * 14, 10, :muted)
      end),
      line(40, 40, 802, 40),
      text(
        "Each rate applies only to units in its band. Prepay credit never expires. Flex is settled each billing cycle.",
        40,
        25,
        9,
        :muted
      ),
      text(if(page.type == :manufacturer, do: "01 / 02", else: "02 / 02"), 762, 25, 9, :muted)
    ]
    |> List.flatten()
    |> Enum.join("\n")
  end

  defp table(page, title, top, prepay?) do
    columns = [40, 205, 404, 603]
    headers = ["Annual units"] ++ Keyword.values(page.services)

    [
      text(title, 40, top, 14, :accent),
      rect(40, top - 36, 762, 25, :wash),
      Enum.zip_with(headers, columns, fn label, x -> text(label, x + 12, top - 27, 10, :muted) end),
      Enum.with_index(page.tiers, fn {band, rate}, index ->
        y = top - 36 - index * 23

        values =
          Enum.map(page.services, fn {service, _label} ->
            value = PageHTML.service_price(rate, page.type, service)
            number(if(prepay?, do: PageHTML.prepay_price(value), else: value))
          end)

        [
          line(40, y - 23, 802, y - 23),
          Enum.zip_with([band | values], columns, fn value, x ->
            text(value, x + 12, y - 16, 11)
          end)
        ]
      end)
    ]
  end

  defp text(value, x, y, size, tone \\ :ink) do
    escaped =
      value
      |> String.replace("\\", "\\\\")
      |> String.replace("(", "\\(")
      |> String.replace(")", "\\)")

    "BT /F1 #{size} Tf #{color(tone)} rg 1 0 0 1 #{x} #{y} Tm (#{escaped}) Tj ET"
  end

  defp rect(x, y, width, height, tone),
    do: "#{color(tone)} rg #{x} #{y} #{width} #{height} re f"

  defp line(x1, y1, x2, y2),
    do: "#{color(:border)} RG 0.5 w #{x1} #{y1} m #{x2} #{y2} l S"

  # Light design-system colours from td-tokens.css, expressed as PDF RGB values.
  defp color(:ink), do: "0.0902 0.0980 0.0902"
  defp color(:accent), do: "0.1098 0.2275 0.0745"
  defp color(:muted), do: "0.4196 0.4314 0.4157"
  defp color(:wash), do: "0.9490 0.9490 0.9529"
  defp color(:border), do: "0.8902 0.8902 0.9020"
end
