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

    assert %{"data" => %{"id" => ^delivery_id}} =
             ctx.token
             |> json_conn(:post, "/partner/v1/webhook-deliveries/#{delivery_id}/redeliver", %{})
             |> json_response(202)
  end

  test "SSCC contents validate the check digit before calling GS1", ctx do
    assert %{"error" => %{"code" => "validation_failed"}} =
             ctx.token
             |> json_conn(:get, "/partner/v1/ssccs/123456789012345678")
             |> json_response(422)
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
        conn
        |> put_req_header("content-type", "application/json")
        |> dispatch(ThamaniDawaWeb.Endpoint, method, path, Jason.encode!(body))
    end
  end
end
