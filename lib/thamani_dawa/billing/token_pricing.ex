defmodule ThamaniDawa.Billing.TokenPricing do
  @moduledoc """
  The approved token prices (December 2026), shown in Settings → Billing.

  Rates are KES per unit, ex-VAT, for **Serialisation + Track & Trace**, on the
  Flex (pay-as-you-go) plan. They are graduated by the units an organization
  handles in the year, like tax brackets: each rate covers only the units in
  its own band.

  A single service costs a share of that price (`@service_shares`), and a
  Prepay bundle is `@prepay_discount` cheaper than Flex in every band.

  GS1 Kenya (gs1_admin) bills its own serialisation at the manufacturer
  Serialisation-only rates, so an organization that serialises there pays us
  for Track & Trace only - see `service/1`.
  """

  alias ThamaniDawa.Organizations.Organization

  @prepay_discount 0.10

  # Smallest Prepay top-up, in KES ex-VAT.
  @prepay_minimum 5_000

  # {upper bound in units per year (nil = no limit), KES per unit for both services}
  @tiers %{
    manufacturer: [
      {1_000_000, 0.20},
      {5_000_000, 0.125},
      {20_000_000, 0.06},
      {100_000_000, 0.03},
      {nil, 0.02}
    ],
    distributor: [
      {5_000_000, 0.10},
      {20_000_000, 0.05},
      {100_000_000, 0.02},
      {nil, 0.015}
    ]
  }

  # What each service costs as a share of the price for both together.
  @service_shares %{
    manufacturer: %{serialisation: 0.75, track_and_trace: 0.5, both: 1},
    distributor: %{serialisation: 0.5, track_and_trace: 0.75, both: 1}
  }

  @services [:serialisation, :track_and_trace]

  def tiers, do: @tiers
  def tiers(type), do: Map.fetch!(@tiers, type)
  def service_shares, do: @service_shares
  def prepay_discount, do: @prepay_discount

  @doc "The smallest Prepay top-up, in KES ex-VAT."
  def prepay_minimum, do: @prepay_minimum

  @doc "The services an organization can pay for with tokens."
  def services, do: @services

  @doc """
  The priced service for an organization's token settings: `:both`,
  `:serialisation` or `:track_and_trace`.
  """
  def service(%Organization{token_services: services}), do: service(services)

  def service(services) when is_list(services) do
    services = Enum.map(services, &to_service/1)

    cond do
      :serialisation in services and :track_and_trace in services -> :both
      :serialisation in services -> :serialisation
      true -> :track_and_trace
    end
  end

  defp to_service(value) when is_atom(value), do: value
  defp to_service("serialisation"), do: :serialisation
  defp to_service("track_and_trace"), do: :track_and_trace
  defp to_service(_value), do: nil

  @doc "The price of one service, given the price of both together."
  def service_price(full_price, type, service), do: full_price * @service_shares[type][service]

  @doc "The prepay price for a flex price."
  def prepay_price(flex_price), do: flex_price * (1 - @prepay_discount)

  @doc """
  The rate table for `type` and `service` on `plan` (`:flex` or `:prepay`), as
  `{upper_bound | nil, kes_per_unit}`.
  """
  def rates(type, service, plan \\ :flex) do
    Enum.map(tiers(type), fn {upper, full} ->
      price = service_price(full, type, service)
      {upper, if(plan == :prepay, do: prepay_price(price), else: price)}
    end)
  end

  @doc """
  Ex-VAT KES for `units` more units, when `used` units were already charged
  this year.
  """
  def subtotal(type, service, units, used \\ 0, plan \\ :flex)
  def subtotal(_type, _service, units, _used, _plan) when units <= 0, do: 0.0

  def subtotal(type, service, units, used, plan) do
    rates = rates(type, service, plan)
    Float.round(cumulative(rates, used + units) - cumulative(rates, used), 5)
  end

  defp cumulative(rates, units) do
    {total, _from} =
      Enum.reduce(rates, {0.0, 0}, fn {upper, rate}, {total, from} ->
        to = if is_nil(upper), do: units, else: min(units, upper)
        {total + max(to - from, 0) * rate, upper || units}
      end)

    total
  end
end
