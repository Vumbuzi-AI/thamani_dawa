defmodule ThamaniDawaWeb.Partner.V1.WebhookApiTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  import Ecto.Query

  alias ThamaniDawa.{Partners, Repo}
  alias ThamaniDawa.Partners.Webhooks

  setup do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    site = site_fixture(%{organization_id: org.id, activities: [:manufacturing]})
    token = provision(org, site, ~w(webhooks:manage logistic_units:read))
    {:ok, org: org, site: site, token: token}
  end

  test "creates, lists, pauses and deletes endpoints; the secret is returned only once", ctx do
    created =
      ctx.token
      |> json_conn(:post, "/partner/v1/webhooks", %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["job.completed"]
      })
      |> json_response(201)

    assert %{"data" => %{"id" => id, "secret" => "whsec_" <> _, "active" => true}} = created

    assert %{"data" => [listed]} =
             ctx.token |> json_conn(:get, "/partner/v1/webhooks") |> json_response(200)

    refute Map.has_key?(listed, "secret")

    assert %{"data" => %{"active" => false}} =
             ctx.token
             |> json_conn(:patch, "/partner/v1/webhooks/#{id}", %{"active" => false})
             |> json_response(200)

    assert ctx.token |> json_conn(:delete, "/partner/v1/webhooks/#{id}") |> response(204)

    assert %{"data" => []} =
             ctx.token |> json_conn(:get, "/partner/v1/webhooks") |> json_response(200)
  end

  test "validates input and isolates integrations", ctx do
    assert %{"error" => %{"code" => "validation_failed", "details" => %{"fields" => fields}}} =
             ctx.token
             |> json_conn(:post, "/partner/v1/webhooks", %{"url" => "nope", "event_types" => []})
             |> json_response(422)

    assert Map.has_key?(fields, "url")

    other = provision(ctx.org, ctx.site, ["webhooks:manage"], "other")

    %{"data" => %{"id" => id}} =
      other
      |> json_conn(:post, "/partner/v1/webhooks", %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["job.completed"]
      })
      |> json_response(201)

    assert ctx.token |> json_conn(:delete, "/partner/v1/webhooks/#{id}") |> json_response(404)

    no_grant = provision(ctx.org, ctx.site, ["jobs:read"], "nogrant")
    assert no_grant |> json_conn(:get, "/partner/v1/webhooks") |> json_response(403)
  end

  test "updates url and event types with create's rules, and creates paused on request", ctx do
    %{"data" => %{"id" => id, "active" => false}} =
      ctx.token
      |> json_conn(:post, "/partner/v1/webhooks", %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["job.completed"],
        "active" => false
      })
      |> json_response(201)

    assert %{"data" => %{"url" => "https://erp.example.com/v2", "event_types" => ["job.failed"]}} =
             ctx.token
             |> json_conn(:patch, "/partner/v1/webhooks/#{id}", %{
               "url" => "https://erp.example.com/v2",
               "event_types" => ["job.failed"]
             })
             |> json_response(200)

    for {body, field} <- [
          {%{"url" => "https://user:pass@erp.example.com/hooks"}, "url"},
          {%{"event_types" => ["nope"]}, "event_types"},
          {%{"event_types" => []}, "event_types"},
          {%{"active" => "yes"}, "active"}
        ] do
      assert %{"error" => %{"details" => %{"fields" => fields}}} =
               ctx.token
               |> json_conn(:patch, "/partner/v1/webhooks/#{id}", body)
               |> json_response(422)

      assert Map.has_key?(fields, field), inspect(body)
    end
  end

  test "create needs an Idempotency-Key and a replay never repeats the secret", ctx do
    body =
      Jason.encode!(%{
        "url" => "https://erp.example.com/once",
        "event_types" => ["job.completed"]
      })

    post = fn key ->
      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> put_req_header("content-type", "application/json")

      conn = if key, do: put_req_header(conn, "idempotency-key", key), else: conn
      dispatch(conn, ThamaniDawaWeb.Endpoint, :post, "/partner/v1/webhooks", body)
    end

    assert %{"error" => %{"code" => "idempotency_key_required"}} = json_response(post.(nil), 400)

    assert %{"data" => %{"id" => id, "secret" => "whsec_" <> _}} =
             json_response(post.("hook-1"), 201)

    replay = json_response(post.("hook-1"), 201)
    assert %{"data" => %{"id" => ^id}} = replay
    refute Map.has_key?(replay["data"], "secret")

    stored = Repo.one!(from k in ThamaniDawa.Partners.Idempotency, where: k.key == "hook-1")
    refute Map.has_key?(stored.body["data"], "secret")

    assert %{"data" => endpoints} =
             ctx.token |> json_conn(:get, "/partner/v1/webhooks") |> json_response(200)

    assert length(endpoints) == 1
  end

  test "rotating a secret signs with both secrets during the overlap", ctx do
    %{"data" => %{"id" => id, "secret" => original}} =
      ctx.token
      |> json_conn(:post, "/partner/v1/webhooks", %{
        "url" => "https://erp.example.com/rotate",
        "event_types" => ["job.completed"]
      })
      |> json_response(201)

    assert %{"data" => %{"secret" => rotated, "previous_secret_expires_at" => expires}} =
             ctx.token
             |> json_conn(:post, "/partner/v1/webhooks/#{id}/rotate-secret", %{})
             |> json_response(200)

    refute rotated == original
    assert is_binary(expires)

    assert %{"data" => %{"secret" => retried}} =
             ctx.token
             |> json_conn(:post, "/partner/v1/webhooks/#{id}/rotate-secret", %{})
             |> json_response(200)

    endpoint = Repo.get!(ThamaniDawa.Partners.Webhooks.Endpoint, id)
    assert endpoint.secret == retried
    assert endpoint.previous_secret == original

    header = Webhooks.sign_for(endpoint, 1_700_000_000, "{}")
    assert header =~ Webhooks.sign(retried, 1_700_000_000, "{}")
    "t=1700000000,v1=" <> old_mac = Webhooks.sign(original, 1_700_000_000, "{}")
    assert String.ends_with?(header, ",v1=" <> old_mac)

    assert %{"error" => %{"details" => %{"fields" => %{"overlap_hours" => _}}}} =
             ctx.token
             |> json_conn(:post, "/partner/v1/webhooks/#{id}/rotate-secret", %{
               "overlap_hours" => 500
             })
             |> json_response(422)

    {:ok, ended, _secret} = Webhooks.rotate_secret(endpoint, 0)
    refute Webhooks.sign_for(ended, 1_700_000_000, "{}") =~ old_mac
  end

  test "special-purpose addresses are never treated as public" do
    for host <-
          ~w(192.0.2.10 198.18.0.1 198.51.100.7 203.0.113.9 224.0.0.1 255.255.255.255
                   192.0.0.8 [2001:db8::1] [ff02::1] [64:ff9b::a00:1] [2002:a00:1::1] [::ffff:10.0.0.1]) do
      assert Webhooks.private_host?(host |> String.trim("[") |> String.trim("]")), host
    end

    refute Webhooks.private_host?("8.8.8.8")
    refute Webhooks.private_host?("2606:4700::1111")
  end

  test "lists deliveries and redelivers one", ctx do
    [integration] = Repo.all(from i in Partners.Integration, where: i.namespace == "erp")

    {:ok, _endpoint, _secret} =
      Webhooks.create_endpoint(integration, %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["shipment.dispatched"]
      })

    {:ok, 1} = Webhooks.emit(integration, "shipment.dispatched", %{"id" => "s1"})

    assert %{"data" => [%{"id" => delivery_id, "state" => "pending"}], "next_cursor" => nil} =
             ctx.token |> json_conn(:get, "/partner/v1/webhook-deliveries") |> json_response(200)

    for _ <- 1..2 do
      assert %{"data" => %{"id" => ^delivery_id}} =
               ctx.token
               |> json_conn(:post, "/partner/v1/webhook-deliveries/#{delivery_id}/redeliver", %{})
               |> json_response(202)
    end

    waiting =
      Repo.all(
        from j in Oban.Job,
          where: j.state in ["available", "scheduled", "retryable"],
          where: fragment("?->>'delivery_id' = ?", j.args, ^delivery_id)
      )

    assert length(waiting) == 1
  end

  test "SSCC contents validate the check digit before calling GS1", ctx do
    assert %{"error" => %{"code" => "validation_failed"}} =
             ctx.token
             |> json_conn(:get, "/partner/v1/ssccs/123456789012345678")
             |> json_response(422)
  end

  test "sends a test delivery to an active endpoint and refuses a paused one", ctx do
    %{"data" => %{"id" => id}} =
      ctx.token
      |> json_conn(:post, "/partner/v1/webhooks", %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["*"]
      })
      |> json_response(201)

    assert %{
             "data" => %{
               "event_type" => "webhook.test",
               "state" => "pending",
               "endpoint_id" => ^id
             }
           } =
             ctx.token
             |> json_conn(:post, "/partner/v1/webhooks/#{id}/test")
             |> json_response(202)

    ctx.token
    |> json_conn(:patch, "/partner/v1/webhooks/#{id}", %{"active" => false})
    |> json_response(200)

    assert %{
             "error" => %{
               "code" => "state_conflict",
               "details" => %{"reason" => "endpoint_paused"}
             }
           } =
             ctx.token
             |> json_conn(:post, "/partner/v1/webhooks/#{id}/test")
             |> json_response(409)

    assert ctx.token
           |> json_conn(:post, "/partner/v1/webhooks/#{Ecto.UUID.generate()}/test")
           |> json_response(404)
  end

  defp provision(org, site, grants, namespace \\ "erp") do
    {:ok, integration} =
      Partners.create_integration(org.id, %{
        role: :manufacturer,
        namespace: namespace,
        site_ids: [site.id],
        grants: grants
      })

    {:ok, token} = Partners.issue_credential(integration.id)
    token
  end

  defp json_conn(token, method, path, body \\ nil) do
    conn = put_req_header(build_conn(), "authorization", "Bearer " <> token)

    case body do
      nil ->
        dispatch(conn, ThamaniDawaWeb.Endpoint, method, path)

      body ->
        conn =
          if method == :post and path == "/partner/v1/webhooks",
            do: put_req_header(conn, "idempotency-key", Ecto.UUID.generate()),
            else: conn

        conn
        |> put_req_header("content-type", "application/json")
        |> dispatch(ThamaniDawaWeb.Endpoint, method, path, Jason.encode!(body))
    end
  end
end
