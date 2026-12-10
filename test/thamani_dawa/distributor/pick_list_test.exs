defmodule ThamaniDawa.Distributor.PickListTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor

  alias ThamaniDawa.Distributor.{
    MobileApi,
    PickLine,
    Shipment,
    ShipmentItem,
    ShipmentJson,
    Shipper
  }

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

  describe "split_into_shippers/3" do
    defp lines(qtys), do: Enum.map(qtys, &%PickLine{gtin: @gtin_a, batch: "B#{&1}", quantity: &1})

    test "fills shippers by size, splitting lines that overflow" do
      split = Distributor.split_into_shippers(lines([30, 20]), "per_shipper", 20)

      assert Enum.map(split, &{&1.batch, &1.quantity, &1.shipper_number}) == [
               {"B30", 20, 1},
               {"B30", 10, 2},
               {"B20", 10, 2},
               {"B20", 10, 3}
             ]
    end

    test "spreads evenly over a number of shippers" do
      split = Distributor.split_into_shippers(lines([50]), "shippers", 3)
      assert Enum.map(split, &{&1.quantity, &1.shipper_number}) == [{17, 1}, {17, 2}, {16, 3}]
    end

    test "none clears shipper numbers and keep leaves them" do
      numbered = [%PickLine{gtin: @gtin_a, quantity: 2, shipper_number: 4}]
      assert [%{shipper_number: nil}] = Distributor.split_into_shippers(numbered, "none", nil)
      assert numbered == Distributor.split_into_shippers(numbered, "keep", nil)
    end
  end

  describe "plan_pick_list/4" do
    test "previews FEFO batches, errors and shippers" do
      stock = [
        %{
          gtin: @gtin_a,
          batch_no: "LATE",
          expiry_date: ~D[2030-01-01],
          packs: 40,
          product_name: "Amoxil"
        },
        %{
          gtin: @gtin_a,
          batch_no: "SOON",
          expiry_date: ~D[2029-01-01],
          packs: 10,
          product_name: "Amoxil"
        }
      ]

      plan =
        Distributor.plan_pick_list(
          stock,
          [
            %PickLine{gtin: @gtin_a, quantity: 30},
            %PickLine{gtin: @gtin_b, quantity: 1},
            %PickLine{gtin: @gtin_a, quantity: 50}
          ],
          "per_shipper",
          25
        )

      assert [first, missing, short] = plan.lines

      assert Enum.map(first.allocation, &{&1.batch_no, &1.quantity}) == [
               {"SOON", 10},
               {"LATE", 20}
             ]

      assert missing.error =~ "No stock"
      assert short.error =~ "Only 20"
      assert plan.total == 30
      assert Enum.map(plan.shippers, &{&1.number, &1.units}) == [{1, 25}, {2, 5}]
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

    test "saving with a split assigns shipper numbers", ctx do
      {:ok, updated} =
        Distributor.update_shipment(ctx.organization.id, ctx.user, ctx.shipment, %{
          "split_mode" => "per_shipper",
          "split_value" => "4",
          "pick_list" => %{"0" => %{"gtin" => ctx.product.gtin, "quantity" => "6"}}
        })

      assert Enum.map(updated.pick_list, &{&1.batch, &1.quantity, &1.shipper_number}) == [
               {"EARLY", 3, 1},
               {"LATE", 1, 1},
               {"LATE", 2, 2}
             ]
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

    test "prepare opens planned shippers by number and does not renumber", ctx do
      {:ok, shipment} =
        save(ctx, [
          %{
            "gtin" => ctx.product.gtin,
            "batch" => "LATE",
            "quantity" => "1",
            "shipper_number" => "1"
          },
          %{
            "gtin" => ctx.product.gtin,
            "batch" => "EARLY",
            "quantity" => "1",
            "shipper_number" => "2"
          }
        ])

      mobile = claim(ctx, shipment)
      {:ok, existing} = Distributor.create_shipper(mobile, shipment.id, %{name: "Already open"})

      assert {:ok, _} = Distributor.prepare_planned_shippers(mobile, shipment.id)
      assert {:ok, _} = Distributor.prepare_planned_shippers(mobile, shipment.id)

      rows =
        Repo.all(from s in Shipper, where: s.shipment_id == ^shipment.id, order_by: s.sequence)

      assert Enum.map(rows, & &1.sequence) == [1, 2]
      assert hd(rows).id == existing.id
      assert hd(rows).name == "Already open"
      assert List.last(rows).name == "Shipper 2"

      {:ok, json} = MobileApi.get_shipment(mobile, shipment.id)
      shipper_two = Enum.find(json.shippers, &(&1.sequence == 2))

      assert [%{batch: "EARLY", quantity: 1, packed: 0, remaining: 1, status: "short"}] =
               shipper_two.lines
    end

    test "prepare can open shipper 2 when shipper 1 does not exist yet", ctx do
      {:ok, shipment} =
        save(ctx, [
          %{
            "gtin" => ctx.product.gtin,
            "batch" => "EARLY",
            "quantity" => "1",
            "shipper_number" => "2"
          }
        ])

      mobile = claim(ctx, shipment)
      assert {:ok, _} = Distributor.prepare_planned_shippers(mobile, shipment.id)

      assert [%Shipper{sequence: 2}] =
               Repo.all(from s in Shipper, where: s.shipment_id == ^shipment.id)
    end

    test "scans are locked to the selected line, and a shipper without a plan stays open", ctx do
      other =
        ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: ctx.organization.id})

      other_unit =
        received_unit_fixture(ctx.organization.id, ctx.warehouse.id, ctx.user.id, %{
          product: other,
          batch_no: "LOTG"
        })

      extra = %{ctx.early | serial: "EXTRA#{System.unique_integer([:positive])}"}

      {:ok, shipment} =
        save(ctx, [
          %{
            "gtin" => ctx.product.gtin,
            "batch" => "EARLY",
            "quantity" => "1",
            "shipper_number" => "1"
          },
          %{
            "gtin" => other.gtin,
            "batch" => "LOTG",
            "quantity" => "1",
            "shipper_number" => "1"
          }
        ])

      mobile = claim(ctx, shipment)
      {:ok, _} = Distributor.prepare_planned_shippers(mobile, shipment.id)
      shipper = Repo.get_by!(Shipper, shipment_id: shipment.id, sequence: 1)
      early_line = %{"gtin" => ctx.product.gtin, "batch" => "EARLY"}

      assert {:error, :line_required} =
               Distributor.scan_item(mobile, shipper.id, %{
                 "raw_data_matrix" => data_matrix_for(ctx.early)
               })

      assert {:error, :wrong_line} =
               Distributor.scan_item(mobile, shipper.id, %{
                 "raw_data_matrix" => data_matrix_for(other_unit),
                 "line" => early_line
               })

      assert {:ok, _} =
               Distributor.scan_item(mobile, shipper.id, %{
                 "raw_data_matrix" => data_matrix_for(ctx.early),
                 "line" => early_line
               })

      assert {:error, :line_full} =
               Distributor.scan_item(mobile, shipper.id, %{
                 "raw_data_matrix" => data_matrix_for(extra),
                 "line" => early_line
               })

      assert {:error, :shipper_incomplete} = MobileApi.packing_slip(mobile, shipper.id)

      assert {:ok, _} =
               Distributor.scan_item(mobile, shipper.id, %{
                 "raw_data_matrix" => data_matrix_for(other_unit),
                 "line" => %{"gtin" => other.gtin, "batch" => "LOTG"}
               })

      {:ok, json} = MobileApi.get_shipment(mobile, shipment.id)

      refute Map.has_key?(json, :shipper_complete)

      scanned =
        ShipmentJson.with_active_line(json, shipper.id, %{"gtin" => other.gtin, "batch" => "LOTG"})

      assert scanned.active_line.status == "complete"
      assert scanned.active_line.packed == 1
      assert scanned.shipper_complete

      assert {:ok, slip} = MobileApi.packing_slip(mobile, shipper.id)
      assert slip.sscc == nil
      assert slip.mixed
      assert slip.note =~ "approved"
      assert slip.unit_count == 2
      assert Enum.map(slip.lines, & &1.packed) == [1, 1]

      plain = shipment_fixture(ctx.organization.id, ctx.user, %{warehouse: ctx.warehouse})
      packer = claim(ctx, plain)
      {:ok, loose} = Distributor.create_shipper(packer, plain.id, %{})

      assert {:ok, _} =
               Distributor.scan_item(packer, loose.id, %{
                 "raw_data_matrix" => data_matrix_for(extra)
               })
    end
  end

  defp claim(ctx, shipment) do
    caps =
      [:dist_view, :dist_shipment_prepare, :dist_shipment_dispatch]
      |> Enum.map(&ThamaniDawa.Authorization.Catalog.key_string/1)

    mobile = mobile_user_fixture(ctx.organization.id, %{"capabilities" => caps})
    {:ok, _} = Distributor.select_shipment(mobile, shipment.id)
    mobile
  end
end
