defmodule ThamaniDawa.Notifications.Email do
  @moduledoc "Builds the email for one notification delivery."

  import Swoosh.Email

  alias ThamaniDawa.Emails.Template
  alias ThamaniDawa.Notifications.Wording

  def build(delivery, rule, org_name, summary, shipment, files) do
    config = Application.get_env(:thamani_dawa, ThamaniDawa.Accounts.UserNotifier)
    assigns = assigns(rule, org_name, summary, shipment, files, delivery.link_expires_at)

    new()
    |> to(delivery.recipients)
    |> from({"#{org_name} via Thamani Dawa", config[:sender_email]})
    |> subject(delivery.subject)
    |> html_body(Template.render(:notification, assigns))
    |> text_body(Template.render_text(:notification, assigns))
  end

  @doc "Template assigns shared by the sent email and the setup preview."
  def assigns(rule, org_name, summary, shipment, files, expires_at) do
    %{
      title: Wording.heading(rule.trigger, rule.grouping),
      body: paragraphs(Wording.message(rule)),
      details: details(summary, shipment),
      lines: if(length(summary) > 1, do: summary, else: []),
      files: files,
      note: note(expires_at, org_name, files) || "",
      signoff: ["Thanks,", org_name],
      footer_note: "Sent automatically by Thamani Dawa for #{org_name}."
    }
  end

  @doc "Subject and HTML for a rule, filled with sample values, for the setup screen."
  def preview(rule, org_name, sample) do
    summary = [sample]

    shipment =
      if rule.trigger in ["dispatched", "shipment_dispatched"] or rule.grouping == "together",
        do: sample_shipment()

    expires_at = DateTime.add(DateTime.utc_now(:second), 14, :day)

    files =
      if rule.attach_csv,
        do: [%{name: sample_file(rule), url: ThamaniDawaWeb.Hosts.url(:app, "/n/sample")}],
        else: []

    %{
      subject: Wording.subject(rule.trigger, rule.grouping, subject_context(summary, shipment)),
      html:
        rule
        |> assigns(org_name, summary, shipment, files, expires_at)
        |> then(&ThamaniDawa.Emails.Template.render(:notification, &1))
        |> String.replace(
          "</head>",
          "<style>a{pointer-events:none;cursor:default}</style></head>",
          global: false
        )
    }
  end

  defp sample_shipment,
    do: %{reference: "SHP-00412", order_number: nil, id: 0, destination_company: "Mediplus Ltd"}

  defp sample_file(%{trigger: "shipper_packed", grouping: "together"}), do: "Shipper list (CSV)"
  defp sample_file(%{trigger: "pallet_built", grouping: "together"}), do: "Pallet list (CSV)"
  defp sample_file(%{trigger: "stock_received"}), do: "Received stock (CSV)"
  defp sample_file(_), do: "Serial numbers (CSV)"

  def subject_context(summary, shipment) do
    first = List.first(summary) || %{}

    %{
      product: if(length(summary) > 1, do: "#{length(summary)} products", else: first[:product]),
      batch: first[:batch],
      quantity: summary |> Enum.map(& &1.quantity) |> Enum.sum() |> format_int(),
      shipment: shipment && (shipment.reference || shipment.order_number || "##{shipment.id}")
    }
  end

  defp paragraphs(text) do
    text
    |> String.split(~r/\n\s*\n/, trim: true)
    |> Enum.map(&String.trim/1)
  end

  defp details([one], shipment) do
    [
      {"Product", one.product},
      {"GTIN", one.gtin},
      {"Batch", one.batch},
      {"Quantity", format_int(one.quantity)},
      {"Production date", production(Map.get(one, :production))},
      {"Expiry", expiry(one.expiry)}
    ]
    |> Kernel.++(shipment_details(shipment))
    |> Enum.reject(fn {_, v} -> v in [nil, ""] end)
  end

  defp details(_many, shipment), do: shipment_details(shipment)

  defp shipment_details(nil), do: []

  defp shipment_details(shipment) do
    [
      {"Shipment", shipment.reference || shipment.order_number},
      {"Going to", shipment.destination_company}
    ]
    |> Enum.reject(fn {_, v} -> v in [nil, ""] end)
  end

  defp note(_expires_at, _org, []), do: nil

  defp note(expires_at, org_name, files) do
    {link, it} =
      if length(files) == 1, do: {"This link works", "it"}, else: {"These links work", "them"}

    "#{link} until #{Calendar.strftime(expires_at, "%-d %b %Y")}. " <>
      "After that, ask #{org_name} to send #{it} again."
  end

  defp production(nil), do: nil
  defp production(%Date{} = d), do: Calendar.strftime(d, "%-d %b %Y")

  defp expiry(nil), do: nil
  defp expiry(%Date{} = d), do: Calendar.strftime(d, "%b %Y")

  defp format_int(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp format_int(n), do: n
end
