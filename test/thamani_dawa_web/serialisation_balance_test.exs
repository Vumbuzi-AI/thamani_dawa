defmodule ThamaniDawaWeb.SerialisationBalanceTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.SerialisationBalance

  @today ~D[2026-12-07]

  @flex %{
    plan: "flex",
    status: "active",
    generated: 2_128_938,
    buffer_limit: 10_000_000,
    buffer_used: 120_104,
    available: 9_879_896,
    remaining: nil,
    quantity_limit: nil,
    next_billing_date: ~D[2026-12-22]
  }

  @prepay %{@flex | plan: "prepay", remaining: 5_000, quantity_limit: 10_000}

  describe "cycle/2" do
    test "runs from a month before the next billing date to the day before it" do
      assert SerialisationBalance.cycle({:ok, @flex}, @today) == {~D[2026-11-22], ~D[2026-12-21]}
    end

    test "is unknown once the billing date has passed" do
      stale = %{@flex | next_billing_date: ~D[2026-10-22]}
      assert SerialisationBalance.cycle({:ok, stale}, @today) == nil
    end
  end

  describe "billing_caption/3" do
    test "splits Flex usage into this app and elsewhere on the key" do
      caption =
        SerialisationBalance.billing_caption(
          {:ok, @flex},
          {~D[2026-11-22], ~D[2026-12-21]},
          3_401
        )

      assert caption =~ "cycle 22 Nov – 21 Dec"
      assert caption =~ "3,401 via Thamani Dawa, 2,125,537 elsewhere on this key"
    end

    test "never compares counts when the cycle is unknown" do
      caption = SerialisationBalance.billing_caption({:ok, @flex}, nil, nil)

      assert caption =~ "cycle dates unavailable"
      refute caption =~ "elsewhere"
    end
  end

  describe "dashboard cell stays neutral" do
    test "an overdue plan shows the billed figure, not a warning" do
      overdue = {:ok, %{@flex | status: "overdue", next_billing_date: ~D[2026-10-22]}}

      assert SerialisationBalance.billing_value(overdue) == "2,128,938 billed by GS1 Kenya"
      assert SerialisationBalance.tone(overdue) == "info"
      refute SerialisationBalance.billing_caption(overdue, nil, nil) =~ "blocked"
    end

    test "a low allowance is not flagged on the dashboard" do
      low = {:ok, %{@flex | available: 2_000_000}}

      assert SerialisationBalance.tone(low) == "info"
      refute SerialisationBalance.billing_caption(low, nil, nil) =~ "Running low"
    end

    test "the distributor caption names the plan without its status" do
      assert SerialisationBalance.caption({:ok, %{@flex | status: "overdue"}}) ==
               "Organization balance · Flex pay-as-you-go"
    end
  end

  describe "running_low?/1" do
    test "Flex is low at 20% of the buffer or less" do
      assert SerialisationBalance.running_low?({:ok, %{@flex | available: 2_000_000}})
      refute SerialisationBalance.running_low?({:ok, @flex})
    end

    test "Prepay is low at 20% of the allowance or less" do
      assert SerialisationBalance.running_low?({:ok, %{@prepay | remaining: 2_000}})
      refute SerialisationBalance.running_low?({:ok, @prepay})
      refute SerialisationBalance.running_low?({:ok, %{@prepay | quantity_limit: nil}})
    end
  end

  describe "generation_risk/1" do
    test "overdue and exhausted block, a nearly used allowance is low" do
      assert SerialisationBalance.generation_risk({:ok, %{@flex | status: "overdue"}}) == :blocked

      assert SerialisationBalance.generation_risk({:ok, %{@flex | status: "exhausted"}}) ==
               :blocked

      assert SerialisationBalance.generation_risk({:ok, %{@flex | available: 100}}) == :low
      assert SerialisationBalance.generation_risk({:ok, @flex}) == nil
      assert SerialisationBalance.generation_risk({:error, :unavailable}) == nil
      assert SerialisationBalance.generation_risk(nil) == nil
    end
  end

  test "updated_label/2 says how old the reading is" do
    now = ~U[2026-12-07 10:00:00Z]
    at = fn seconds -> {:ok, Map.put(@flex, :fetched_at, DateTime.add(now, -seconds))} end

    assert SerialisationBalance.updated_label(at.(10), now) == "Updated just now from GS1 Kenya"
    assert SerialisationBalance.updated_label(at.(300), now) == "Updated 5 min ago from GS1 Kenya"
    assert SerialisationBalance.updated_label({:ok, @flex}, now) == nil
  end
end
