defmodule ThamaniDawa.Distributor.SupplierReturnTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.ProductsFixtures

  setup do
    organization = distributor_organization_fixture()
    user = distributor_user_fixture(%{organization_id: organization.id})
    warehouse = warehouse_fixture(organization.id)
    supplier = destination_fixture(organization.id)
    product = ProductsFixtures.product_fixture(%{organization_id: organization.id})
    scope = Authorization.scope_for_user(user)

    %{
      organization: organization,
      user: user,
      scope: scope,
      warehouse: warehouse,
      supplier: supplier,
      product: product
    }
  end

  defp sscc do
    body =
      "0616" <> String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 13, "0")

    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  defp receive_shipper(ctx, serials) do
    contents = %{
      sscc: sscc(),
      kind: :case,
      source: :platform,
      origin: nil,
      cases: [],
      lines: [
        %{
          gtin: ctx.product.gtin,
          product_name: "Amoxil",
          batch_no: "LOTRT",
          production_date: ~D[2026-01-01],
          expiry_date: Date.add(Date.utc_today(), 400),
          serials: serials
        }
      ]
    }

    origin = %{gln: ctx.supplier.gln, company: ctx.supplier.name}
    {:ok, receipt} = GoodsReceipts.receive_sscc(ctx.scope, ctx.warehouse, contents, origin)
    {contents, receipt}
  end

  defp start_return(ctx, attrs) do
    Distributor.create_supplier_return(
      ctx.scope,
      ctx.organization.id,
      ctx.user,
      Map.merge(
        %{"site_id" => ctx.warehouse.id, "reason" => "damaged", "order_number" => "RMA-1"},
        attrs
      )
    )
  end

  defp pack_and_submit(ctx, shipment, ssccs) do
    mobile_user = mobile_user_fixture(ctx.organization.id)
    {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
    Enum.each(ssccs, &({:ok, _} = Distributor.add_unit(mobile_user, shipment.id, &1)))
    Distributor.submit_shipment(mobile_user, shipment.id)
  end

  test "a return against a receipt goes back to its sender under a new SSCC", ctx do
    {contents, receipt} = receive_shipper(ctx, ["RT1", "RT2"])

    assert {:ok, shipment} = start_return(ctx, %{"goods_receipt_id" => receipt.id})
    assert shipment.is_return
    assert shipment.destination_gln == ctx.supplier.gln
    assert shipment.return_reason == "damaged"

    assert {:ok, _} = pack_and_submit(ctx, shipment, [contents.sscc])
    assert {:ok, _} = Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id)
    assert {:ok, _} = Distributor.ship_shipment(ctx.organization.id, ctx.user, shipment.id)

    assert Repo.get_by!(LogisticUnit, organization_id: ctx.organization.id, sscc: contents.sscc).status ==
             :decommissioned

    assert Repo.get_by!(StockSerial, organization_id: ctx.organization.id, serial: "RT1").status ==
             :shipped

    shipping =
      Repo.one!(
        from e in OutboxEvent,
          where: e.organization_id == ^ctx.organization.id and e.event_type == "shipping"
      )

    assert shipping.payload["disposition"] =~ "returned"
    assert [%{id: id}] = Distributor.list_supplier_returns(ctx.organization.id)
    assert id == shipment.id
  end

  test "units from another receipt can't go back against this one", ctx do
    {_contents, receipt} = receive_shipper(ctx, ["A1"])
    {other, _other_receipt} = receive_shipper(ctx, ["B1"])

    {:ok, shipment} = start_return(ctx, %{"goods_receipt_id" => receipt.id})

    assert {:error, {:invalid, problems}} = pack_and_submit(ctx, shipment, [other.sscc])
    assert Enum.any?(problems, &(&1.code == :not_from_receipt))
  end

  test "needs a known reason, warehouse and receipt", ctx do
    assert {:error, :invalid_reason} = start_return(ctx, %{"reason" => "bored"})
    assert {:error, :site_not_found} = start_return(ctx, %{"site_id" => "0"})
    assert {:error, :receipt_not_found} = start_return(ctx, %{"goods_receipt_id" => "0"})

    assert {:ok, shipment} = start_return(ctx, %{"destination_gln" => ctx.supplier.gln})
    assert is_nil(shipment.goods_receipt_id)
  end
end
