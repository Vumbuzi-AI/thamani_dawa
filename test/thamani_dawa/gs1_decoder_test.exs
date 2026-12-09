defmodule ThamaniDawa.GS1DecoderTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.GS1Decoder

  @gs <<29>>

  describe "parse/1" do
    test "decodes GTIN, dates, batch/lot and serial from a full element string" do
      data =
        "01" <>
          "00614141000012" <>
          "11" <> "240115" <> "17" <> "260228" <> "10" <> "LOT123A" <> @gs <> "21" <> "SN0001"

      assert {:ok, result} = GS1Decoder.parse(data)

      assert result == %{
               sscc: nil,
               gtin: "00614141000012",
               batch_no: "LOT123A",
               production_date: ~D[2024-01-15],
               expiry_date: ~D[2026-02-28],
               serial: "SN0001",
               gln: nil
             }
    end

    test "decodes the human-readable element string printed beside a DataMatrix" do
      data = "(01)05054563075352(10)BA234(11)261004(17)281031"

      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.gtin == "05054563075352"
      assert result.batch_no == "BA234"
      assert result.production_date == ~D[2026-10-04]
      assert result.expiry_date == ~D[2028-10-31]
    end

    test "accepts a GS1 DataMatrix AIM identifier and tab-mapped group separators" do
      data = "]d2010505456307535210BA234\t1126100417281031"

      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.gtin == "05054563075352"
      assert result.batch_no == "BA234"
      assert result.production_date == ~D[2026-10-04]
      assert result.expiry_date == ~D[2028-10-31]
    end

    test "decodes a GLN from AI 414" do
      assert {:ok, result} = GS1Decoder.parse("414" <> "0614141000005")
      assert result.gln == "0614141000005"
      assert result.gtin == nil
    end

    test "decodes an SSCC from AI 00" do
      assert {:ok, result} = GS1Decoder.parse("00" <> "006141411234567890")
      assert result.sscc == "006141411234567890"
      assert result.gtin == nil
    end

    test "extract_sscc/1 tolerates unknown AIs on a logistics label" do
      data =
        @gs <>
          "00" <>
          "061600011295829783" <>
          @gs <>
          "402" <>
          "PO-2026-SSCC-DISCREPANCY" <>
          @gs <>
          "37" <>
          "10"

      assert {:error, {:unrecognized_ai, _}} = GS1Decoder.parse(data)
      assert {:ok, "061600011295829783"} = GS1Decoder.extract_sscc(data)
    end

    test "parses an SSCC (AI 00) followed by another AI" do
      data = "00" <> "006141411234567890" <> "01" <> "00614141000012"

      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.sscc == "006141411234567890"
      assert result.gtin == "00614141000012"
    end

    test "reads the SSCC from a shipper label that also carries the unit count" do
      data =
        @gs <>
          "00" <>
          "006141411234567890" <>
          @gs <>
          "01" <>
          "00614141000012" <>
          "10" <>
          "LOT123A" <>
          @gs <>
          "17" <>
          "260228" <>
          @gs <>
          "11" <>
          "240115" <>
          @gs <>
          "37" <>
          "5" <>
          @gs

      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.sscc == "006141411234567890"
      assert result.gtin == "00614141000012"
      assert result.batch_no == "LOT123A"
      assert result.expiry_date == ~D[2026-02-28]
      assert result.production_date == ~D[2024-01-15]
    end

    test "reads an SSCC from the parenthesized logistics label" do
      data = "(00)006141411234567890(02)00614141000012(10)LOT123A(17)260228(37)5(400)PO-1"

      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.sscc == "006141411234567890"
      assert result.gtin == nil
      assert result.batch_no == "LOT123A"
    end

    test "errors when an SSCC (AI 00) is truncated or non-numeric" do
      assert {:error, {:invalid_length, "00"}} = GS1Decoder.parse("00" <> "123")
      assert {:error, {:invalid_digits, _}} = GS1Decoder.parse("00" <> "00614141123456789A")
    end

    test "parses a GLN (AI 414) followed by another fixed-length AI" do
      data = "414" <> "0614141000005" <> "01" <> "00614141000012"

      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.gln == "0614141000005"
      assert result.gtin == "00614141000012"
    end

    test "a variable-length field mid-string is terminated by the GS separator" do
      data = "10" <> "ABC" <> @gs <> "01" <> "00614141000012"
      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.batch_no == "ABC"
      assert result.gtin == "00614141000012"
    end

    test "a variable-length field runs to the end of the string when it's last" do
      assert {:ok, result} = GS1Decoder.parse("21" <> "SERIAL-XYZ")
      assert result.serial == "SERIAL-XYZ"
    end

    test "strips a leading FNC1/group-separator byte" do
      assert {:ok, result} = GS1Decoder.parse(@gs <> "01" <> "00614141000012")
      assert result.gtin == "00614141000012"
    end

    test "day 00 means the last day of the month" do
      assert {:ok, result} = GS1Decoder.parse("17" <> "260200")
      assert result.expiry_date == ~D[2026-02-28]
    end

    test "applies the GS1 century pivot to two-digit years" do
      assert {:ok, %{production_date: ~D[2026-01-01]}} = GS1Decoder.parse("11" <> "260101")
      assert {:ok, %{production_date: ~D[2049-01-01]}} = GS1Decoder.parse("11" <> "490101")
      assert {:ok, %{production_date: ~D[1950-01-01]}} = GS1Decoder.parse("11" <> "500101")
      assert {:ok, %{production_date: ~D[1999-01-01]}} = GS1Decoder.parse("11" <> "990101")
    end

    test "errors on an AI this system doesn't handle" do
      assert {:error, {:unrecognized_ai, _rest}} = GS1Decoder.parse("99" <> "ABC")
    end

    test "errors when a fixed-length AI is truncated" do
      assert {:error, {:invalid_length, "01"}} = GS1Decoder.parse("01" <> "123")
    end

    test "errors on an invalid date" do
      assert {:error, {:invalid_date, _}} = GS1Decoder.parse("17" <> "261340")
    end

    test "errors on invalid day-00 date components" do
      assert {:error, {:invalid_date, _}} = GS1Decoder.parse("17" <> "261300")
    end

    test "errors when the GTIN isn't numeric" do
      assert {:error, {:invalid_digits, _}} = GS1Decoder.parse("01" <> "0061414100001A")
    end

    test "errors when a GLN (AI 414) is truncated" do
      assert {:error, {:invalid_length, "414"}} = GS1Decoder.parse("414" <> "123")
    end

    test "errors when a GLN isn't numeric" do
      assert {:error, {:invalid_digits, _}} = GS1Decoder.parse("414" <> "061414100000A")
    end

    test "GLN parse returns an error for invalid input (length or digits)" do
      result = GS1Decoder.parse("414" <> "06141A")

      case result do
        {:error, {:invalid_length, "414"}} -> assert true
        {:error, {:invalid_digits, _}} -> assert true
        other -> flunk("Unexpected parse result: #{inspect(other)}")
      end
    end

    test "empty input returns the expected GS1 keys with nil values" do
      assert {:ok, result} = GS1Decoder.parse("")

      assert result == %{
               sscc: nil,
               gtin: nil,
               batch_no: nil,
               production_date: nil,
               expiry_date: nil,
               serial: nil,
               gln: nil
             }

      assert MapSet.new(Map.keys(result)) ==
               MapSet.new([
                 :sscc,
                 :gtin,
                 :batch_no,
                 :production_date,
                 :expiry_date,
                 :serial,
                 :gln
               ])
    end

    test "an AI present but with no value decodes to an empty string, not an error" do
      assert {:ok, result} = GS1Decoder.parse("10")
      assert result.batch_no == ""
    end

    test "an empty variable-length AI is empty when terminated by a GS separator" do
      assert {:ok, result} = GS1Decoder.parse("10" <> @gs)
      assert result.batch_no == ""
    end

    test "fixed-length AI with no value returns invalid_length" do
      assert {:error, {:invalid_length, "01"}} = GS1Decoder.parse("01")
    end

    test "when an AI appears twice, the later occurrence wins" do
      data = "01" <> "00614141000012" <> "01" <> "00614141000029"
      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.gtin == "00614141000029"
    end

    test "duplicate variable-length AI entries overwrite earlier values" do
      data = "10" <> "FIRST" <> @gs <> "10" <> "SECOND"
      assert {:ok, result} = GS1Decoder.parse(data)
      assert result.batch_no == "SECOND"
    end
  end

  describe "split/1" do
    test "splits raw codes joined by a group separator when an AI repeats" do
      data =
        "0106164005056647" <>
          "10LOT" <>
          <<29>> <> "21AAA" <> <<29>> <> "0106164005056647" <> "10LOT" <> <<29>> <> "21BBB"

      assert [first, second] = GS1Decoder.split(data)
      assert {:ok, %{serial: "AAA"}} = GS1Decoder.parse(first)
      assert {:ok, %{serial: "BBB"}} = GS1Decoder.parse(second)
    end

    test "splits parenthesized codes and symbology-prefixed codes" do
      assert [a, b] = GS1Decoder.split("(01)06164005056647(21)AAA(01)06164005056647(21)BBB")
      assert {:ok, %{serial: "AAA"}} = GS1Decoder.parse(a)
      assert {:ok, %{serial: "BBB"}} = GS1Decoder.parse(b)

      assert [_, _] = GS1Decoder.split("]d2010616400505664721AAA]d2010616400505664721BBB")
    end

    test "keeps a single code whole and splits typed serials" do
      data = "0106164005056647" <> "10LOT" <> <<29>> <> "21AAA"
      assert GS1Decoder.split(data) == [data]

      assert GS1Decoder.split("(00)261640050560030273(01)06164005056647(37)10") == [
               "(00)261640050560030273(01)06164005056647(37)10"
             ]

      assert GS1Decoder.split("AAA\nBBB") == ["AAA", "BBB"]
    end
  end
end
