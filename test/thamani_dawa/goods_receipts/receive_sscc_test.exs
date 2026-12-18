defmodule ThamaniDawa.GoodsReceipts.ReceiveSsccTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.BatchesFixtures
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GoodsReceipts.SsccContents
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.ProductsFixtures
  alias ThamaniDawa.Repo

  setup do
    organization = distributor_organization_fixture()
    site = warehouse_fixture(organization.id)
    user = distributor_user_fixture(%{organization_id: organization.id, site_id: site.id})
    origin = %{gln: Gln.generate!(), company: "Factory", address: "12 Industrial Road"}

    %{
      organization: organization,
      site: site,
      scope: Authorization.scope_for_user(user),
      origin: origin
    }
  end

  defp sscc do
    body =
      "0616" <> String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 13, "0")

    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  defp platform_pallet(serials_per_shipper) do
    maker = manufacturer_organization_fixture()

    pallet =
      Repo.insert!(%Pallet{
        organization_id: maker.id,
        code: sscc(),
        from_gln: Gln.generate!(),
        from_company_name: "Factory",
        from_address: "12 Industrial Road"
      })

    shippers =
      Enum.map(serials_per_shipper, fn serials ->
        maker.id
        |> pallet_ready_shipper_fixture()
        |> Ecto.Changeset.change(packed_serials: serials, manufacturer_pallet_id: pallet.id)
        |> Repo.update!()
      end)

    {pallet, shippers}
  end

  describe "SsccContents.resolve/2" do
    test "reads a platform pallet with its shippers and serials" do
      {pallet, shippers} = platform_pallet([["A1", "A2"], ["B1", "B2", "B3"]])

      assert {:ok, contents} = SsccContents.resolve(pallet.code)
      assert contents.kind == :pallet
      assert contents.source == :platform
      assert Enum.map(contents.cases, & &1.sscc) == Enum.map(shippers, & &1.code)
      assert SsccContents.unit_count(contents) == 5
    end

    test "falls back to GS1 contents, with no shipper level" do
      code = sscc()
      gtin = BatchesFixtures.unique_gtin()

      MemberApiStub.put_contents(code, [
        %{
          "gtin" => gtin,
          "name" => "Amoxil",
          "batches" => [
            %{
              "batch" => "LOTG",
              "expiry_date" => Date.to_iso8601(Date.add(Date.utc_today(), 400)),
              "serials" => [%{"serial" => "S1"}, %{"serial" => "S2"}]
            }
          ]
        }
      ])

      assert {:ok, contents} = SsccContents.resolve(code)
      assert contents.kind == :unit
      assert contents.source == :gs1
      assert contents.cases == []
      assert [%{batch_no: "LOTG", serials: ["S1", "S2"]}] = contents.lines
    end

    test "reads a GS1 pallet's shippers, then each shipper's serials" do
      pallet = sscc()
      [first, second] = [sscc(), sscc()]
      gtin = BatchesFixtures.unique_gtin()

      products = fn serial ->
        [
          %{
            "gtin" => gtin,
            "name" => "Amoxil",
            "batches" => [
              %{
                "batch" => "LOTP",
                "expiry_date" => Date.to_iso8601(Date.add(Date.utc_today(), 400)),
                "serials" => [%{"serial" => serial}]
              }
            ]
          }
        ]
      end

      MemberApiStub.put_pallet(pallet, [first, second])
      MemberApiStub.put_contents(first, products.("P1"))
      MemberApiStub.put_contents(second, products.("P2"))

      assert {:ok, contents} = SsccContents.resolve(pallet)
      assert contents.kind == :pallet
      assert contents.source == :gs1
      assert Enum.map(contents.cases, & &1.sscc) == [first, second]
      assert SsccContents.unit_count(contents) == 2
    end

    test "reports unknown and malformed SSCCs" do
      assert {:error, :not_found} = SsccContents.resolve(sscc())
      assert {:error, :invalid} = SsccContents.resolve("123")
    end
  end

  describe "receive_sscc/4" do
    test "keeps the pallet and its shippers and records every serial", ctx do
      {pallet, [first, second]} = platform_pallet([["A1", "A2"], ["B1", "B2", "B3"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)

      assert {:ok, receipt} =
               GoodsReceipts.receive_sscc(ctx.scope, ctx.site, contents, ctx.origin)

      refute receipt.needs_review

      top = Repo.get_by!(LogisticUnit, organization_id: ctx.organization.id, sscc: pallet.code)
      assert top.kind == :pallet

      cases =
        Repo.all(from u in LogisticUnit, where: u.parent_logistic_unit_id == ^top.id)

      assert cases |> Enum.map(& &1.sscc) |> Enum.sort() == Enum.sort([first.code, second.code])

      serials = Repo.all(from s in StockSerial, where: s.goods_receipt_id == ^receipt.id)
      assert length(serials) == 5
      assert Enum.all?(serials, &(&1.status == :in_stock and &1.site_id == ctx.site.id))

      second_case = Enum.find(cases, &(&1.sscc == second.code))

      assert serials |> Enum.filter(&(&1.logistic_unit_id == second_case.id)) |> length() == 3

      batches = Repo.all(from b in Batch, where: b.goods_receipt_id == ^receipt.id)
      assert batches |> Enum.map(& &1.quantity) |> Enum.sum() == 5
    end

    test "refuses an SSCC the sender addressed to another GLN", ctx do
      {other, [loose]} = platform_pallet([["W1", "W2"]])

      Repo.update!(
        Ecto.Changeset.change(loose, manufacturer_pallet_id: nil, to_gln: "6164003000024")
      )

      Repo.delete!(other)
      {:ok, contents} = SsccContents.resolve(loose.code)

      assert contents.destination_gln == "6164003000024"
      refute GoodsReceipts.addressed_to_site?(contents, ctx.site)

      assert {:error, {:wrong_destination, "6164003000024"}} =
               GoodsReceipts.receive_ssccs(ctx.scope, ctx.site, [contents], ctx.origin)
    end

    test "receives a pallet and a loose shipper as one receipt with one event", ctx do
      {pallet, _shippers} = platform_pallet([["M1", "M2"], ["M3"]])
      {other, [loose]} = platform_pallet([["L1", "L2"]])

      Repo.update!(
        Ecto.Changeset.change(loose, manufacturer_pallet_id: nil, to_gln: ctx.site.gln)
      )

      Repo.delete!(other)
      {:ok, pallet_contents} = SsccContents.resolve(pallet.code)
      {:ok, loose_contents} = SsccContents.resolve(loose.code)
      assert loose_contents.kind == :case

      assert {:ok, receipt} =
               GoodsReceipts.receive_ssccs(
                 ctx.scope,
                 ctx.site,
                 [pallet_contents, loose_contents],
                 ctx.origin
               )

      assert Repo.aggregate(
               from(s in StockSerial, where: s.goods_receipt_id == ^receipt.id),
               :count
             ) == 5

      assert [event] =
               Repo.all(
                 from e in ThamaniDawa.Epcis.OutboxEvent,
                   where: e.source_type == "goods_receipt" and e.source_id == ^receipt.id
               )

      assert length(event.payload["epcList"]) == 2

      assert {:error, :already_received} =
               GoodsReceipts.receive_ssccs(ctx.scope, ctx.site, [loose_contents], ctx.origin)
    end

    test "refuses a delivery that lists the same SSCC twice", ctx do
      {pallet, _shippers} = platform_pallet([["D1"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)

      assert {:error, :duplicate_sscc} =
               GoodsReceipts.receive_ssccs(ctx.scope, ctx.site, [contents, contents], ctx.origin)
    end

    test "refuses the same SSCC twice", ctx do
      {pallet, _shippers} = platform_pallet([["A1"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)

      assert {:ok, _receipt} =
               GoodsReceipts.receive_sscc(ctx.scope, ctx.site, contents, ctx.origin)

      assert {:error, :already_received} =
               GoodsReceipts.receive_sscc(ctx.scope, ctx.site, contents, ctx.origin)
    end

    test "needs an origin GLN", ctx do
      {pallet, _shippers} = platform_pallet([["A1"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)

      assert {:error, :origin_required} =
               GoodsReceipts.receive_sscc(ctx.scope, ctx.site, contents, %{gln: nil})
    end

    test "receives an expired batch as expired, out of stock", ctx do
      contents = %{
        sscc: sscc(),
        kind: :unit,
        source: :gs1,
        origin: nil,
        cases: [],
        lines: [
          %{
            gtin: BatchesFixtures.unique_gtin(),
            product_name: "Old",
            batch_no: "OLD",
            production_date: nil,
            expiry_date: Date.add(Date.utc_today(), -1),
            serials: ["X1"]
          }
        ]
      }

      assert {:ok, receipt} =
               GoodsReceipts.receive_sscc(ctx.scope, ctx.site, contents, ctx.origin)

      refute Repo.exists?(from s in StockSerial, where: s.organization_id == ^ctx.organization.id)

      assert [%Batch{status: :expired, quantity: 1}] =
               Repo.all(from b in Batch, where: b.goods_receipt_id == ^receipt.id)

      expired =
        Repo.one!(
          from e in ThamaniDawa.Epcis.OutboxEvent,
            where: e.organization_id == ^ctx.organization.id and e.event_type == "expired"
        )

      assert %{"bizStep" => "inspecting", "disposition" => "expired"} = expired.payload
      refute Map.has_key?(expired.payload, "bizTransactionList")
    end
  end

  describe "receive_counted/6" do
    test "posts good stock, marks damaged, and opens a missing discrepancy", ctx do
      {pallet, [shipper]} = platform_pallet([["C1", "C2", "C3", "C4", "C5"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)
      key = GoodsReceipts.line_key(shipper.code, 0)

      assert {:ok, receipt} =
               GoodsReceipts.receive_counted(ctx.scope, ctx.site, [contents], ctx.origin, %{
                 key => %{received: 4, damaged: 1}
               })

      assert [:unseen] ==
               Repo.all(
                 from s in StockSerial,
                   where: s.goods_receipt_id == ^receipt.id,
                   distinct: true,
                   select: s.status
               )

      assert Repo.aggregate(
               from(s in StockSerial, where: s.goods_receipt_id == ^receipt.id),
               :count
             ) == 5

      assert %LogisticUnit{short_count: 2} =
               Repo.get_by!(LogisticUnit,
                 sscc: shipper.code,
                 organization_id: ctx.organization.id
               )

      statuses =
        Repo.all(
          from b in Batch,
            where: b.goods_receipt_id == ^receipt.id,
            select: {b.status, b.quantity}
        )

      assert {:active, 3} in statuses
      assert {:damaged, 1} in statuses

      assert [%{quantity: 1, status: :open}] =
               Repo.all(
                 from d in GoodsReceipts.ReceivingDiscrepancy,
                   where: d.goods_receipt_id == ^receipt.id
               )
    end

    test "reports damage, theft and loss to PPB in the §4.4 format", ctx do
      {pallet, [shipper]} = platform_pallet([["P1", "P2", "P3", "P4", "P5"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)
      key = GoodsReceipts.line_key(shipper.code, 0)

      {:ok, receipt} =
        GoodsReceipts.receive_counted(ctx.scope, ctx.site, [contents], ctx.origin, %{
          key => %{received: 3, damaged: 1}
        })

      discrepancy =
        Repo.one!(
          from d in GoodsReceipts.ReceivingDiscrepancy, where: d.goods_receipt_id == ^receipt.id
        )

      {:ok, _} =
        GoodsReceipts.resolve_discrepancy(discrepancy, ctx.scope.user.id, %{
          "status" => "stolen",
          "quantity" => "1",
          "resolution_reference" => "OB 12/16 — night shift"
        })

      remainder =
        Repo.one!(
          from d in GoodsReceipts.ReceivingDiscrepancy,
            where: d.goods_receipt_id == ^receipt.id and d.status == :open
        )

      {:ok, _} =
        GoodsReceipts.resolve_discrepancy(remainder, ctx.scope.user.id, %{
          "status" => "lost",
          "resolution_reference" => "INC-0201"
        })

      events =
        Repo.all(
          from e in ThamaniDawa.Epcis.OutboxEvent,
            where:
              e.organization_id == ^ctx.organization.id and
                e.event_type in ["damaged", "stolen", "lost"]
        )
        |> Map.new(&{&1.event_type, &1.payload})

      assert %{"bizStep" => "inspecting", "disposition" => "damaged"} = events["damaged"]
      assert %{"bizStep" => "decommissioning", "disposition" => "stolen"} = events["stolen"]
      assert %{"bizStep" => "decommissioning", "disposition" => "inactive"} = events["lost"]

      for {_type, payload} <- events do
        assert [%{"type" => "cert", "bizTransaction" => "urn:epcglobal:cbv:bt:" <> ref}] =
                 payload["bizTransactionList"]

        assert ref =~ ~r/^\d+:[A-Za-z0-9._-]+$/
      end

      assert [%{"bizTransaction" => stolen_ref}] = events["stolen"]["bizTransactionList"]
      assert String.ends_with?(stolen_ref, ":OB-12-16-night-shift")
    end

    test "closes a partial shortfall as lost while the rest of the lot is in stock", ctx do
      {pallet, [shipper]} = platform_pallet([["E1", "E2", "E3"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)
      key = GoodsReceipts.line_key(shipper.code, 0)

      {:ok, receipt} =
        GoodsReceipts.receive_counted(ctx.scope, ctx.site, [contents], ctx.origin, %{
          key => %{received: 2, damaged: 0}
        })

      discrepancy =
        Repo.one!(
          from d in GoodsReceipts.ReceivingDiscrepancy, where: d.goods_receipt_id == ^receipt.id
        )

      assert {:ok, _} =
               GoodsReceipts.resolve_discrepancy(discrepancy, ctx.scope.user.id, %{
                 "status" => "lost",
                 "resolution_reference" => "INC-120"
               })

      [%{lines: [%{batch_no: batch_no}]}] = contents.cases

      statuses =
        Repo.all(
          from b in Batch,
            where: b.site_id == ^ctx.site.id and b.batch_no == ^batch_no,
            select: {b.status, b.quantity}
        )

      assert {:active, 2} in statuses
      assert {:inactive, 1} in statuses
    end

    test "closes part of a missing line and leaves the rest open", ctx do
      {pallet, [shipper]} = platform_pallet([["F1", "F2", "F3", "F4"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)
      key = GoodsReceipts.line_key(shipper.code, 0)

      {:ok, receipt} =
        GoodsReceipts.receive_counted(ctx.scope, ctx.site, [contents], ctx.origin, %{
          key => %{received: 2, damaged: 0}
        })

      [discrepancy] =
        Repo.all(
          from d in GoodsReceipts.ReceivingDiscrepancy, where: d.goods_receipt_id == ^receipt.id
        )

      assert {:ok, %{quantity: 1, status: :stolen}} =
               GoodsReceipts.resolve_discrepancy(discrepancy, ctx.scope.user.id, %{
                 "status" => "stolen",
                 "resolution_reference" => "OB 12/2026",
                 "quantity" => "1"
               })

      assert [{1, :open}, {1, :stolen}] ==
               Repo.all(
                 from d in GoodsReceipts.ReceivingDiscrepancy,
                   where: d.goods_receipt_id == ^receipt.id,
                   order_by: d.status,
                   select: {d.quantity, d.status}
               )
    end

    test "a found pack goes back into stock and off the shipper's shortfall", ctx do
      {pallet, [shipper]} = platform_pallet([["G1", "G2", "G3"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)
      key = GoodsReceipts.line_key(shipper.code, 0)

      {:ok, receipt} =
        GoodsReceipts.receive_counted(ctx.scope, ctx.site, [contents], ctx.origin, %{
          key => %{received: 2, damaged: 0}
        })

      [discrepancy] =
        Repo.all(
          from d in GoodsReceipts.ReceivingDiscrepancy, where: d.goods_receipt_id == ^receipt.id
        )

      assert {:ok, _} =
               GoodsReceipts.resolve_discrepancy(discrepancy, ctx.scope.user.id, %{
                 "status" => "found",
                 "resolution_reference" => ""
               })

      assert %Batch{quantity: 3, remaining_quantity: 3} =
               Repo.one!(
                 from b in Batch, where: b.goods_receipt_id == ^receipt.id and b.status == :active
               )

      assert %LogisticUnit{short_count: 0} =
               Repo.get_by!(LogisticUnit,
                 sscc: shipper.code,
                 organization_id: ctx.organization.id
               )
    end

    test "each receipt keeps its own damaged count when the lot was damaged before", ctx do
      gtin = BatchesFixtures.unique_gtin()

      contents = fn serials ->
        code = sscc()

        {code,
         %{
           sscc: code,
           kind: :case,
           source: :gs1,
           origin: nil,
           cases: [],
           lines: [
             %{
               gtin: gtin,
               product_name: "Lot",
               batch_no: "DMG1",
               production_date: nil,
               expiry_date: Date.add(Date.utc_today(), 300),
               serials: serials
             }
           ]
         }}
      end

      receipts =
        for serials <- [["H1", "H2"], ["H3", "H4"]] do
          {code, delivery} = contents.(serials)

          {:ok, receipt} =
            GoodsReceipts.receive_counted(ctx.scope, ctx.site, [delivery], ctx.origin, %{
              GoodsReceipts.line_key(code, 0) => %{received: 2, damaged: 1}
            })

          receipt
        end

      for receipt <- receipts do
        loaded = GoodsReceipts.get_receipt!(ctx.organization.id, receipt.id)
        assert [1] == for(i <- loaded.items, i.status == :damaged, do: i.quantity)
      end
    end

    test "refuses a count above what was expected", ctx do
      {pallet, [shipper]} = platform_pallet([["D1", "D2"]])
      {:ok, contents} = SsccContents.resolve(pallet.code)
      key = GoodsReceipts.line_key(shipper.code, 0)

      assert {:error, :invalid_count} =
               GoodsReceipts.receive_counted(ctx.scope, ctx.site, [contents], ctx.origin, %{
                 key => %{received: 3, damaged: 0}
               })
    end
  end

  describe "receive_manual/4 and review" do
    test "flags the receipt for review until it is marked reviewed", ctx do
      product = ProductsFixtures.product_fixture(%{organization_id: ctx.organization.id})

      entry = %{
        product_id: product.id,
        batch_no: "MAN1",
        expiry_date: Date.add(Date.utc_today(), 300),
        sscc: sscc(),
        serials: ["M1", "M2", ""]
      }

      assert {:ok, receipt} = GoodsReceipts.receive_manual(ctx.scope, ctx.site, entry, ctx.origin)
      assert receipt.needs_review
      assert GoodsReceipts.count_receipts_to_review(ctx.organization.id) == 1

      assert [%{id: id}] = GoodsReceipts.list_distributor_receipts(ctx.organization.id, :review)
      assert id == receipt.id

      assert {:ok, reviewed} = GoodsReceipts.mark_reviewed(ctx.scope, receipt)
      refute reviewed.needs_review
      assert GoodsReceipts.count_receipts_to_review(ctx.organization.id) == 0

      assert Repo.aggregate(
               from(s in StockSerial, where: s.goods_receipt_id == ^receipt.id),
               :count
             ) == 2
    end

    test "requires a catalogue product", ctx do
      entry = %{batch_no: "MAN1", expiry_date: Date.add(Date.utc_today(), 300), quantity: 5}

      assert {:error, :product_required} =
               GoodsReceipts.receive_manual(ctx.scope, ctx.site, entry, ctx.origin)
    end
  end
end
