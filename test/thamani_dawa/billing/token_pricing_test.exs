defmodule ThamaniDawa.Billing.TokenPricingTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.Billing.TokenPricing

  test "matches the approved anchors" do
    assert TokenPricing.subtotal(:manufacturer, :both, 100_000_000) == 4_000_000.0
    assert TokenPricing.subtotal(:distributor, :both, 1_000_000) == 100_000.0
  end

  test "rates are graduated by units already used this year" do
    # 500k at 0.20, then 500k at 0.125
    assert TokenPricing.subtotal(:manufacturer, :both, 1_000_000, 500_000) == 162_500.0
  end

  test "single services and prepay are shares of the flex price for both" do
    assert TokenPricing.subtotal(:manufacturer, :serialisation, 1_000_000) == 150_000.0
    assert TokenPricing.subtotal(:manufacturer, :both, 1_000_000, 0, :prepay) == 180_000.0
  end

  test "prepay has a KES 5,000 minimum top-up" do
    assert TokenPricing.prepay_minimum() == 5_000
  end

  test "service/1 reads the organization's token settings" do
    assert TokenPricing.service(["track_and_trace"]) == :track_and_trace
    assert TokenPricing.service([:serialisation]) == :serialisation
    assert TokenPricing.service([:serialisation, :track_and_trace]) == :both
  end
end
