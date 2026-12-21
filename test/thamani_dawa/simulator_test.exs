defmodule ThamaniDawa.SimulatorTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Simulator

  @params %{
    "gtin" => "06160000000012",
    "batch" => "B-42",
    "units_per_case" => "10",
    "cases_per_pallet" => "4",
    "pallets" => "2"
  }

  test "counts the consignment" do
    assert Simulator.totals(Simulator.new(@params)) == %{
             pallets: 2,
             cases: 8,
             units: 80,
             ssccs: 10
           }
  end

  test "every SSCC is valid, unique and uses the simulated prefix" do
    sim = Simulator.new(@params)

    ssccs =
      Enum.flat_map(Simulator.pallets(sim), &[&1.sscc | Enum.map(&1.cases, fn c -> c.sscc end)])

    assert length(ssccs) == 10
    assert Enum.uniq(ssccs) == ssccs
    assert Enum.all?(ssccs, &(Sscc.valid?(&1) and Sscc.practice?(&1)))
  end

  test "the same inputs give the same identifiers" do
    a = Simulator.new(@params)
    b = Simulator.new(@params)

    assert Simulator.pallets(a) == Simulator.pallets(b)
    assert Simulator.units(a, 1, 1) == Simulator.units(b, 1, 1)
  end

  test "units carry unique serials in a GS1 element string" do
    sim = Simulator.new(@params)
    units = for p <- 1..2, c <- 1..4, u <- Simulator.units(sim, p, c), do: u

    assert length(units) == 80
    assert units |> Enum.map(& &1.serial) |> Enum.uniq() |> length() == 80

    assert hd(units).element_string =~
             ~r/\A\(01\)06160000000012\(10\)B-42\(11\)\d{6}\(17\)\d{6}\(21\)\w{12}\z/

    ~r/\A\(01\)06160000000012\(17\)\d{6}\(10\)B-42\(21\)\w{12}\z/
  end

  test "a scan resolves pallets, cases and packs" do
    sim = Simulator.new(@params)

    assert Simulator.scan(sim, "(00)" <> Simulator.pallet_sscc(sim, 2)) == {:pallet, 2}
    assert Simulator.scan(sim, Simulator.case_sscc(sim, 1, 3)) == {:case, 1, 3}

    # What a scanner returns for the label DataMatrix: GS, 00 + SSCC, GS, more AIs.
    raw = <<29>> <> "00" <> Simulator.case_sscc(sim, 2, 1) <> <<29>> <> "0106160000000012"
    assert Simulator.scan(sim, raw) == {:case, 2, 1}

    unit = sim |> Simulator.units(2, 4) |> Enum.at(6)
    assert Simulator.scan(sim, unit.element_string) == {:unit, 2, 4, 7}
    assert Simulator.scan(sim, "061600000000000000") == {:error, :bad_check_digit}
    assert Simulator.scan(sim, "nope") == {:error, :not_in_consignment}
  end

  test "bad inputs fall back to safe values" do
    sim = Simulator.new(%{"gtin" => "123", "units_per_case" => "999999", "pallets" => "x"})

    assert sim.gtin == Simulator.demo_product().gtin
    assert sim.units_per_case == 1_000
    assert sim.pallets == 1
  end

  test "cost follows the token price bands" do
    sim = Simulator.new(@params)
    cost = Simulator.cost(sim, :distributor, :both)

    assert cost.units == 80
    assert_in_delta cost.flex, 80 * 0.10, 0.0001
    assert cost.prepay < cost.flex
    assert_in_delta cost.flex_vat, cost.flex * 1.16, 0.01
  end

  test "the journey covers both sides and marks the viewer's steps" do
    sim = Simulator.new(@params)

    assert sim |> Simulator.journey(:distributor) |> Enum.filter(& &1.you?) |> Enum.map(& &1.id) ==
             ["receive", "dispatch"]

    assert sim |> Simulator.journey(:manufacturer) |> Enum.count(& &1.you?) == 4
  end

  test "breaking bulk moves packs into a new, valid shipper SSCC" do
    sim = Simulator.new(@params)
    bulk = Simulator.break_bulk(sim, 1, 2, 3)

    assert length(bulk.picked) == 3
    assert bulk.left == 7
    assert Sscc.valid?(bulk.new_sscc)

    refute bulk.new_sscc in Enum.flat_map(
             Simulator.pallets(sim),
             &[&1.sscc | Enum.map(&1.cases, fn c -> c.sscc end)]
           )

    assert Enum.map(bulk.events, &elem(&1, 0)) == ["Unpacking", "Packing", "Shipping"]
  end

  test "every location has a valid, distinct GLN under the simulated prefix" do
    glns = Simulator.locations() |> Map.values() |> Enum.map(& &1.gln)

    assert length(Enum.uniq(glns)) == 3

    for gln <- glns do
      assert gln =~ ~r/\A6160000\d{6}\z/
      body = String.slice(gln, 0, 12)
      assert Sscc.mod10_check_digit(body) == gln |> String.last() |> String.to_integer()
    end
  end

  test "shipping events name the GLNs they leave from and go to" do
    sim = Simulator.new(@params)
    ship = sim |> Simulator.journey(:manufacturer) |> Enum.find(&(&1.id == "ship"))

    assert [%{"source" => from}] = ship.event["sourceList"]
    assert [%{"destination" => to}] = ship.event["destinationList"]
    assert from =~ Simulator.gln_of(:manufacturer)
    assert to =~ Simulator.gln_of(:distributor)
  end

  test "a distributor shipping a whole case relabels it with a new SSCC" do
    sim = Simulator.new(@params)
    whole = Simulator.ship_whole_case(sim, 1, 2)
    bulk = Simulator.break_bulk(sim, 1, 2, 3)

    assert whole.source_sscc == Simulator.case_sscc(sim, 1, 2)
    assert Sscc.valid?(whole.new_sscc)
    refute whole.new_sscc in [whole.source_sscc, bulk.new_sscc]
    assert whole.packs == 10
    assert Enum.map(whole.events, &elem(&1, 0)) == ["Unpacking", "Packing", "Shipping"]

    {_, _, shipping} = List.last(whole.events)
    assert [%{"destination" => to}] = shipping["destinationList"]
    assert to =~ Simulator.gln_of(:pharmacy)
  end
end
