defmodule ThamaniDawa.Partners.ManifestCSVTest do
  use ExUnit.Case, async: true
  alias ThamaniDawa.Partners.ManifestCSV

  @header "external_order_id,external_shipment_id,external_parcel_id,ship_from_gln,destination_gln,sscc,scan,gtin,serial\r\n"

  test "preserves leading zeroes and handles CRLF, BOM and quoted cells" do
    csv =
      <<239, 187, 191>> <>
        @header <> "\"PO, 01\",S-1,P-1,0012345000019,0012345000026,,,00012345600012,00000042\r\n"

    assert {:ok, [%{"row" => 2, "errors" => [], "order" => order, "shipment" => shipment}]} =
             ManifestCSV.decode(csv)

    assert order["external_order_id"] == "PO, 01"
    assert order["ship_from_gln"] == "0012345000019"

    assert [%{"items" => [%{"gtin" => "00012345600012", "serial" => "00000042"}]}] =
             shipment["parcels"]
  end

  test "holds malformed or quantity-only shipments and preserves the logical row number" do
    csv = @header <> "O,S,P,0012345000019,0012345000026,,,00012345600012,\r\n"

    assert {:ok, [%{"errors" => [%{"row" => 2}]}]} = ManifestCSV.decode(csv)
    assert {:error, {:validation, "csv", _}} = ManifestCSV.decode("unexpected\r\na\r\n")
    assert {:error, {:validation, "csv", _}} = ManifestCSV.decode(<<255>>)
  end

  test "neutralizes formulas in exported cells" do
    body =
      ManifestCSV.result_csv([
        %{"row" => 2, "external_order_id" => "=1+1", "external_shipment_id" => "0004"}
      ])
      |> IO.iodata_to_binary()

    assert [_header, ["2", "'=1+1", "0004", "", "", ""]] =
             NimbleCSV.RFC4180.parse_string(body, skip_headers: false)
  end
end
