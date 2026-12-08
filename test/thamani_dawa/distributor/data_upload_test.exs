defmodule ThamaniDawa.Distributor.DataUploadTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.Distributor.DataUpload

  test "parses the distributor template and keeps optional serials and SSCCs" do
    csv = """
    gtin,batch,production_date,expiry_date,serial,shipper_sscc
    06160000000000,B-1,2026-01-01,2028-01-01,S-1,
    06160000000000,B-2,2026-02-01,2028-02-01,,
    """

    assert {:ok, [serialized, batch_only]} = DataUpload.parse_csv(csv)
    assert serialized["serial"] == "S-1"
    assert serialized["shipper_sscc"] == ""
    assert batch_only["serial"] == ""
  end

  test "reports missing columns and invalid rows before any API call" do
    assert {:error, [message]} = DataUpload.parse_csv("gtin,batch\n0616,B-1\n")
    assert message =~ "Missing columns"

    csv = """
    gtin,batch,production_date,expiry_date,serial,shipper_sscc
    ,B-1,01/01/2026,2028-01-01,serial with spaces,
    """

    assert {:error, errors} = DataUpload.parse_csv(csv)
    assert Enum.any?(errors, &String.contains?(&1, "gtin is required"))
    assert Enum.any?(errors, &String.contains?(&1, "production_date must use YYYY-MM-DD"))
    assert Enum.any?(errors, &String.contains?(&1, "serial must be"))
  end

  test "template has the documented columns" do
    csv = DataUpload.template() |> IO.iodata_to_binary()

    [headers | _] =
      NimbleCSV.RFC4180.parse_string(csv, skip_headers: false)

    assert headers == ~w(gtin batch production_date expiry_date serial shipper_sscc pallet_sscc
                         from_gln from_company_name from_address from_po_box
                         to_gln to_company_name to_address to_po_box)

    assert {:ok, [row]} = DataUpload.parse_csv(csv)
    assert row["shipper_sscc"] == "061600000000000012"
    assert row["pallet_sscc"] == "061600000000000029"
  end
end
