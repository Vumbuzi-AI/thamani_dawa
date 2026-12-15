defmodule ThamaniDawaWeb.PricingDocumentController do
  use ThamaniDawaWeb, :controller

  def show(conn, _params) do
    content =
      %{}
      |> ThamaniDawaWeb.PageHTML.pricing()
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()
      |> String.replace(~r/<script\b[^>]*>.*?<\/script>/s, "")

    css =
      :thamani_dawa
      |> Application.app_dir("priv/static/assets/css/app.css")
      |> File.read!()

    document = """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Thamani Dawa pricing</title>
    <style>#{css}</style>
    <style>
      #pricing-plan, #pricing-currency, #pricing-download,
      #pricing-calculator, #pricing-contact-link { display: none; }
      @page { size: A4 landscape; margin: 12mm; }
      @media print {
        .td-fgrid { display: block; }
        .td-card { margin-bottom: var(--spacing-td-4); break-inside: avoid; }
      }
    </style></head><body>
    <main class="td-page">
      <p class="td-note">Thamani Dawa · Pricing document · KES · Prepay (10% below Flex). All prices exclude 16% VAT.</p>
      #{content}
    </main></body></html>
    """

    send_download(conn, {:binary, document},
      filename: "thamani-dawa-pricing.html",
      content_type: "text/html"
    )
  end
end
