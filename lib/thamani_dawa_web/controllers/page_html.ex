defmodule ThamaniDawaWeb.PageHTML do
  @moduledoc """
  This module contains pages rendered by PageController.

  See the `page_html` directory for all templates available.
  """
  use ThamaniDawaWeb, :html

  # Display rate for the pricing page only. Customers are charged in KES.
  @kes_per_usd 129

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

  attr :kes, :any, required: true, doc: "a KES amount, or text such as \"Free\""
  attr :rate, :boolean, default: false, doc: "the amount is a price per unit"

  @doc """
  A price in both currencies. USD shows first; the pricing page's currency
  tabs switch between the two. Per-unit USD prices are fractions of a cent,
  so they are shown per 1,000 units.
  """
  def price(%{kes: text} = assigns) when is_binary(text), do: ~H"{@kes}"

  def price(assigns) do
    ~H"""
    <span data-currency="usd">{usd(@kes, @rate)}</span>
    <span data-currency="kes" hidden>{kes(@kes, @rate)}</span>
    """
  end

  defp usd(amount, true), do: "$" <> trimmed_decimal(amount * 1000 / @kes_per_usd, 3)
  defp usd(amount, false), do: "$" <> delimited(round(amount / @kes_per_usd))

  defp kes(amount, true), do: "KES " <> trimmed_decimal(amount / 1, 5)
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
end
