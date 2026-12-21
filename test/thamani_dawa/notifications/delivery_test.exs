defmodule ThamaniDawa.Notifications.DeliveryTest do
  use ThamaniDawa.DataCase, async: false
  use Oban.Testing, repo: ThamaniDawa.Repo

  import Swoosh.TestAssertions
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Notifications
  alias ThamaniDawa.Notifications.{Delivery, EventWorker, SendWorker}

  setup do
    org = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(org.id)
    operator = manufacturer_user_fixture(%{organization_id: org.id, site_id: site.id})
    admin = staff_fixture(%{organization_id: org.id, role: :admin, site_id: site.id})
    product = manufacturer_product_fixture(org.id)

    batch =
      manufacturer_batch_fixture(org.id, product.id, %{
        from_gln: site.gln,
        to_gln: "0614141000005"
      })

    %{
      org: org,
      site: site,
      operator: operator,
      scope: Authorization.scope_for_user(admin),
      product: product,
      batch: batch
    }
  end

  defp rule!(ctx, attrs) do
    {:ok, rule} =
      Notifications.create_draft(
        ctx.scope,
        Enum.into(attrs, %{recipients: ["qa@acmepharma.com"]})
      )

    {:ok, rule} = Notifications.activate_rule(ctx.scope, rule)
    rule
  end

  defp serials!(ctx, count, shipper_id \\ nil) do
    for n <- 1..count do
      %Serial{
        organization_id: ctx.org.id,
        manufacturer_product_id: ctx.product.id,
        manufacturer_batch_id: ctx.batch.id,
        manufacturer_shipper_sscc_id: shipper_id
      }
      |> Serial.changeset(%{serial: "S#{ctx.batch.id}#{shipper_id}#{n}"})
      |> Repo.insert!()
    end
  end

  defp declare_damaged!(ctx, serials) do
    {:ok, _} =
      Manufacturing.declare_serials(
        ctx.org.id,
        ctx.operator,
        ctx.batch.id,
        "damaged",
        Enum.map(serials, & &1.serial)
      )
  end

  defp run_event! do
    [job] = all_enqueued(worker: EventWorker)
    assert :ok = perform_job(EventWorker, job.args)
  end

  defp run_send! do
    [job] = all_enqueued(worker: SendWorker)
    result = perform_job(SendWorker, job.args)
    {result, job.args["token"]}
  end

  test "a damaged declaration emails the rule's recipients with a download link", ctx do
    rule!(ctx, %{trigger: "damaged"})
    serials = serials!(ctx, 3)
    declare_damaged!(ctx, Enum.take(serials, 2))

    run_event!()
    {:ok, token} = run_send!()

    assert_email_sent(fn email ->
      assert email.to == [{"", "qa@acmepharma.com"}]
      assert email.subject == "Damaged packs removed from #{ctx.batch.batch_no}"
      assert email.html_body =~ "Some packs from the batch below were removed as damaged."
      assert email.html_body =~ ctx.product.name
    end)

    delivery = Delivery |> Repo.one!() |> Repo.preload(:files)
    assert delivery.status == "sent"
    [file] = delivery.files

    assert {:ok, fetched} = Notifications.fetch_file(token, file.id)
    assert fetched.body =~ "serial,gtin,product,batch,production_date,expiry,human_readable\r\n"
    assert fetched.body =~ ~r"\(01\)\d{14}\(10\)\w+\(11\)\d{6}\(17\)\d{6}\(21\)S\d+"
    assert length(String.split(String.trim(fetched.body), "\r\n")) == 3

    assert {:error, :not_found} = Notifications.fetch_file("wrong", file.id)
  end

  test "no job is queued when no rule listens", ctx do
    declare_damaged!(ctx, serials!(ctx, 1))
    assert all_enqueued(worker: EventWorker) == []
  end

  test "a rule for other products sends nothing", ctx do
    other = manufacturer_product_fixture(ctx.org.id)
    rule!(ctx, %{trigger: "damaged", all_products: false, product_ids: [other.id]})
    declare_damaged!(ctx, serials!(ctx, 1))

    run_event!()
    assert all_enqueued(worker: SendWorker) == []
    assert Repo.aggregate(Delivery, :count) == 0
  end

  test "the same event is only emailed once per rule", ctx do
    rule!(ctx, %{trigger: "damaged"})
    declare_damaged!(ctx, serials!(ctx, 1))

    [job] = all_enqueued(worker: EventWorker)
    assert :ok = perform_job(EventWorker, job.args)
    assert :ok = perform_job(EventWorker, job.args)
    assert Repo.aggregate(Delivery, :count) == 1
  end

  test "a rule paused before sending cancels the email", ctx do
    rule = rule!(ctx, %{trigger: "damaged"})
    declare_damaged!(ctx, serials!(ctx, 1))
    run_event!()
    {:ok, _} = Notifications.pause_rule(ctx.scope, rule)

    {:ok, _token} = run_send!()
    assert_no_email_sent()
    assert Repo.one!(Delivery).status == "cancelled"
  end

  test "an expired link no longer downloads", ctx do
    rule!(ctx, %{trigger: "damaged"})
    declare_damaged!(ctx, serials!(ctx, 1))
    run_event!()
    {:ok, token} = run_send!()

    delivery = Delivery |> Repo.one!() |> Repo.preload(:files)

    delivery
    |> Ecto.Changeset.change(link_expires_at: DateTime.add(DateTime.utc_now(:second), -1, :day))
    |> Repo.update!()

    assert {:error, :expired} = Notifications.fetch_file(token, hd(delivery.files).id)
  end

  test "dispatch emails dispatch rules and shipper lists for 'all together' rules", ctx do
    destination = warehouse_fixture(ctx.org.id)
    rule!(ctx, %{trigger: "dispatched"})
    rule!(ctx, %{trigger: "shipper_packed", grouping: "together", recipients: ["b@partner.co"]})
    rule!(ctx, %{trigger: "shipper_packed", grouping: "each", recipients: ["c@partner.co"]})

    shipper =
      ctx.org.id
      |> pallet_ready_shipper_fixture(to_gln: destination.gln, batch: "LOTDISP")
      |> move_shipper_to_site(ctx.site)

    batch =
      Repo.get_by!(ThamaniDawa.Manufacturing.Batch,
        organization_id: ctx.org.id,
        batch_no: "LOTDISP"
      )

    product = Repo.get!(ThamaniDawa.Manufacturing.Product, batch.manufacturer_product_id)
    serials!(%{ctx | batch: batch, product: product}, 2, shipper.id)

    {:ok, _shipment} =
      Manufacturing.dispatch_unit(ctx.org.id, ctx.operator, {:shipper, shipper.id}, %{
        "destination_gln" => destination.gln
      })

    run_event!()

    sends = all_enqueued(worker: SendWorker)
    assert length(sends) == 2
    Enum.each(sends, &perform_job(SendWorker, &1.args))

    deliveries = Delivery |> Repo.all() |> Repo.preload([:files, :rule])
    assert Enum.all?(deliveries, &(&1.status == "sent"))

    names = deliveries |> Enum.flat_map(& &1.files) |> Enum.map(& &1.name) |> Enum.sort()
    assert [<<"serials-", _::binary>>, <<"shippers-", _::binary>>] = names

    serials_file = deliveries |> Enum.flat_map(& &1.files) |> Enum.find(&(&1.name =~ "serials-"))
    assert serials_file.body =~ "serial,gtin,product,batch,expiry,shipper_sscc,pallet_sscc"
    assert serials_file.body =~ shipper.code

    subjects = Enum.map(deliveries, & &1.subject)
    assert Enum.any?(subjects, &(&1 =~ "has left: shipper list"))
  end
end
