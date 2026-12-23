defmodule ThamaniDawa.Distributor.MobileApiImportTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Batches
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.MobileApi
  alias ThamaniDawa.Distributor.ShipmentItem
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Repo

  setup do
    organization = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: organization.id})
    warehouse = warehouse_fixture(organization.id)
    destination = destination_fixture(organization.id)

    %{organization: organization, user: user, warehouse: warehouse, destination: destination}
  end

  test "inbound SSCC resolves serialized GS1 contents without a saved shipment item", ctx do
    sscc = "261640050560029314"

    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    dist_caps =
      [:distributor]
      |> Catalog.mobile_capability_entries()
      |> Enum.map(&Catalog.key_string(&1.key))

    packer =
      mobile_user_fixture(ctx.organization.id, %{
        "site_id" => ctx.warehouse.id,
        "capabilities" => dist_caps
      })

    {:ok, _} = Distributor.select_shipment(packer, shipment.id)

    {:ok, local_shipper} =
      Distributor.create_shipper(packer, shipment.id, %{name: "GS1 case label"})

    Repo.update!(Ecto.Changeset.change(local_shipper, sscc: sscc))

    MemberApiStub.put_contents(sscc, [
      %{
        "gtin" => "6164005056425",
        "name" => "CerealBox",
        "batches" => [
          %{
            "batch" => "666999",
            "production_date" => "2026-12-02",
            "expiry_date" => "2033-12-08",
            "serials" => [%{"serial" => "bVRtaTZhYUR2NENU"}]
          }
        ]
      }
    ])

    mobile_user =
      mobile_user_fixture(ctx.organization.id, %{
        "site_id" => ctx.warehouse.id,
        "capabilities" => dist_caps
      })

    assert {:ok, resolved} = MobileApi.resolve_inbound_sscc(mobile_user, sscc)
    assert resolved.sscc == sscc
    assert resolved.unit_count == 1
    assert [%{serial: "bVRtaTZhYUR2NENU", batch: "666999"}] = resolved.items

    MemberApiStub.reset()

    assert {:ok, receipt} =
             MobileApi.receive_sealed_shipper(mobile_user, sscc, Ecto.UUID.generate())

    assert receipt.sscc == sscc
    assert is_binary(receipt.number)
  end

  test "import_stock_sscc loads on-hand serials from a received case SSCC", ctx do
    sscc = "061600011295829783"
    serials = ["SN-DISC-1", "SN-DISC-2", "SN-DISC-3"]

    product = received_unit_fixture(ctx.organization.id, ctx.warehouse.id, ctx.user.id).product

    {:ok, batch} =
      Batches.create_batch(ctx.organization.id, %{
        "product_id" => product.id,
        "site_id" => ctx.warehouse.id,
        "gtin" => product.gtin,
        "batch_no" => "LOTDISCSRC",
        "manufacture_date" => ~D[2026-01-01],
        "expiry_date" => Date.add(Date.utc_today(), 365),
        "quantity" => length(serials),
        "remaining_quantity" => length(serials),
        "serials" => serials,
        "sscc" => sscc,
        "cost_per_unit" => "10.00"
      })

    {:ok, _} = Batches.receive_batch(batch, ctx.user.id)

    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    dist_caps =
      [:distributor]
      |> Catalog.mobile_capability_entries()
      |> Enum.map(&Catalog.key_string(&1.key))

    mobile_user =
      mobile_user_fixture(ctx.organization.id, %{
        "site_id" => ctx.warehouse.id,
        "capabilities" => dist_caps
      })

    {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)

    assert {:ok, json} = MobileApi.import_stock_sscc(mobile_user, shipment.id, sscc)

    imported_shipper = Enum.find(json[:shippers], &(&1.name == "Imported case"))
    assert imported_shipper
    assert imported_shipper.unit_count == 3

    item_count =
      Repo.aggregate(from(i in ShipmentItem, where: i.shipment_id == ^shipment.id), :count)

    assert item_count == 3
  end

  test "import_stock_sscc keeps every serial on a case whose batch also has serial set", ctx do
    sscc = unique_sscc()
    first_serial = "SN-CASE-1"
    serials = [first_serial, "SN-CASE-2"]

    product = received_unit_fixture(ctx.organization.id, ctx.warehouse.id, ctx.user.id).product

    {:ok, unit} =
      %LogisticUnit{}
      |> LogisticUnit.changeset(%{
        organization_id: ctx.organization.id,
        sscc: sscc,
        kind: :case,
        source: :inbound,
        site_id: ctx.warehouse.id
      })
      |> Repo.insert()

    {:ok, batch} =
      Batches.create_batch(ctx.organization.id, %{
        "product_id" => product.id,
        "site_id" => ctx.warehouse.id,
        "gtin" => product.gtin,
        "batch_no" => "LOTCASEBOTH",
        "serial" => first_serial,
        "manufacture_date" => ~D[2026-01-01],
        "expiry_date" => Date.add(Date.utc_today(), 365),
        "quantity" => length(serials),
        "remaining_quantity" => length(serials),
        "serials" => serials,
        "sscc" => sscc,
        "logistic_unit_id" => unit.id,
        "cost_per_unit" => "10.00"
      })

    {:ok, _} = Batches.receive_batch(batch, ctx.user.id)

    shipment =
      shipment_fixture(ctx.organization.id, ctx.user, %{
        warehouse: ctx.warehouse,
        destination: ctx.destination
      })

    dist_caps =
      [:distributor]
      |> Catalog.mobile_capability_entries()
      |> Enum.map(&Catalog.key_string(&1.key))

    mobile_user =
      mobile_user_fixture(ctx.organization.id, %{
        "site_id" => ctx.warehouse.id,
        "capabilities" => dist_caps
      })

    {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)

    assert {:ok, json} = MobileApi.import_stock_sscc(mobile_user, shipment.id, sscc)

    imported_shipper = Enum.find(json[:shippers], &(&1.name == "Imported case"))
    assert imported_shipper.unit_count == 2
    assert Enum.sort(Enum.map(imported_shipper.items, & &1.serial)) == serials
  end

  describe "shippers sharing a batch" do
    setup ctx do
      product =
        ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: ctx.organization.id})

      line = fn serials ->
        %{
          gtin: product.gtin,
          product_name: "Amoxil",
          batch_no: "LOTSHARED",
          production_date: ~D[2026-01-01],
          expiry_date: Date.add(Date.utc_today(), 400),
          serials: serials
        }
      end

      [first, second] = [unique_sscc(), unique_sscc()]

      contents = %{
        sscc: unique_sscc(),
        kind: :pallet,
        source: :platform,
        origin: nil,
        lines: [],
        cases: [
          %{sscc: first, lines: [line.(["A1", "A2"])]},
          %{sscc: second, lines: [line.(["B1", "B2", "B3"])]}
        ]
      }

      {:ok, _} =
        ThamaniDawa.GoodsReceipts.receive_sscc(
          ThamaniDawa.Authorization.scope_for_user(ctx.user),
          ctx.warehouse,
          contents,
          %{gln: ThamaniDawa.Gln.generate!(), company: "Factory"}
        )

      shipment =
        shipment_fixture(ctx.organization.id, ctx.user, %{
          warehouse: ctx.warehouse,
          destination: ctx.destination
        })

      dist_caps =
        [:distributor]
        |> Catalog.mobile_capability_entries()
        |> Enum.map(&Catalog.key_string(&1.key))

      packer =
        mobile_user_fixture(ctx.organization.id, %{
          "site_id" => ctx.warehouse.id,
          "capabilities" => dist_caps
        })

      {:ok, _} = Distributor.select_shipment(packer, shipment.id)

      %{
        first: first,
        second: second,
        pallet: contents.sscc,
        shipment: shipment,
        packer: packer,
        product: product
      }
    end

    test "each import brings in only that shipper's packs", ctx do
      assert {:ok, json} = MobileApi.import_stock_sscc(ctx.packer, ctx.shipment.id, ctx.first)
      assert serials(json) == [["A1", "A2"]]

      assert {:ok, json} = MobileApi.import_stock_sscc(ctx.packer, ctx.shipment.id, ctx.second)
      assert serials(json) == [["A1", "A2"], ["B1", "B2", "B3"]]
    end

    test "a pallet import keeps each shipper's packs apart", ctx do
      assert {:ok, json} = MobileApi.import_pallet_sscc(ctx.packer, ctx.shipment.id, ctx.pallet)
      assert serials(json) == [["A1", "A2"], ["B1", "B2", "B3"]]
    end

    test "more packs can be scanned into an imported shipper", ctx do
      {:ok, json} = MobileApi.import_stock_sscc(ctx.packer, ctx.shipment.id, ctx.first)
      [shipper] = json.shippers

      for serial <- ["B1", "B2"] do
        assert {:ok, _} =
                 Distributor.scan_item(ctx.packer, shipper.id, %{
                   "raw_data_matrix" => "01#{ctx.product.gtin}10LOTSHARED\u001d21#{serial}"
                 })
      end

      {:ok, json} = MobileApi.get_shipment(ctx.packer, ctx.shipment.id)
      assert serials(json) == [["A1", "A2", "B1", "B2"]]
    end

    test "a shipper whose packs have left stock brings in nothing", ctx do
      Repo.update_all(from(s in StockSerial, where: s.serial in ["A1", "A2"]),
        set: [status: :shipped]
      )

      assert {:error, _} = MobileApi.import_stock_sscc(ctx.packer, ctx.shipment.id, ctx.first)
    end

    defp serials(json) do
      json.shippers
      |> Enum.sort_by(& &1.sequence)
      |> Enum.map(fn shipper -> shipper.items |> Enum.map(& &1.serial) |> Enum.sort() end)
    end
  end

  defp unique_sscc do
    base =
      "0614141" <>
        ([:positive]
         |> System.unique_integer()
         |> rem(10_000_000_000)
         |> Integer.to_string()
         |> String.pad_leading(10, "0"))

    base <> Integer.to_string(Sscc.mod10_check_digit(base))
  end
end
