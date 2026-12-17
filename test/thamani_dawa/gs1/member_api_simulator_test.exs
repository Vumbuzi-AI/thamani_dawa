defmodule ThamaniDawa.GS1.MemberApiSimulatorTest do
  # Global state: not async.
  use ExUnit.Case, async: false

  alias ThamaniDawa.GS1.{MemberApiSimulator, Sscc}

  setup do
    MemberApiSimulator.reset()
    :ok
  end

  @gtin "06160000000017"

  test "mints distinct, check-digit-valid SSCCs under the sandbox prefix" do
    ssccs = for _ <- 1..5, do: elem(MemberApiSimulator.post_create_sscc(%{}), 1)

    assert length(Enum.uniq(ssccs)) == 5

    for sscc <- ssccs do
      assert String.length(sscc) == 18
      assert Sscc.valid?(sscc)
      assert String.starts_with?(sscc, "0" <> MemberApiSimulator.prefix())
    end
  end

  test "a second lot of the same GTIN gets new serials" do
    serials = fn batch ->
      {:ok, response} =
        MemberApiSimulator.post_create_serials(%{
          "barcode" => @gtin,
          "batch" => batch,
          "production" => "2026-01-01",
          "expiry" => "2028-01-01",
          "trade_item_qty" => 3
        })

      Enum.map(response["primary_datamatrices"], & &1["serial"])
    end

    first = serials.("LOT1")
    second = serials.("LOT2")

    assert first == ~w(0001 0002 0003)
    assert second == ~w(0004 0005 0006)
  end

  test "serials it creates can be read back, and shipper packing is remembered" do
    params = %{
      "barcode" => @gtin,
      "batch" => "LOT1",
      "production" => "2026-01-01",
      "expiry" => "2028-01-01",
      "trade_item_qty" => 4,
      "create_shippers" => true,
      "shipper_qty" => 2
    }

    {:ok, response} = MemberApiSimulator.post_create_serials(params)
    assert response["primary_count"] == 4
    assert [%{"sscc" => s1}, %{"sscc" => s2}] = response["shippers"]

    {:ok, rows} = MemberApiSimulator.post_batch_serials(@gtin, "LOT1")
    assert Enum.map(rows, & &1["serial"]) == ~w(0001 0002 0003 0004)
    assert Enum.map(rows, & &1["sscc"]) == [s1, s1, s2, s2]

    {:ok, second} = MemberApiSimulator.post_create_serials(%{params | "create_shippers" => false})
    assert hd(second["primary_datamatrices"])["serial"] == "0005"

    {:ok, unpacked} = MemberApiSimulator.post_unpacked_serials(@gtin, "LOT1")
    assert Enum.map(unpacked, & &1["serial"]) == ~w(0005 0006 0007 0008)

    {:ok, %{"products" => [product]}} = MemberApiSimulator.post_sscc_contents(s1)
    assert product["serials"] == ~w(0001 0002)
  end

  test "pallets aggregate shipper contents" do
    {:ok, shipper} =
      MemberApiSimulator.post_create_shipper_sscc(%{
        "barcode" => @gtin,
        "batch" => "LOT2",
        "serials" => ~w(A1 A2)
      })

    {:ok, pallet} = MemberApiSimulator.post_create_pallet_sscc(%{"ssccs" => [shipper]})

    assert {:ok, %{"shipper_ssccs" => [^shipper]}} =
             MemberApiSimulator.post_pallet_shippers(pallet)

    assert {:ok, %{"products" => [%{"serials" => ~w(A1 A2)}]}} =
             MemberApiSimulator.post_sscc_contents(pallet)

    assert {:error, :not_found} = MemberApiSimulator.post_sscc_contents("000000000000000000")
  end

  test "reset forgets everything (as a sandbox restart does)" do
    {:ok, _} =
      MemberApiSimulator.post_create_serials(%{
        "barcode" => @gtin,
        "batch" => "L",
        "trade_item_qty" => 1
      })

    MemberApiSimulator.reset()
    assert {:ok, []} = MemberApiSimulator.post_batch_serials(@gtin, "L")
  end

  test "directory lookups answer without the network" do
    assert {:ok, ["6160000"]} = MemberApiSimulator.post_get_company_prefixes(%{})

    assert {:ok, [%{"gln" => "6160000000023"}]} =
             MemberApiSimulator.post_search_glns(%{"query" => "warehouse"})

    assert {:ok, %{plan: "sandbox"}} = MemberApiSimulator.post_serialisation_balance(%{})
  end
end
