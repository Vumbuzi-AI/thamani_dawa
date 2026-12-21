defmodule ThamaniDawa.Distributor.MobileSubmitRaceTest do
  use ExUnit.Case, async: false

  import Ecto.Query
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Batches.{Batch, StockSerial}
  alias ThamaniDawa.CustomerReturns.CustomerReturn
  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor.{MobileReturns, MobileUnits, Shipment, ShipmentItem, Shipper}
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Repo

  test "simultaneous customer-return submits do not double the return or the stock" do
    ctx = return_case()
    on_exit(fn -> purge([ctx.org.id, ctx.customer_site.organization_id]) end)

    attrs = %{
      "request_key" => Ecto.UUID.generate(),
      "customer_id" => ctx.customer.id,
      "shipment_id" => ctx.shipment.id,
      "reason" => "damaged"
    }

    assert [{:ok, first}, {:ok, second}] =
             race([
               fn -> MobileReturns.create(ctx.mobile, attrs) end,
               fn -> MobileReturns.create(ctx.mobile, attrs) end
             ])

    assert first.id == second.id

    conflict =
      race([
        fn ->
          MobileReturns.create(ctx.mobile, %{
            attrs
            | "request_key" => Ecto.UUID.generate(),
              "reason" => "wrong_item"
          })
        end,
        fn ->
          MobileReturns.create(ctx.mobile, %{attrs | "reason" => "overstock"})
        end
      ])

    assert Enum.count(conflict, &match?({:ok, _}, &1)) == 1
    assert {:error, :idempotency_conflict} in conflict

    Repo
    |> Sandbox.unboxed_run(fn ->
      assert Repo.aggregate(
               from(r in CustomerReturn, where: r.organization_id == ^ctx.org.id),
               :count
             ) == 2

      {:ok, created} =
        MobileReturns.create(ctx.mobile, %{
          "request_key" => Ecto.UUID.generate(),
          "customer_id" => ctx.customer.id,
          "shipment_id" => ctx.shipment.id
        })

      {:ok, added} =
        MobileReturns.add_item(ctx.mobile, created.id, %{"shipment_item_id" => ctx.line.id})

      {:ok, _} = MobileReturns.receive(ctx.mobile, created.id)
      {:ok, _} = MobileReturns.condition(ctx.mobile, created.id, hd(added.items).id, "damaged")
      {:ok, _} = MobileReturns.inspect_return(ctx.mobile, created.id)
      created.id
    end)
    |> then(fn return_id ->
      assert [{:ok, left}, {:ok, right}] =
               race([
                 fn -> MobileReturns.complete(ctx.mobile, return_id) end,
                 fn -> MobileReturns.complete(ctx.mobile, return_id) end
               ])

      assert left.id == right.id
      assert left.status == :completed
    end)

    Sandbox.unboxed_run(Repo, fn ->
      serial = Repo.get!(StockSerial, ctx.stock.id)
      assert serial.status == :returned
      stored = Repo.get!(Batch, serial.batch_id)
      assert stored.status == :damaged
      assert stored.zone == :storage
      assert stored.quantity == 1
    end)
  end

  test "simultaneous loose-unit posts keep a single receipt" do
    ctx = unit_case()
    on_exit(fn -> purge([ctx.distributor.id, ctx.manufacturer.id]) end)

    other = %{ctx.attrs | "posting_key" => Ecto.UUID.generate()}

    results =
      race([
        fn -> MobileUnits.post(ctx.user, ctx.attrs) end,
        fn -> MobileUnits.post(ctx.user, other) end
      ])

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert {:error, :already_received} in results

    Sandbox.unboxed_run(Repo, fn ->
      assert Repo.aggregate(
               from(r in GoodsReceipt, where: r.organization_id == ^ctx.distributor.id),
               :count
             ) == 1

      assert Repo.aggregate(
               from(s in StockSerial, where: s.organization_id == ^ctx.distributor.id),
               :count
             ) == 1
    end)
  end

  defp race(funs) do
    supervisor = start_supervised!({Task.Supervisor, name: nil}, id: make_ref())

    tasks =
      Enum.map(funs, fn fun ->
        Task.Supervisor.async_nolink(supervisor, fn ->
          Sandbox.unboxed_run(Repo, fn ->
            receive do
              :submit -> fun.()
            end
          end)
        end)
      end)

    Enum.each(tasks, &send(&1.pid, :submit))
    Task.await_many(tasks, 20_000)
  end

  defp return_case do
    Sandbox.unboxed_run(Repo, fn ->
      org = distributor_organization_fixture()
      site = warehouse_fixture(org.id)
      user = distributor_user_fixture(%{organization_id: org.id, site_id: site.id})

      mobile =
        mobile_user_fixture(org.id, %{
          "site_id" => site.id,
          "capabilities" => [Catalog.key_string(:dist_returns)]
        })

      product = ThamaniDawa.ProductsFixtures.product_fixture(%{organization_id: org.id})
      batch = received_unit_fixture(org.id, site.id, user.id, %{product: product})
      serial = "RACE#{System.unique_integer([:positive])}"
      customer_site = destination_fixture(org.id)

      {:ok, customer} =
        Customers.create_customer(
          org.id,
          %{"name" => "Pharmacy", "gln" => customer_site.gln, "customer_type" => "pharmacy"},
          site.id
        )

      shipment =
        Repo.insert!(%Shipment{
          organization_id: org.id,
          origin_site_id: site.id,
          origin_gln: site.gln,
          destination_gln: customer_site.gln,
          reference: "RACE#{System.unique_integer([:positive])}",
          order_number: "PO-RACE",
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
        mobile: mobile,
        customer: customer,
        customer_site: customer_site,
        shipment: shipment,
        line: line,
        stock: stock
      }
    end)
  end

  defp unit_case do
    Sandbox.unboxed_run(Repo, fn ->
      distributor = distributor_organization_fixture()
      site = warehouse_fixture(distributor.id)

      user =
        mobile_user_fixture(distributor.id, %{
          "site_id" => site.id,
          "capabilities" => [Catalog.key_string(:dist_receive)]
        })

      manufacturer = manufacturer_organization_fixture()
      product = manufacturer_product_fixture(manufacturer.id)
      batch = manufacturer_batch_fixture(manufacturer.id, product.id)
      origin = manufacturing_site_fixture(manufacturer.id)
      serial = "RACEU#{System.unique_integer([:positive])}"

      shipper =
        Repo.insert!(%Manufacturing.ShipperSscc{
          organization_id: manufacturer.id,
          code: "R#{System.unique_integer([:positive])}",
          manufacturer_batch_id: batch.id,
          gtin: product.gtin,
          batch: batch.batch_no
        })

      Repo.insert!(%Manufacturing.Serial{
        organization_id: manufacturer.id,
        manufacturer_product_id: product.id,
        manufacturer_batch_id: batch.id,
        manufacturer_shipper_sscc_id: shipper.id,
        serial: serial,
        status: "available"
      })

      shipment =
        Repo.insert!(%Manufacturing.Shipment{
          organization_id: manufacturer.id,
          reference: "RACEU#{System.unique_integer([:positive])}",
          order_number: "PO-RACE",
          status: "approved",
          origin_gln: origin.gln,
          origin_company: "Sender",
          destination_gln: site.gln,
          destination_company: "Warehouse",
          shipped_at: DateTime.utc_now(:second)
        })

      Repo.insert!(%Manufacturing.ShipmentItem{
        manufacturer_shipment_id: shipment.id,
        manufacturer_shipper_sscc_id: shipper.id
      })

      %{
        distributor: distributor,
        manufacturer: manufacturer,
        user: user,
        attrs: %{
          "site_id" => site.id,
          "origin_gln" => origin.gln,
          "posting_key" => Ecto.UUID.generate(),
          "units" => [
            %{
              "gtin" => product.gtin,
              "serial" => serial,
              "batch_no" => batch.batch_no,
              "expiry_date" => Date.to_iso8601(batch.expiry_date)
            }
          ]
        }
      }
    end)
  end

  defp purge(ids) do
    Sandbox.unboxed_run(Repo, fn -> Enum.each(ids, &purge_one/1) end)
  end

  defp purge_one(id) do
    Repo.query(
      "DELETE FROM users_tokens WHERE user_id IN (SELECT id FROM users WHERE organization_id = $1)",
      [id]
    )

    tables =
      Repo.query!(
        """
        SELECT c.relname
        FROM pg_attribute a
        JOIN pg_class c ON c.oid = a.attrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE a.attname = 'organization_id'
          AND n.nspname = 'public'
          AND c.relkind = 'r'
          AND NOT a.attisdropped
        """,
        []
      ).rows
      |> List.flatten()

    Enum.each(1..10, fn _ ->
      Enum.each(tables, fn table ->
        Repo.query("DELETE FROM \"#{table}\" WHERE organization_id = $1", [id])
      end)
    end)

    case Repo.get(Organization, id) do
      nil -> :ok
      org -> Repo.delete!(org)
    end
  end
end
