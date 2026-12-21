defmodule ThamaniDawa.Partners.WebhooksTest do
  use ThamaniDawa.DataCase, async: true
  use Oban.Testing, repo: ThamaniDawa.Repo

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Epcis.{Outbox, OutboxEvent}
  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.{Job, Webhooks}
  alias ThamaniDawa.Partners.Webhooks.{Delivery, JobSweep, Worker}

  setup do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    site = site_fixture(%{organization_id: org.id, activities: [:manufacturing]})

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        namespace: "erp",
        role: :manufacturer,
        site_ids: [site.id],
        grants: ["webhooks:manage"]
      })

    {:ok, endpoint, secret} =
      Webhooks.create_endpoint(integration, %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["shipment.dispatched", "event.rejected", "job.completed"]
      })

    %{org: org, site: site, integration: integration, endpoint: endpoint, secret: secret}
  end

  describe "emit/3" do
    test "queues one delivery per subscribed, active endpoint", ctx do
      {:ok, paused, _} =
        Webhooks.create_endpoint(ctx.integration, %{
          "url" => "https://other.example.com/hooks",
          "event_types" => ["shipment.dispatched"]
        })

      {:ok, _} = Webhooks.set_endpoint_active(paused, false)

      assert {:ok, 1} = Webhooks.emit(ctx.integration, "shipment.dispatched", %{"id" => "s1"})
      assert {:ok, 0} = Webhooks.emit(ctx.integration, "job.failed", %{})

      assert [%Delivery{endpoint_id: endpoint_id, payload: payload} = delivery] =
               Repo.all(Delivery)

      assert endpoint_id == ctx.endpoint.id
      assert %{"type" => "shipment.dispatched", "data" => %{"id" => "s1"}} = payload
      assert payload["id"] == delivery.event_id
      assert_enqueued(worker: Worker, args: %{"delivery_id" => delivery.id})
    end
  end

  describe "subscriptions" do
    test "\"*\" receives every event and is stored alone", ctx do
      {:ok, all, _} =
        Webhooks.create_endpoint(ctx.integration, %{
          "url" => "https://all.example.com/hooks",
          "event_types" => ["job.failed", "*"]
        })

      assert all.event_types == ["*"]
      assert {:ok, 1} = Webhooks.emit(ctx.integration, "batch.completed", %{})
      assert [%Delivery{endpoint_id: endpoint_id}] = Repo.all(Delivery)
      assert endpoint_id == all.id
    end

    test "only builds the payload when an endpoint listens", ctx do
      assert {:ok, 0} =
               Webhooks.emit(ctx.integration, "order.created", fn -> flunk("built") end)

      assert {:ok, 1} =
               Webhooks.emit(ctx.integration, "job.completed", fn -> %{"id" => "j1"} end)

      assert [%Delivery{payload: %{"data" => %{"id" => "j1"}}}] = Repo.all(Delivery)
    end

    test "emit_for_role with sites reaches only integrations allowed at those sites", ctx do
      other_site = site_fixture(%{organization_id: ctx.org.id, activities: [:manufacturing]})

      {:ok, other} =
        Partners.create_integration(ctx.org.id, %{
          namespace: "wms",
          role: :manufacturer,
          site_ids: [other_site.id],
          grants: ["webhooks:manage"]
        })

      {:ok, other_endpoint, _} =
        Webhooks.create_endpoint(other, %{
          "url" => "https://wms.example.com/hooks",
          "event_types" => ["job.completed"]
        })

      assert {:ok, 1} =
               Webhooks.emit_for_role(ctx.org.id, :manufacturer, "job.completed", %{},
                 sites: [other_site.id]
               )

      assert [%Delivery{endpoint_id: endpoint_id}] = Repo.all(Delivery)
      assert endpoint_id == other_endpoint.id

      assert {:ok, 2} = Webhooks.emit_for_role(ctx.org.id, :manufacturer, "job.completed", %{})
    end

    test "send_test queues a webhook.test delivery for an active endpoint only", ctx do
      assert {:ok, %Delivery{event_type: "webhook.test", payload: payload} = delivery} =
               Webhooks.send_test(ctx.endpoint)

      assert payload["data"]["endpoint_id"] == ctx.endpoint.id
      assert_enqueued(worker: Worker, args: %{"delivery_id" => delivery.id})

      {:ok, paused} = Webhooks.set_endpoint_active(ctx.endpoint, false)
      assert {:error, :endpoint_paused} = Webhooks.send_test(paused)
    end
  end

  describe "Worker" do
    test "posts the envelope with a verifiable signature and marks it delivered", ctx do
      {:ok, 1} = Webhooks.emit(ctx.integration, "shipment.dispatched", %{"id" => "s1"})
      [delivery] = Repo.all(Delivery)
      test_pid = self()

      Req.Test.stub(Webhooks, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        [signature] = Plug.Conn.get_req_header(conn, "thamani-signature")
        send(test_pid, {:webhook, body, signature})
        Plug.Conn.send_resp(conn, 204, "")
      end)

      assert :ok = perform_job(Worker, %{"delivery_id" => delivery.id})
      assert_received {:webhook, body, signature}

      %{"t" => t, "v1" => v1} =
        signature |> String.split(",") |> Map.new(&List.to_tuple(String.split(&1, "=", parts: 2)))

      expected =
        :hmac |> :crypto.mac(:sha256, ctx.secret, t <> "." <> body) |> Base.encode16(case: :lower)

      assert v1 == expected
      assert %{"id" => id} = Jason.decode!(body)
      assert id == delivery.event_id

      assert %Delivery{state: "delivered", attempts: 1, last_status: 204} = Repo.reload!(delivery)
    end

    test "keeps a failed attempt pending for retry, then fails on the last attempt", ctx do
      {:ok, 1} = Webhooks.emit(ctx.integration, "shipment.dispatched", %{})
      [delivery] = Repo.all(Delivery)
      Req.Test.stub(Webhooks, &Plug.Conn.send_resp(&1, 500, "nope"))

      assert {:error, "HTTP 500"} = perform_job(Worker, %{"delivery_id" => delivery.id})
      assert %Delivery{state: "pending", attempts: 1, last_status: 500} = Repo.reload!(delivery)

      assert {:error, _} =
               perform_job(Worker, %{"delivery_id" => delivery.id}, attempt: 13, max_attempts: 13)

      assert %Delivery{state: "failed", attempts: 2} = Repo.reload!(delivery)

      assert {:ok, %{"state" => "pending"}} = Webhooks.redeliver(ctx.integration, delivery.id)
    end
  end

  describe "hooks" do
    test "an outbox rejection notifies the organization's integrations for that tier", ctx do
      event =
        Repo.insert!(%OutboxEvent{
          organization_id: ctx.org.id,
          event_id: Ecto.UUID.generate(),
          event_type: "shipping",
          participant_tier: "manufacturer",
          payload: %{},
          occurred_at: DateTime.utc_now(:second)
        })

      Outbox.mark_rejected(event, 400, %{"detail" => "Unknown SGTIN"})

      assert [%Delivery{event_type: "event.rejected", payload: %{"data" => data}}] =
               Repo.all(Delivery)

      assert %{"id" => id, "rejection" => %{"reason" => "Unknown SGTIN"}} = data
      assert id == event.event_id
    end

    test "the job sweep announces a finished job once", ctx do
      job =
        Repo.insert!(%Job{
          integration_id: ctx.integration.id,
          site_id: ctx.site.id,
          kind: "import_validate",
          state: "complete"
        })

      assert JobSweep.sweep() == 1
      assert JobSweep.sweep() == 0

      assert [%Delivery{event_type: "job.completed", payload: %{"data" => %{"id" => id}}}] =
               Repo.all(Delivery)

      assert id == job.id
      assert Repo.reload!(job).notified_state == "complete"
    end
  end

  describe "URL safety" do
    test "private and unresolvable hosts are recognised" do
      for host <- ["localhost", "127.0.0.1", "10.1.2.3", "192.168.0.10", "169.254.169.254", "::1"],
          do: assert(Webhooks.private_host?(host), host)

      refute Webhooks.private_host?("8.8.8.8")
    end

    test "endpoints need a URL and known event types", ctx do
      assert {:error, changeset} =
               Webhooks.create_endpoint(ctx.integration, %{
                 "url" => "ftp://x",
                 "event_types" => ["nope"]
               })

      assert %{url: [_], event_types: [_]} = errors_on(changeset)
    end
  end
end
