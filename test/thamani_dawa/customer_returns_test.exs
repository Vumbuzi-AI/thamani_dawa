defmodule ThamaniDawa.CustomerReturnsTest do
  use ThamaniDawa.DataCase, async: true

  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawa.Batches
  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.CustomerReturns
  alias ThamaniDawa.Customers
  alias ThamaniDawa.Epcis.OutboxEvent

  test "a sellable return of a batch still on the shelf tops that batch up" do
    org = distributor_organization_fixture()
    warehouse = warehouse_fixture(org.id)
    user = distributor_user_fixture(%{organization_id: org.id, site_id: warehouse.id})
    product = product_fixture(%{organization_id: org.id})
    expiry = Date.add(Date.utc_today(), 300)

    {:ok, batch} =
      Batches.create_batch(org.id, %{
        "product_id" => product.id,
        "site_id" => warehouse.id,
        "gtin" => product.gtin,
        "batch_no" => "LOTBACK",
        "expiry_date" => expiry,
        "quantity" => 3,
        "remaining_quantity" => 3,
        "zone" => :storage,
        "status" => :active
      })

    {:ok, customer} =
      Customers.create_customer(org.id, %{
        "name" => "Kisumu Pharmacy",
        "customer_type" => "pharmacy"
      })

    {:ok, customer_return} =
      CustomerReturns.create_return(org.id, %{
        "customer_id" => customer.id,
        "site_id" => warehouse.id,
        "reason" => "damaged"
      })

    {:ok, item} =
      CustomerReturns.add_item(customer_return, %{
        "product_id" => product.id,
        "quantity" => 2,
        "batch_no" => "LOTBACK",
        "expiry_date" => Date.to_iso8601(expiry)
      })

    {:ok, customer_return} = CustomerReturns.mark_received(customer_return, user.id)
    {:ok, _item} = CustomerReturns.set_item_condition(item, :sellable)
    {:ok, customer_return} = CustomerReturns.mark_inspected(customer_return)

    assert {:ok, completed} = CustomerReturns.complete_return(org.id, customer_return.id, user.id)
    assert completed.status == :completed

    assert Repo.get!(Batch, batch.id).remaining_quantity == 5

    assert [%OutboxEvent{status: "blocked"}] =
             Repo.all(
               from e in OutboxEvent,
                 where: e.source_type == "customer_return" and e.source_id == ^customer_return.id
             )
  end

  test "a return of serialised packs is reported to PPB with their SGTINs" do
    org = distributor_organization_fixture()
    warehouse = warehouse_fixture(org.id)
    user = distributor_user_fixture(%{organization_id: org.id, site_id: warehouse.id})
    product = product_fixture(%{organization_id: org.id})

    {:ok, customer} =
      Customers.create_customer(org.id, %{
        "name" => "Nakuru Pharmacy",
        "customer_type" => "pharmacy",
        "gln" => "6164000000010"
      })

    {:ok, customer_return} =
      CustomerReturns.create_return(org.id, %{
        "customer_id" => customer.id,
        "site_id" => warehouse.id,
        "reason" => "damaged"
      })

    {:ok, item} =
      CustomerReturns.add_item(customer_return, %{
        "product_id" => product.id,
        "quantity" => 1,
        "batch_no" => "LOTSER",
        "serial" => "SN-PPB-1",
        "expiry_date" => Date.to_iso8601(Date.add(Date.utc_today(), 300))
      })

    {:ok, customer_return} = CustomerReturns.mark_received(customer_return, user.id)
    {:ok, _item} = CustomerReturns.set_item_condition(item, :sellable)
    {:ok, customer_return} = CustomerReturns.mark_inspected(customer_return)
    {:ok, _completed} = CustomerReturns.complete_return(org.id, customer_return.id, user.id)

    assert [%OutboxEvent{} = event] =
             Repo.all(
               from e in OutboxEvent,
                 where: e.source_type == "customer_return" and e.source_id == ^customer_return.id
             )

    refute event.status == "blocked"
  end
end
