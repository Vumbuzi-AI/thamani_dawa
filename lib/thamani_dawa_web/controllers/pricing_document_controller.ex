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

    [
      "Thamani Dawa | #{title}",
      "Pricing in KES per unit. All rates exclude 16% VAT.",
      "",
      "Annual volume | Service | Flex | Prepay"
    ] ++
      Enum.flat_map(tiers, fn {band, rate} ->
        Enum.map(services, fn {service, label} ->
          flex = PageHTML.service_price(rate, type, service)
          "#{band} | #{label} | #{number(flex)} | #{number(PageHTML.prepay_price(flex))}"
        end)
      end) ++
      [""] ++
      notes ++
      [
        "",
        "Each rate applies only to units in its band, counted across the year.",
        "Prepay: pay upfront by M-Pesa, with 10% off Flex rates. Credit never expires.",
        "Flex: work first and settle usage at the end of each billing cycle.",
        "Explore annual volumes and estimated costs in your account's Pricing calculator."
      ]
  end

  defp number(value), do: :erlang.float_to_binary(value / 1, decimals: 5)

  defp page_stream(lines) do
    lines
    |> Enum.with_index()
    |> Enum.map_join("\n", fn {line, index} ->
      text =
        line
        |> String.replace("\\", "\\\\")
        |> String.replace("(", "\\(")
        |> String.replace(")", "\\)")

      size = if index == 0, do: 22, else: 11
      "BT /F1 #{size} Tf 0.12 0.22 0.18 rg 1 0 0 1 40 #{555 - index * 17} Tm (#{text}) Tj ET"
    end)
  end
end
