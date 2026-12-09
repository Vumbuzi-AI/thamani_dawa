defmodule ThamaniDawa.Distributor.PickListTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.{PickLine, Shipment, ShipmentItem, Shipper}

  @gtin_a "06161234567890"
  @gtin_b "06169999999990"

  defp item(gtin, batch), do: %ShipmentItem{gtin: gtin, batch: batch, product_name: "Amoxil"}

  defp shipper(sequence, items), do: %Shipper{sequence: sequence, items: items}

  defp shipment(lines, shippers), do: %Shipment{pick_list: lines, shippers: shippers}

  describe "pick_list_check/1" do
    test "no pick list is always complete" do
      check = Distributor.pick_list_check(shipment([], [shipper(1, [item(@gtin_a, "A")])]))
      assert %{has_pick_list: false, complete: true, lines: [], unexpected: []} = check
    end

    test "counts by gtin and batch, any shipper" do
      lines = [%PickLine{gtin: @gtin_a, batch: "A", quantity: 2}]

      packed =
        shipment(lines, [shipper(1, [item(@gtin_a, "A")]), shipper(2, [item(@gtin_a, "A")])])

      assert %{complete: true, lines: [%{packed: 2, status: "complete"}]} =
               Distributor.pick_list_check(packed)

      short = shipment(lines, [shipper(1, [item(@gtin_a, "A")])])

      assert %{complete: false, lines: [%{packed: 1, status: "short"}]} =
               Distributor.pick_list_check(short)
    end

    test "per-shipper lines only count units in that shipper" do
      lines = [
        %PickLine{gtin: @gtin_a, batch: "A", quantity: 1, shipper_number: 1},
        %PickLine{gtin: @gtin_a, batch: "B", quantity: 1, shipper_number: 2}
      ]

      wrong =
        shipment(lines, [shipper(1, [item(@gtin_a, "B")]), shipper(2, [item(@gtin_a, "A")])])

      check = Distributor.pick_list_check(wrong)
      refute check.complete
      assert Enum.map(check.lines, & &1.status) == ["short", "short"]
      assert length(check.unexpected) == 2

      right =
        shipment(lines, [shipper(1, [item(@gtin_a, "A")]), shipper(2, [item(@gtin_a, "B")])])

      assert Distributor.pick_list_check(right).complete
    end

    test "flags over-packing and products not on the list" do
      lines = [%PickLine{gtin: @gtin_a, quantity: 1}]

      check =
        Distributor.pick_list_check(
          shipment(lines, [
            shipper(1, [item(@gtin_a, "A"), item(@gtin_a, "B"), item(@gtin_b, "C")])
          ])
        )

      assert [%{status: "over", packed: 2}] = check.lines
      assert [%{gtin: @gtin_b, batch: "C", count: 1}] = check.unexpected
    end
  end

  describe "saving a pick list" do
    setup do
      organization = distributor_organization_fixture()
      user = distributor_user_fixture(%{organization_id: organization.id})
      warehouse = warehouse_fixture(organization.id)
      product = ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: organization.id})

      ctx = %{organization: organization, user: user, warehouse: warehouse, product: product}

      late = stock(ctx, "LATE", 300, 5)
      early = stock(ctx, "EARLY", 30, 3)
      _expired = stock(ctx, "OLD", -5, 4)

      shipment = shipment_fixture(organization.id, user, %{warehouse: warehouse})
      Map.merge(ctx, %{shipment: shipment, late: late, early: early})
    end

    defp stock(ctx, batch_no, days, count) do
      batch =
        received_unit_fixture(ctx.organization.id, ctx.warehouse.id, ctx.user.id, %{
          product: ctx.product,
          batch_no: batch_no,
          expiry_date: Date.add(Date.utc_today(), max(days, 1))
        })

      batch =
        if days < 1,
          do:
            Repo.update!(
              Ecto.Changeset.change(batch, expiry_date: Date.add(Date.utc_today(), days))
            ),
          else: batch

      Repo.update!(
        Ecto.Changeset.change(batch, remaining_quantity: count, quantity: max(count, 1))
      )

      batch
    end

    defp save(ctx, lines) do
      pick_list =
        lines |> Enum.with_index() |> Map.new(fn {l, i} -> {Integer.to_string(i), l} end)

      Distributor.update_shipment(ctx.organization.id, ctx.user, ctx.shipment, %{
        "pick_list" => pick_list
      })
    end

    test "pick_stock lists batches at the origin, soonest expiry first", ctx do
      stock = Distributor.pick_stock(ctx.organization.id, ctx.warehouse.gln)
      assert Enum.map(stock, &{&1.batch_no, &1.packs}) == [{"OLD", 4}, {"EARLY", 3}, {"LATE", 5}]
    end

    test "a line without a batch is split FEFO, skipping expired stock", ctx do
      {:ok, updated} = save(ctx, [%{"gtin" => ctx.product.gtin, "quantity" => "6"}])

      assert [
               %PickLine{batch: "EARLY", quantity: 3, product_name: name},
               %PickLine{batch: "LATE", quantity: 3}
             ] = updated.pick_list

      assert is_binary(name)
    end

    test "FEFO accounts for stock already taken by earlier lines", ctx do
      {:ok, updated} =
        save(ctx, [
          %{"gtin" => ctx.product.gtin, "batch" => "EARLY", "quantity" => "2"},
          %{"gtin" => ctx.product.gtin, "quantity" => "2", "shipper_number" => "2"}
        ])

      assert [
               %PickLine{batch: "EARLY", quantity: 2},
               %PickLine{batch: "EARLY", quantity: 1, shipper_number: 2},
               %PickLine{batch: "LATE", quantity: 1, shipper_number: 2}
             ] = updated.pick_list
    end

    test "refuses more than is in stock, expired batches and unknown products", ctx do
      assert {:error, cs} = save(ctx, [%{"gtin" => ctx.product.gtin, "quantity" => "9"}])
      assert %{pick_list: [%{quantity: ["only 8 in date in stock"]}]} = errors_on(cs)

      assert {:error, cs} =
               save(ctx, [%{"gtin" => ctx.product.gtin, "batch" => "OLD", "quantity" => "1"}])

      assert %{pick_list: [%{batch: ["has expired"]}]} = errors_on(cs)

      assert {:error, cs} = save(ctx, [%{"gtin" => "06169999999990", "quantity" => "1"}])
      assert %{pick_list: [%{gtin: ["has no stock at the origin site"]}]} = errors_on(cs)
    end

    test "rejects malformed lines", ctx do
      assert {:error, changeset} = save(ctx, [%{"gtin" => "abc", "quantity" => "0"}])
      assert %{pick_list: [%{gtin: [_], quantity: [_]}]} = errors_on(changeset)
    end

    test "validate_shipment reports pick list mismatches", ctx do
      {:ok, shipment} = save(ctx, [%{"gtin" => ctx.product.gtin, "quantity" => "3"}])

      problems =
        shipment
        |> Map.put(:shippers, [])
        |> Distributor.validate_shipment()
        |> Enum.map(& &1.code)

      assert :pick_list_mismatch in problems
    end
  end
end
