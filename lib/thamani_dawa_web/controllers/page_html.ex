defmodule ThamaniDawaWeb.PageHTML do
  @moduledoc """
  This module contains pages rendered by PageController.

  See the `page_html` directory for all templates available.
  """
  use ThamaniDawaWeb, :html

  # Display rate for the pricing page only. Customers are charged in KES.
  @kes_per_usd 129

  # The rates on the page are Flex (pay-as-you-go). Prepay bundles are
  # 10% cheaper in every band.
  @prepay_discount 0.10

  # What each service costs as a share of the price for both together.
  @service_shares %{
    manufacturer: %{serialisation: 0.75, track_and_trace: 0.5, both: 1},
    distributor: %{serialisation: 0.5, track_and_trace: 0.75, both: 1}
  }

  embed_templates "page_html/*"

  @doc "The services on the pricing page, in display order."
  def services do
    [
      serialisation: "Serialisation only",
      track_and_trace: "Track & Trace only",
      both: "Both"
    ]
  end

  def service_shares, do: @service_shares

  @doc "The price of one service, given the price of both together."
  def service_price(full_price, type, service), do: full_price * @service_shares[type][service]

  def kes_per_usd, do: @kes_per_usd

  def prepay_discount, do: @prepay_discount

  @doc "The prepay price for a flex price: prepay is `@prepay_discount` cheaper."
  def prepay_price(flex_price), do: flex_price * (1 - @prepay_discount)

  attr :kes, :any, required: true, doc: "a KES amount, or text such as \"Free\""
  attr :rate, :boolean, default: false, doc: "the amount is a price per unit"

  @doc """
  A price in both currencies and both plans (prepay and flex). The pricing
  page's currency and plan controls switch which one is visible. Per-unit USD prices are fractions of a cent, so they
  are shown per 1,000 units.
  """
  def price(%{kes: text} = assigns) when is_binary(text) do
    ~H"{@kes}"
  end

  def price(assigns) do
    assigns = assign(assigns, :prepay, prepay_price(assigns.kes))

    ~H"""
    <span data-plan="prepay"><span data-currency="usd">{usd(@prepay, @rate)}</span><span data-currency="kes">{kes(
      @prepay,
      @rate
    )}</span></span><span data-plan="flex"><span data-currency="usd">{usd(@kes, @rate)}</span><span data-currency="kes">{kes(
      @kes,
      @rate
    )}</span></span>
    """
  end

  defp usd(amount, true), do: "$" <> trimmed_decimal(amount * 1000 / @kes_per_usd, 3)
  defp usd(amount, false), do: "$" <> delimited(round(amount / @kes_per_usd))

  defp kes(amount, false) when is_float(amount), do: kes(round(amount), false)

  defp kes(amount, true), do: "KES " <> trimmed_decimal(amount / 1, 4)
  defp kes(amount, false), do: "KES " <> delimited(amount)

  # Drops trailing zeros but always keeps two decimals.
  defp trimmed_decimal(number, decimals) do
    number
    |> :erlang.float_to_binary(decimals: decimals)
    |> String.replace(~r/(\.\d\d\d*?)0+$/, "\\1")
  end

  defp delimited(integer) do
    integer |> Integer.to_string() |> String.replace(~r/\B(?=(\d{3})+$)/, ",")
  end

  @doc """
  A form field for the standalone landing pages (home, contact), which load
  Tailwind from the CDN instead of app.css, so the app's `<.input>` styles
  are not available there.
  """
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :hint, :string, default: nil
  attr :rest, :global, include: ~w(autocomplete required)

  def contact_field(assigns) do
    errors =
      if Phoenix.Component.used_input?(assigns.field) or assigns.field.form.source.action,
        do: Enum.map(assigns.field.errors, &translate_error/1),
        else: []

    assigns = assign(assigns, :errors, errors)

    ~H"""
    <label class="grid gap-1.5 text-sm">
      <span class="flex items-baseline justify-between">
        <span class="font-medium">{@label}</span>
        <span :if={@hint} class="text-xs text-td-ink3">{@hint}</span>
      </span>
      <%= if @type == "textarea" do %>
        <textarea
          id={@field.id}
          name={@field.name}
          rows="6"
          class={[
            "w-full resize-y border bg-white px-3 py-2 text-base text-td-ink outline-none placeholder:text-td-ink3 focus:border-td-ink",
            if(@errors == [], do: "border-td-line", else: "border-td-dgfg")
          ]}
          {@rest}
        >{Phoenix.HTML.Form.normalize_value("textarea", @field.value)}</textarea>
      <% else %>
        <input
          type={@type}
          id={@field.id}
          name={@field.name}
          value={Phoenix.HTML.Form.normalize_value(@type, @field.value)}
          class={[
            "h-10 w-full border bg-white px-3 text-base text-td-ink outline-none placeholder:text-td-ink3 focus:border-td-ink",
            if(@errors == [], do: "border-td-line", else: "border-td-dgfg")
          ]}
          {@rest}
        />
      <% end %>
      <span :for={msg <- @errors} class="text-xs text-td-dgfg">{msg}</span>
    </label>
    """
  end
end
