defmodule ThamaniDawa.Distributor.ShipmentImportTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Distributor.ShipmentImport

  @header Enum.join(ShipmentImport.columns(), ",")

  defp csv(rows), do: Enum.join([@header | rows], "\n")

  defp gs1_invoice_xlsx do
    strings =
      ~w(BREAKLVL OVERFLOW NOFACL NOMCLI RUECLI VILCLI NTELC1) ++
        [
          "1",
          "",
          "990230",
          "GOODLIFE HURLINGHAM TOTAL",
          "P.O.BOX 1852-00621",
          "NAIROBI",
          "0707505818"
        ] ++
        ["0", "0"]

    shared_strings =
      ~s|<?xml version="1.0"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">| <>
        Enum.map_join(strings, fn value -> ~s|<si><t>#{value}</t></si>| end) <> "</sst>"

    row = fn number, indexes ->
      cells =
        indexes
        |> Enum.with_index()
        |> Enum.map_join(fn {index, column} ->
          reference = <<?A + column>> <> Integer.to_string(number)
          ~s|<c r="#{reference}" t="s"><v>#{index}</v></c>|
        end)

      "<row r=\"#{number}\">#{cells}</row>"
    end

    worksheet =
      ~s|<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>| <>
        row.(1, 0..6) <>
        row.(2, 7..13) <>
        row.(3, [14, 8, 15, 8, 8, 8, 8]) <>
        "</sheetData></worksheet>"

    {:ok, {_filename, content}} =
      :zip.create(
        ~c"invoice.xlsx",
        [
          {~c"xl/sharedStrings.xml", shared_strings},
          {~c"xl/worksheets/sheet1.xml", worksheet}
        ],
        [:memory]
      )

    content
  end

  test "the template parses into grouped orders" do
    assert {:ok, orders} = ShipmentImport.preview(ShipmentImport.template(), "6160000000001")
    assert Enum.map(orders, & &1.order_number) == ["PO-1001", "PO-1002", "PO-1003"]
    assert [%{pick_count: 3, rows: [2, 3, 4]}, %{pick_count: 1}, %{pick_count: 0}] = orders
    assert Enum.at(orders, 1).attrs["destination_gln"] == "6164000000024"
  end

  test "requires a destination GLN in the GS1 invoice XLSX format" do
    assert {:ok, [order]} = ShipmentImport.preview_xlsx(gs1_invoice_xlsx(), "6160000000001")

    assert order.order_number == "990230"
    assert order.attrs["origin_gln"] == "6160000000001"
    assert order.destination == "—"
    assert "destination_gln: Choose a destination GLN" in order.errors
  end

  test "rejects malformed XLSX files" do
    assert {:error, :malformed_xlsx} = ShipmentImport.preview_xlsx("not a workbook", nil)
  end

  test "reports missing destination, bad pick lines and conflicting rows" do
    content =
      csv([
        "PO-1,,,06161234567890,,0,",
        "PO-2,,6164000000017,,LOT,5,",
        "PO-3,,6164000000017,,,,",
        "PO-3,,6164000000024,,,,"
      ])

    {:ok, [one, two, three]} = ShipmentImport.preview(content, "6160000000001")
    assert Enum.any?(one.errors, &(&1 =~ "destination"))
    assert Enum.any?(one.errors, &(&1 =~ "Pick line 1 quantity"))
    assert Enum.any?(two.errors, &(&1 =~ "pick_gtin is required"))
    assert Enum.any?(three.errors, &(&1 =~ "destination_gln differs"))
  end

  test "rejects files without an order_number column" do
    assert {:error, :missing_order_number_column} = ShipmentImport.preview("a,b\n1,2", nil)
    assert {:error, :empty_file} = ShipmentImport.preview(@header, nil)
  end

  test "creates valid orders and skips invalid ones" do
    organization = distributor_organization_fixture()

    user =
      distributor_user_fixture(%{organization_id: organization.id, roles: [:admin, :distributor]})

    warehouse = warehouse_fixture(organization.id)
    destination = destination_fixture(organization.id)
    scope = Authorization.scope_for_user(user)

    content =
      csv([
        "PO-OK,#{warehouse.gln},#{destination.gln},,, ,",
        "PO-NOSTOCK,#{warehouse.gln},#{destination.gln},06161234567890,,2,",
        "PO-ADDR,#{warehouse.gln},,,,,",
        "PO-BAD,#{warehouse.gln},,,,,"
      ])

    {:ok, orders} = ShipmentImport.preview(content, nil)
    result = ShipmentImport.import(scope, organization.id, user, orders)

    assert Enum.map(result.created, & &1.order_number) == ["PO-OK"]

    assert [
             %{order_number: "PO-NOSTOCK", errors: [stock_error]},
             %{order_number: "PO-ADDR", errors: address_errors},
             %{order_number: "PO-BAD"}
           ] =
             result.failed

    assert stock_error =~ "no stock at the origin site"
    assert "destination_gln: Choose a destination GLN" in address_errors
    assert hd(result.created).pick_list == []
  end
end
