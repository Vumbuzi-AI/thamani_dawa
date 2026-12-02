defmodule ThamaniDawaWeb.Api.V1.DistributorControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Ecto.Query
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawa.Batches.Batch
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing.Shipment, as: ManufacturerShipment
  alias ThamaniDawa.Manufacturing.ShipmentItem
  alias ThamaniDawa.Repo

  setup do
    organization = distributor_organization_fixture()
    warehouse = warehouse_fixture(organization.id)

    user =
      distributor_user_fixture(%{organization_id: organization.id, site_id: warehouse.id})

    product = product_fixture(%{organization_id: organization.id})
    {:ok, organization: organization, warehouse: warehouse, user: user, product: product}
  end

  test "only distributor staff get in" do
    pharmacist = staff_fixture()

    body =
      pharmacist
      |> auth()
      |> get(~p"/api/v1/distributor/customers")
      |> json_response(403)

    assert body["error"]["code"]
  end

  test "creates, lists and updates customers", ctx do
    created =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/customers",
        Jason.encode!(%{name: "Mji Pharmacy", customer_type: "pharmacy"})
      )
      |> json_response(201)

    assert created["data"]["name"] == "Mji Pharmacy"

    listed = ctx.user |> auth() |> get(~p"/api/v1/distributor/customers") |> json_response(200)
    assert Enum.map(listed["data"], & &1["id"]) == [created["data"]["id"]]

    updated =
      ctx.user
      |> auth()
      |> patch(
        ~p"/api/v1/distributor/customers/#{created["data"]["id"]}",
        Jason.encode!(%{contact_phone: "0700000000"})
      )
      |> json_response(200)

    assert updated["data"]["contact_phone"] == "0700000000"

    invalid =
      ctx.user
      |> auth()
      |> post(~p"/api/v1/distributor/customers", Jason.encode!(%{customer_type: "bakery"}))
      |> json_response(422)

    assert invalid["error"]["fields"]["name"]
  end

  test "customers carry order stats, search, and a detail with recent orders", ctx do
    destination = destination_fixture(ctx.organization.id)

    {:ok, customer} =
      ThamaniDawa.Customers.create_customer(ctx.organization.id, %{
        "name" => "Mji Pharmacy",
        "customer_type" => "pharmacy",
        "gln" => destination.gln
      })

    no_gln = customer(ctx)
    shipment = shipment_fixture(ctx.organization.id, ctx.user, %{destination: destination})

    listed =
      ctx.user |> auth() |> get(~p"/api/v1/distributor/customers") |> json_response(200)

    by_id = Map.new(listed["data"], &{&1["id"], &1})

    assert %{"open_orders" => 1, "order_count" => 1, "last_shipment" => nil} =
             by_id[customer.id]["orders"]

    assert by_id[customer.id]["orders"]["last_order_at"]
    assert by_id[no_gln.id]["orders"] == nil

    searched =
      ctx.user
      |> auth()
      |> get(~p"/api/v1/distributor/customers?#{%{search: "mji"}}")
      |> json_response(200)

    assert Enum.map(searched["data"], & &1["id"]) == [customer.id]

    shown =
      ctx.user
      |> auth()
      |> get(~p"/api/v1/distributor/customers/#{customer.id}")
      |> json_response(200)

    assert shown["data"]["customer"]["orders"]["order_count"] == 1
    assert [%{"id" => id, "status" => "draft"}] = shown["data"]["recent_orders"]
    assert id == shipment.id

    other_org = distributor_organization_fixture()

    {:ok, foreign} =
      ThamaniDawa.Customers.create_customer(other_org.id, %{
        "name" => "Elsewhere",
        "customer_type" => "pharmacy"
      })

    ctx.user
    |> auth()
    |> get(~p"/api/v1/distributor/customers/#{foreign.id}")
    |> json_response(404)
  end

  test "a customer return goes from draft to inspected; completing waits on EPCIS", ctx do
    # Completing reports the return to EPCIS with the customer as the source
    # party, so the customer needs a GLN.
    customer = customer_with_gln(ctx)

    draft =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/customer-returns",
        Jason.encode!(%{customer_id: customer.id, reason: "overstock"})
      )
      |> json_response(201)

    # Staff stationed at a warehouse return stock to that warehouse.
    assert draft["data"]["site_id"] == ctx.warehouse.id
    id = draft["data"]["id"]

    empty =
      ctx.user |> auth() |> post(~p"/api/v1/distributor/customer-returns/#{id}/receive")

    assert json_response(empty, 422)["error"]["code"] == "no_items"

    with_item =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/customer-returns/#{id}/items",
        Jason.encode!(%{
          product_id: ctx.product.id,
          quantity: 4,
          batch_no: "RET-1",
          expiry_date: Date.to_iso8601(Date.add(Date.utc_today(), 200))
        })
      )
      |> json_response(201)

    [item] = with_item["data"]["items"]

    early =
      ctx.user
      |> auth()
      |> post(~p"/api/v1/distributor/customer-returns/#{id}/complete")
      |> json_response(409)

    assert early["error"]["code"] == "not_inspected"

    received =
      ctx.user
      |> auth()
      |> post(~p"/api/v1/distributor/customer-returns/#{id}/receive")
      |> json_response(200)

    assert received["data"]["status"] == "received"

    not_yet =
      ctx.user
      |> auth()
      |> post(~p"/api/v1/distributor/customer-returns/#{id}/inspect")
      |> json_response(422)

    assert not_yet["error"]["code"] == "items_not_inspected"

    ctx.user
    |> auth()
    |> put(
      ~p"/api/v1/distributor/customer-returns/#{id}/items/#{item["id"]}",
      Jason.encode!(%{condition: "sellable"})
    )
    |> json_response(200)

    ctx.user
    |> auth()
    |> post(~p"/api/v1/distributor/customer-returns/#{id}/inspect")
    |> json_response(200)

    # Master's EPCIS receiving event now needs at least one SSCC, and
    # `CustomerReturns.complete_return/3` reports a return with none, so
    # completing is refused (on the web too) and nothing is put away.
    refused =
      ctx.user
      |> auth()
      |> post(~p"/api/v1/distributor/customer-returns/#{id}/complete")
      |> json_response(422)

    assert refused["error"]["code"] == "epcis_unbuildable"

    still_inspected =
      ctx.user
      |> auth()
      |> get(~p"/api/v1/distributor/customer-returns/#{id}")
      |> json_response(200)

    assert still_inspected["data"]["status"] == "inspected"
    refute Repo.exists?(from b in Batch, where: b.batch_no == "RET-1")
  end

  test "a return refuses a product or customer from another organization", ctx do
    other = product_fixture()

    missing_customer =
      ctx.user
      |> auth()
      |> post(~p"/api/v1/distributor/customer-returns", Jason.encode!(%{customer_id: 999_999}))

    assert json_response(missing_customer, 404)

    draft =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/customer-returns",
        Jason.encode!(%{customer_id: customer(ctx).id})
      )
      |> json_response(201)

    foreign =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/customer-returns/#{draft["data"]["id"]}/items",
        Jason.encode!(%{
          product_id: other.id,
          quantity: 1,
          batch_no: "X",
          expiry_date: "2030-01-01"
        })
      )

    assert json_response(foreign, 404)
  end

  test "lists receipts and resolves a receiving discrepancy", ctx do
    {:ok, receipt} =
      %GoodsReceipt{organization_id: ctx.organization.id}
      |> GoodsReceipt.changeset(%{
        number: "GRN-#{System.unique_integer([:positive])}",
        posting_key: Ecto.UUID.generate(),
        received_at: DateTime.utc_now(:second),
        received_by_id: ctx.user.id
      })
      |> Repo.insert()

    discrepancy =
      GoodsReceipts.create_discrepancy!(ctx.organization.id, receipt.id, %{
        "quantity" => 2,
        "site_id" => ctx.warehouse.id,
        "product_id" => ctx.product.id,
        "gtin" => ctx.product.gtin,
        "batch_no" => "LOT-9"
      })

    receipts =
      ctx.user |> auth() |> get(~p"/api/v1/distributor/receipts") |> json_response(200)

    assert Enum.map(receipts["data"], & &1["id"]) == [receipt.id]

    shown =
      ctx.user
      |> auth()
      |> get(~p"/api/v1/distributor/receipts/#{receipt.id}")
      |> json_response(200)

    assert [%{"status" => "open"}] = shown["data"]["discrepancies"]

    open =
      ctx.user |> auth() |> get(~p"/api/v1/distributor/discrepancies") |> json_response(200)

    assert Enum.map(open["data"], & &1["id"]) == [discrepancy.id]

    no_reference =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/discrepancies/#{discrepancy.id}/resolve",
        Jason.encode!(%{status: "lost"})
      )
      |> json_response(422)

    assert no_reference["error"]["fields"]["resolution_reference"]

    bad_outcome =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/discrepancies/#{discrepancy.id}/resolve",
        Jason.encode!(%{status: "found", outcome: "refund"})
      )
      |> json_response(422)

    assert bad_outcome["error"]["fields"]["outcome"]

    found =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/discrepancies/#{discrepancy.id}/resolve",
        Jason.encode!(%{
          status: "found",
          outcome: "supplier_sending_balance",
          resolution_note: "Balance on the next delivery"
        })
      )
      |> json_response(200)

    assert found["data"]["status"] == "found"
    assert found["data"]["outcome"] == "supplier_sending_balance"
    assert found["data"]["resolution_note"] == "Balance on the next delivery"

    again =
      ctx.user
      |> auth()
      |> post(
        ~p"/api/v1/distributor/discrepancies/#{discrepancy.id}/resolve",
        Jason.encode!(%{status: "found"})
      )
      |> json_response(409)

    assert again["error"]["code"] == "already_resolved"
  end

  defp customer_with_gln(ctx) do
    destination = destination_fixture(ctx.organization.id)

    {:ok, customer} =
      ThamaniDawa.Customers.create_customer(ctx.organization.id, %{
        "name" => "Customer #{System.unique_integer([:positive])}",
        "customer_type" => "pharmacy",
        "gln" => destination.gln
      })

    customer
  end

  defp customer(ctx) do
    {:ok, customer} =
      ThamaniDawa.Customers.create_customer(ctx.organization.id, %{
        "name" => "Customer #{System.unique_integer([:positive])}",
        "customer_type" => "pharmacy"
      })

    customer
  end

  describe "capabilities" do
    test "distributor staff without dist.view are turned away", ctx do
      ThamaniDawa.Repo.delete_all(
        from r in ThamaniDawa.Authorization.UserOrgRole, where: r.user_id == ^ctx.user.id
      )

      body =
        ctx.user |> auth() |> get(~p"/api/v1/distributor/customers") |> json_response(403)

      assert body["error"]["code"] == "forbidden"
    end

    test "the balance needs dist.billing and reports GS1's answer", ctx do
      ctx.user |> auth() |> get(~p"/api/v1/distributor/balance") |> json_response(403)

      admin = user_fixture(%{organization_id: ctx.organization.id})
      assign_legacy_capabilities(admin)

      MemberApiStub.put_balance(
        {:ok, MemberApiStub.balance(%{plan: "prepay", quantity_limit: 100, remaining: 75})}
      )

      body = admin |> auth() |> get(~p"/api/v1/distributor/balance") |> json_response(200)
      assert body["data"]["error"] == nil
      assert body["data"]["balance"]["plan"] == "prepay"
      assert body["data"]["balance"]["remaining"] == 75
      assert body["data"]["balance"]["generated"] == 7

      MemberApiStub.put_balance({:error, :unconfigured})
      body = admin |> auth() |> get(~p"/api/v1/distributor/balance") |> json_response(200)
      assert body["data"]["balance"] == nil
      assert body["data"]["error"]["code"] == "unconfigured"
      assert is_binary(body["data"]["error"]["message"])
    end
  end

  describe "consignments from the organization's own plants" do
    setup do
      MemberApiStub.reset()

      organization =
        organization_with_prefix_fixture(%{operating_models: [:manufacturer, :distributor]})

      warehouse = warehouse_fixture(organization.id)
      plant = manufacturing_site_fixture(organization.id)

      user = distributor_user_fixture(%{organization_id: organization.id, site_id: warehouse.id})
      shipper = pallet_ready_shipper_fixture(organization.id, count: 6)

      shipment =
        Repo.insert!(%ManufacturerShipment{
          organization_id: organization.id,
          reference: "MS-#{System.unique_integer([:positive])}",
          order_number: "MO-1",
          status: "approved",
          origin_gln: plant.gln,
          origin_company: "Plant",
          destination_gln: warehouse.gln,
          destination_company: "Warehouse",
          destination_site_id: warehouse.id,
          destination_organization_id: organization.id,
          transfer_kind: "own_site",
          shipped_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })

      Repo.insert!(%ShipmentItem{
        manufacturer_shipment_id: shipment.id,
        manufacturer_shipper_sscc_id: shipper.id
      })

      {:ok, user: user, shipment: shipment, shipper: shipper, warehouse: warehouse}
    end

    test "lists an incoming consignment and receives it once", ctx do
      listed =
        ctx.user |> auth() |> get(~p"/api/v1/distributor/consignments") |> json_response(200)

      assert [consignment] = listed["data"]
      assert consignment["id"] == ctx.shipment.id
      assert consignment["status"] == "approved"
      assert consignment["destination_site"]["id"] == ctx.warehouse.id
      assert [shipper] = consignment["shippers"]
      assert shipper["sscc"] == ctx.shipper.code
      assert shipper["count_of_trade_items"] == 6

      received =
        ctx.user
        |> auth()
        |> post(~p"/api/v1/distributor/consignments/#{ctx.shipment.id}/receive")
        |> json_response(201)

      assert received["data"]["manufacturer_shipment_id"] == ctx.shipment.id
      assert [%{"site_id" => site_id, "remaining_quantity" => 6}] = received["data"]["items"]
      assert site_id == ctx.warehouse.id

      assert [batch] =
               Repo.all(from b in Batch, where: b.site_id == ^ctx.warehouse.id)

      assert batch.remaining_quantity == 6

      again =
        ctx.user
        |> auth()
        |> post(~p"/api/v1/distributor/consignments/#{ctx.shipment.id}/receive")
        |> json_response(409)

      assert again["error"]["code"] == "already_received"

      assert ctx.user
             |> auth()
             |> get(~p"/api/v1/distributor/consignments")
             |> json_response(200)
             |> Map.fetch!("data") == []
    end

    test "receiving needs dist.receive", ctx do
      ThamaniDawa.Repo.delete_all(
        from r in ThamaniDawa.Authorization.UserOrgRole, where: r.user_id == ^ctx.user.id
      )

      viewer =
        find_or_create_preset_role(ctx.user.organization_id, :warehouse_dispatch_officer, [
          :distributor
        ])

      Repo.insert!(%ThamaniDawa.Authorization.UserOrgRole{
        user_id: ctx.user.id,
        org_role_id: viewer.id,
        organization_id: ctx.user.organization_id
      })

      ctx.user |> auth() |> get(~p"/api/v1/distributor/consignments") |> json_response(403)

      ctx.user
      |> auth()
      |> post(~p"/api/v1/distributor/consignments/#{ctx.shipment.id}/receive")
      |> json_response(403)

      refute Repo.exists?(
               from r in GoodsReceipt, where: r.manufacturer_shipment_id == ^ctx.shipment.id
             )
    end
  end

  defp auth(user) do
    conn =
      post(build_conn(), ~p"/api/v1/login", %{email: user.email, password: valid_user_password()})

    token = json_response(conn, 200)["access_token"]

    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
    |> put_req_header("idempotency-key", "test-#{System.unique_integer([:positive])}")
  end
end
