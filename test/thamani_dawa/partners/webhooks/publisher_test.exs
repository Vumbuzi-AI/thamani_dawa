defmodule ThamaniDawa.Partners.Webhooks.PublisherTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.{GoodsReceipts, Partners, Repo}
  alias ThamaniDawa.Partners.{DistributorFulfilment, Order, Webhooks}
  alias ThamaniDawa.Partners.Webhooks.Delivery

  describe "distributor" do
    setup do
      org = distributor_organization_fixture()
      user = distributor_user_fixture(%{organization_id: org.id})
      warehouse = warehouse_fixture(org.id)
      dest = destination_fixture(org.id)
      integration = integration_fixture(org.id, :distributor, [warehouse.id])
      endpoint = endpoint_fixture(integration, ["*"])

      %{
        org: org,
        user: user,
        warehouse: warehouse,
        dest: dest,
        integration: integration,
        endpoint: endpoint
      }
    end

    test "a new order notifies its integration and its shipments update it", ctx do
      item = received_unit_fixture(ctx.org.id, ctx.warehouse.id, ctx.user.id)

      params = %{
        "external_order_id" => "o1",
        "ship_from_gln" => ctx.warehouse.gln,
        "destination_gln" => ctx.dest.gln,
        "lines" => [%{"gtin" => item.gtin, "quantity" => 1}]
      }

      {:ok, {201, %{"data" => %{"id" => order_id}}, _}} =
        Order.create(ctx.integration, "order-1", params)

      assert [%{"data" => %{"id" => ^order_id, "state" => "open"}}] = payloads("order.created")

      # The same order under a new key is a replay, not a second order.
      {:ok, {200, _, _}} = Order.create(ctx.integration, "order-2", params)
      assert length(payloads("order.created")) == 1

      {:ok, {202, _, _}} =
        DistributorFulfilment.create(ctx.integration, "ship-1", order_id, %{
          "external_shipment_id" => "s1",
          "parcels" => [
            %{
              "external_parcel_id" => "p1",
              "items" => [%{"gtin" => item.gtin, "serial" => item.serial}]
            }
          ]
        })

      assert [%{"data" => %{"external_shipment_id" => "s1"}}] = payloads("shipment.created")
      assert [%{"data" => %{"state" => "in_progress"}}] = payloads("order.updated")
      # A Partner API shipment never also reports as a portal shipment.
      assert payloads("outbound_shipment.created") == []
    end

    test "portal shipments reach integrations at their origin site only", ctx do
      elsewhere = warehouse_fixture(ctx.org.id)
      other = integration_fixture(ctx.org.id, :distributor, [elsewhere.id], "elsewhere")
      other_endpoint = endpoint_fixture(other, ["outbound_shipment.created"])

      shipment = shipment_fixture(ctx.org.id, ctx.user, %{warehouse: ctx.warehouse})

      assert [%Delivery{endpoint_id: endpoint_id, payload: payload}] =
               Repo.all(from d in Delivery, where: d.event_type == "outbound_shipment.created")

      assert endpoint_id == ctx.endpoint.id
      refute endpoint_id == other_endpoint.id

      assert %{
               "id" => id,
               "source" => "distributor",
               "status" => "draft",
               "origin" => %{"gln" => gln}
             } = payload["data"]

      assert id == "distributor-#{shipment.id}"
      assert gln == ctx.warehouse.gln
    end

    test "endpoints that did not subscribe get nothing, and payloads are not built", ctx do
      Repo.delete!(ctx.endpoint)
      endpoint_fixture(ctx.integration, ["batch.created"])

      _shipment = shipment_fixture(ctx.org.id, ctx.user, %{warehouse: ctx.warehouse})
      assert Repo.all(Delivery) == []
    end

    test "a posted goods receipt sends receipt.created with its lines", ctx do
      {:ok, org} =
        ThamaniDawa.Organizations.update_organization_settings(ctx.org, %{
          gln: ThamaniDawa.Gln.generate!()
        })

      product = ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: org.id})

      supplier =
        ThamaniDawa.SuppliersFixtures.supplier_fixture(%{
          organization_id: org.id,
          gln: ThamaniDawa.Gln.generate!()
        })

      items = [
        %{
          attrs: %{
            "product_id" => product.id,
            "site_id" => ctx.warehouse.id,
            "supplier_id" => supplier.id,
            "gtin" => product.gtin,
            "batch_no" => "LOTWEB",
            "expiry_date" => "2028-12-31",
            "quantity" => "12",
            "sscc" => valid_sscc()
          }
        }
      ]

      key = Ecto.UUID.generate()

      assert {:ok, receipt} = GoodsReceipts.receive_delivery(org.id, ctx.user.id, items, key)

      assert [%{"data" => data}] = payloads("receipt.created")
      assert data["id"] == receipt.id
      assert data["site_ids"] == [ctx.warehouse.id]
      assert [%{"lot" => "LOTWEB", "quantity" => 12}] = data["lines"]

      # A retry of the same posting returns the receipt and sends nothing new.
      assert {:ok, _} = GoodsReceipts.receive_delivery(org.id, ctx.user.id, items, key)
      assert length(payloads("receipt.created")) == 1
    end
  end

  describe "manufacturer" do
    test "a new batch sends batch.created to manufacturer integrations" do
      org = manufacturer_organization_fixture()
      site = manufacturing_site_fixture(org.id)
      product = manufacturer_product_fixture(org.id)
      integration = integration_fixture(org.id, :manufacturer, [site.id])
      endpoint_fixture(integration, ["batch.created"])

      batch = manufacturer_batch_fixture(org.id, product.id)

      assert [%{"data" => data}] = payloads("batch.created")
      assert data["id"] == batch.id
      assert data["lot"] == batch.batch_no
      assert data["gtin"] == product.gtin
    end
  end

  describe "logistic units" do
    test "a packed shipper sends logistic_unit.packed once its packing event is queued" do
      org =
        manufacturer_organization_fixture()
        |> Ecto.Changeset.change(gln: ThamaniDawa.Gln.generate!())
        |> Repo.update!()

      site = manufacturing_site_fixture(org.id)
      product = manufacturer_product_fixture(org.id)
      integration = integration_fixture(org.id, :manufacturer, [site.id])
      endpoint_fixture(integration, ["logistic_unit.packed"])

      shipper = pallet_ready_shipper_fixture(org.id, batch: "LOTHOOK")

      batch =
        Repo.get_by!(ThamaniDawa.Manufacturing.Batch,
          organization_id: org.id,
          batch_no: "LOTHOOK"
        )

      assert {:ok, _event} =
               ThamaniDawa.Epcis.record_manufacturer_pack(org.id, product, shipper, [batch])

      assert [%{"data" => data}] = payloads("logistic_unit.packed")
      assert data["sscc"] == shipper.code
      assert data["kind"] == "shipper"
      assert [%{"lot" => "LOTHOOK"}] = data["lines"]
    end
  end

  defp integration_fixture(org_id, role, site_ids, namespace \\ "erp") do
    {:ok, integration} =
      Partners.create_integration(org_id, %{
        namespace: namespace,
        role: role,
        site_ids: site_ids,
        grants: ["webhooks:manage", "orders:write"]
      })

    integration
  end

  defp endpoint_fixture(integration, types) do
    {:ok, endpoint, _secret} =
      Webhooks.create_endpoint(integration, %{
        "url" => "https://#{integration.namespace}.example.com/hooks",
        "event_types" => types
      })

    endpoint
  end

  defp valid_sscc do
    base =
      "0614141" <>
        String.pad_leading(
          Integer.to_string(rem(System.unique_integer([:positive]), 10_000_000_000)),
          10,
          "0"
        )

    base <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(base))
  end

  defp payloads(type) do
    Repo.all(
      from d in Delivery,
        where: d.event_type == ^type,
        order_by: d.inserted_at,
        select: d.payload
    )
  end
end
