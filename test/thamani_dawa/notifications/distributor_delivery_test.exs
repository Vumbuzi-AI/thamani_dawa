defmodule ThamaniDawa.Notifications.DistributorDeliveryTest do
  use ThamaniDawa.DataCase, async: false
  use Oban.Testing, repo: ThamaniDawa.Repo

  import Swoosh.TestAssertions
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.Notifications
  alias ThamaniDawa.Notifications.{Delivery, EventWorker, SendWorker}

  setup do
    organization = distributor_organization_fixture()
    warehouse = warehouse_fixture(organization.id)
    user = staff_fixture(%{organization_id: organization.id, role: :admin, site_id: warehouse.id})
    product = product_fixture(%{organization_id: organization.id, generic_name: "Amoxicillin"})

    %{
      organization: organization,
      warehouse: warehouse,
      user: user,
      product: product,
      scope: Authorization.scope_for_user(user)
    }
  end

  defp rule!(ctx, trigger, attrs \\ %{}) do
    {:ok, rule} =
      Notifications.create_draft(
        ctx.scope,
        Map.merge(
          %{
            trigger: trigger,
            recipients: ["warehouse@acmepharma.com"]
          },
          attrs
        )
      )

    {:ok, rule} = Notifications.activate_rule(ctx.scope, rule)
    rule
  end

  defp sscc do
    body =
      "0616" <> String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 13, "0")

    body <> Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(body))
  end

  defp receive!(ctx) do
    contents = %{
      sscc: sscc(),
      kind: :case,
      source: :platform,
      origin: nil,
      cases: [],
      lines: [
        %{
          gtin: ctx.product.gtin,
          product_name: "Amoxicillin",
          batch_no: "DISTLOT",
          production_date: ~D[2026-01-01],
          expiry_date: Date.add(Date.utc_today(), 700),
          serials: ["DISTSERIAL1", "DISTSERIAL2"],
          quantity: 2
        }
      ]
    }

    origin = %{gln: ThamaniDawa.Gln.generate!(), company: "Factory"}
    {:ok, receipt} = GoodsReceipts.receive_sscc(ctx.scope, ctx.warehouse, contents, origin)
    {receipt, contents, origin}
  end

  defp deliver! do
    [job] = all_enqueued(worker: EventWorker)
    assert :ok = perform_job(EventWorker, job.args)
    [send] = all_enqueued(worker: SendWorker)
    assert :ok = perform_job(SendWorker, send.args)
    Delivery |> Repo.one!() |> Repo.preload(:files)
  end

  test "receipt posts one notification with the distributor's products and serials", ctx do
    rule = rule!(ctx, "stock_received", %{all_products: false, product_ids: [ctx.product.id]})
    {receipt, contents, origin} = receive!(ctx)
    delivery = deliver!()

    assert delivery.rule_id == rule.id
    assert delivery.status == "sent"
    assert delivery.event_ref["goods_receipt_id"] == receipt.id
    assert [%{"quantity" => 2, "batch" => "DISTLOT"}] = delivery.event_ref["summary"]
    assert [file] = delivery.files
    assert file.body =~ "DISTSERIAL1"
    assert file.body =~ "DISTSERIAL2"
    assert file.body =~ "DISTLOT"

    assert_email_sent(fn email ->
      assert email.to == [{"", "warehouse@acmepharma.com"}]
      assert email.subject =~ "Stock received:"
    end)

    assert {:error, :already_received} =
             GoodsReceipts.receive_sscc(ctx.scope, ctx.warehouse, contents, origin)

    assert :ok =
             Notifications.handle_event(
               ctx.organization.id,
               "stock_received",
               %{"goods_receipt_id" => receipt.id},
               "stock_received:goods_receipt_id=#{receipt.id}"
             )

    assert Repo.aggregate(Delivery, :count) == 1
  end

  test "dispatch notifies only when stock ships, with its assigned SSCC", ctx do
    rule!(ctx, "shipment_dispatched")
    {_receipt, contents, _origin} = receive!(ctx)
    shipment = shipment_fixture(ctx.organization.id, ctx.user, %{warehouse: ctx.warehouse})
    operator = mobile_user_fixture(ctx.organization.id)
    {:ok, _} = Distributor.select_shipment(operator, shipment.id)
    {:ok, _} = Distributor.add_unit(operator, shipment.id, contents.sscc)
    {:ok, _} = Distributor.submit_shipment(operator, shipment.id)
    {:ok, _} = Distributor.approve_shipment(ctx.organization.id, ctx.user, shipment.id)
    assert all_enqueued(worker: EventWorker) == []

    {:ok, shipped} = Distributor.ship_shipment(ctx.organization.id, ctx.user, shipment.id)
    delivery = deliver!()
    assert delivery.event_ref["distributor_shipment_id"] == shipped.id
    assert delivery.subject =~ shipped.reference
    assert [file] = delivery.files
    assert file.body =~ "DISTSERIAL1"
    assert file.body =~ hd(shipped.shippers).sscc

    assert {:error, :already_shipped} =
             Distributor.ship_shipment(ctx.organization.id, ctx.user, shipment.id)
  end

  test "receipts without serials keep their full quantities in email and CSV", ctx do
    rule!(ctx, "stock_received")

    item = %{
      attrs: %{
        "product_id" => ctx.product.id,
        "site_id" => ctx.warehouse.id,
        "gtin" => ctx.product.gtin,
        "batch_no" => "BULKLOT",
        "expiry_date" => Date.add(Date.utc_today(), 700),
        "quantity" => "25",
        "sscc" => sscc()
      }
    }

    origin = %{gln: ThamaniDawa.Gln.generate!(), company: "Factory", address: nil}

    {:ok, _} =
      GoodsReceipts.receive_delivery(
        ctx.organization.id,
        ctx.user.id,
        [item],
        Ecto.UUID.generate(),
        origin
      )

    delivery = deliver!()
    assert [%{"quantity" => 25}] = delivery.event_ref["summary"]
    assert [file] = delivery.files
    assert file.body =~ ",quantity\r\n"
    assert file.body =~ ",25\r\n"
  end

  test "paused rules do not enqueue receipt notifications", ctx do
    rule = rule!(ctx, "stock_received")
    {:ok, _} = Notifications.pause_rule(ctx.scope, rule)
    receive!(ctx)
    assert all_enqueued(worker: EventWorker) == []
  end

  test "a product filter excludes unrelated received stock", ctx do
    other = product_fixture(%{organization_id: ctx.organization.id})
    rule!(ctx, "stock_received", %{all_products: false, product_ids: [other.id]})
    receive!(ctx)
    [job] = all_enqueued(worker: EventWorker)
    assert :ok = perform_job(EventWorker, job.args)
    assert Repo.aggregate(Delivery, :count) == 0
    assert all_enqueued(worker: SendWorker) == []
  end
end
