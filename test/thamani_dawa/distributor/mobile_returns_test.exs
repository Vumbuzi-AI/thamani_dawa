defmodule ThamaniDawa.Distributor.MobileReturnsTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.CustomerReturns
  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor.{MobileReturns, Shipment, ShipmentItem, Shipper}
  alias ThamaniDawa.Repo

  setup do
    org = distributor_organization_fixture()
    site = warehouse_fixture(org.id)
    other_site = warehouse_fixture(org.id)
    user = distributor_user_fixture(%{organization_id: org.id, site_id: site.id})

    mobile =
      mobile_user_fixture(org.id, %{
        "site_id" => site.id,
        "capabilities" => [Catalog.key_string(:dist_returns)]
      })

    product = product_fixture(%{organization_id: org.id})
    batch = received_unit_fixture(org.id, site.id, user.id, %{product: product})
    serial = "RET#{System.unique_integer([:positive])}"
    customer_site = destination_fixture(org.id)

    {:ok, customer} =
      Customers.create_customer(
        org.id,
        %{
          "name" => "Pharmacy",
          "gln" => customer_site.gln,
          "customer_type" => "pharmacy"
        },
        site.id
      )

    shipment =
      Repo.insert!(%Shipment{
        organization_id: org.id,
        origin_site_id: site.id,
        origin_gln: site.gln,
        destination_gln: customer_site.gln,
        reference: "RET#{System.unique_integer([:positive])}",
        order_number: "PO-RET",
        status: "approved"
      })

    shipper =
      Repo.insert!(%Shipper{
        organization_id: org.id,
        shipment_id: shipment.id,
        sequence: 1,
        name: "Return box"
      })

    line =
      Repo.insert!(%ShipmentItem{
        organization_id: org.id,
        shipment_id: shipment.id,
        shipper_id: shipper.id,
        raw_data_matrix: "raw",
        gtin: product.gtin,
        batch: batch.batch_no,
        serial: serial,
        expiry_date: batch.expiry_date,
        product_id: product.id,
        product_source: "catalogue",
        validation_status: "ok",
        scanned_at: DateTime.utc_now(:second)
      })

    stock =
      Repo.insert!(%StockSerial{
        organization_id: org.id,
        site_id: site.id,
        shipment_id: shipment.id,
        batch_id: batch.id,
        gtin: product.gtin,
        serial: serial,
        status: :shipped
      })

    %{
      org: org,
      site: site,
      other_site: other_site,
      mobile: mobile,
      product: product,
      batch: batch,
      customer: customer,
      shipment: shipment,
      shipment_line: line,
      stock: stock
    }
  end

  test "receives, inspects and completes exactly once with the mobile actor",
       %{
         mobile: mobile,
         site: site,
         customer: customer,
         shipment: shipment,
         shipment_line: line,
         batch: batch,
         stock: stock
       } do
    create_attrs = %{
      "request_key" => Ecto.UUID.generate(),
      "customer_id" => customer.id,
      "shipment_id" => shipment.id,
      "reason" => "damaged"
    }

    assert {:ok, created} = MobileReturns.create(mobile, create_attrs)
    assert {:ok, retry} = MobileReturns.create(mobile, create_attrs)
    assert retry.id == created.id

    assert {:error, :idempotency_conflict} =
             MobileReturns.create(mobile, %{create_attrs | "reason" => "overstock"})

    assert created.created_by_mobile_user_id == mobile.id

    assert {:ok, added} =
             MobileReturns.add_item(mobile, created.id, %{"shipment_item_id" => line.id})

    assert [item] = added.items
    assert {:ok, received} = MobileReturns.receive(mobile, created.id)
    assert received.status == :received
    assert received.received_by_mobile_user_id == mobile.id

    assert {:ok, inspected_item} =
             MobileReturns.condition(mobile, created.id, item.id, "sellable")

    assert hd(inspected_item.items).condition == :sellable
    assert {:ok, inspected} = MobileReturns.inspect_return(mobile, created.id)
    assert inspected.inspected_by_mobile_user_id == mobile.id
    assert {:ok, completed} = MobileReturns.complete(mobile, created.id)
    assert completed.status == :completed
    assert completed.completed_by_mobile_user_id == mobile.id
    first_quantity = Repo.get!(ThamaniDawa.Batches.Batch, batch.id).quantity
    assert {:ok, same} = MobileReturns.complete(mobile, created.id)
    assert same.id == completed.id
    assert Repo.get!(ThamaniDawa.Batches.Batch, batch.id).quantity == first_quantity
    assert Repo.get!(StockSerial, stock.id).site_id == site.id
    assert Repo.get!(StockSerial, stock.id).status == :in_stock
  end

  test "rejects a return from another site and does not reassign an unshipped serial",
       %{
         mobile: mobile,
         other_site: other_site,
         customer: customer,
         shipment: shipment,
         stock: stock,
         shipment_line: line
       } do
    assert {:error, :not_assigned} =
             MobileReturns.create(mobile, %{
               "request_key" => Ecto.UUID.generate(),
               "site_id" => other_site.id,
               "customer_id" => customer.id
             })

    {:ok, created} =
      MobileReturns.create(mobile, %{
        "request_key" => Ecto.UUID.generate(),
        "customer_id" => customer.id,
        "shipment_id" => shipment.id
      })

    Repo.update!(Ecto.Changeset.change(stock, status: :in_stock))

    assert {:error, :serial_not_available} =
             MobileReturns.add_item(mobile, created.id, %{"shipment_item_id" => line.id})

    assert {:error, :not_found} =
             MobileReturns.add_item(mobile, created.id, %{
               "product_id" => line.product_id,
               "serial" => "invented",
               "batch_no" => line.batch,
               "expiry_date" => Date.to_iso8601(line.expiry_date)
             })
  end

  test "a serial cannot increase stock in two different completed returns",
       %{org: org, site: site, customer: customer, product: product, batch: batch} do
    attrs = %{"site_id" => site.id, "customer_id" => customer.id}
    serial = "DUPRET#{System.unique_integer([:positive])}"

    returns =
      Enum.map(1..2, fn _ ->
        {:ok, result} = CustomerReturns.create_return(org.id, attrs)

        {:ok, item} =
          CustomerReturns.add_item(result, %{
            "product_id" => product.id,
            "quantity" => 1,
            "batch_no" => batch.batch_no,
            "expiry_date" => batch.expiry_date,
            "serial" => serial
          })

        {:ok, received} = CustomerReturns.mark_received(result, nil)
        {:ok, _} = CustomerReturns.set_item_condition(item, "sellable")
        {:ok, inspected} = CustomerReturns.mark_inspected(received)
        inspected
      end)

    [first, second] = returns
    assert {:ok, _} = CustomerReturns.complete_return(org.id, first.id, nil)
    quantity = Repo.get!(ThamaniDawa.Batches.Batch, batch.id).quantity

    assert {:error, :already_returned} =
             CustomerReturns.complete_return(org.id, second.id, nil)

    assert Repo.get!(ThamaniDawa.Batches.Batch, batch.id).quantity == quantity
  end

  test "a damaged return is stored and cannot be returned again", ctx do
    assert_closed_return(ctx, "damaged", :damaged, :storage)
  end

  test "a quarantine return is stored and cannot be returned again", ctx do
    assert_closed_return(ctx, "quarantine", :quarantined, :quarantine)
  end

  defp assert_closed_return(
         %{
           mobile: mobile,
           site: site,
           customer: customer,
           shipment: shipment,
           shipment_line: line,
           batch: original,
           stock: stock
         },
         condition,
         batch_status,
         zone
       ) do
    attrs = %{
      "request_key" => Ecto.UUID.generate(),
      "customer_id" => customer.id,
      "shipment_id" => shipment.id,
      "reason" => "other"
    }

    assert {:ok, created} = MobileReturns.create(mobile, attrs)

    assert {:ok, added} =
             MobileReturns.add_item(mobile, created.id, %{"shipment_item_id" => line.id})

    assert [item] = added.items
    assert {:ok, _} = MobileReturns.receive(mobile, created.id)
    assert {:ok, _} = MobileReturns.condition(mobile, created.id, item.id, condition)
    assert {:ok, _} = MobileReturns.inspect_return(mobile, created.id)
    assert {:ok, completed} = MobileReturns.complete(mobile, created.id)
    assert completed.status == :completed

    stored = Repo.get!(Batch, hd(completed.items).batch_id)
    assert stored.status == batch_status
    assert stored.zone == zone
    assert stored.quantity == 1
    assert stored.id != original.id
    assert Repo.get!(Batch, original.id).quantity == original.quantity

    serial = Repo.get!(StockSerial, stock.id)
    assert serial.status == :returned
    assert serial.site_id == site.id
    assert serial.shipment_id == nil
    assert serial.batch_id == stored.id

    assert {:ok, same} = MobileReturns.complete(mobile, created.id)
    assert same.id == completed.id
    assert Repo.get!(Batch, stored.id).quantity == 1

    {:ok, second} =
      MobileReturns.create(mobile, %{
        "request_key" => Ecto.UUID.generate(),
        "customer_id" => customer.id,
        "shipment_id" => shipment.id
      })

    assert {:error, :serial_not_available} =
             MobileReturns.add_item(mobile, second.id, %{"shipment_item_id" => line.id})
  end
end
