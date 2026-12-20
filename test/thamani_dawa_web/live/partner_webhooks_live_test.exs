defmodule ThamaniDawaWeb.PartnerWebhooksLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawa.Partners.Webhooks.Delivery
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    site = site_fixture(%{organization_id: org.id, activities: [:manufacturing]})
    admin = user_fixture(%{organization_id: org.id, roles: [:admin]})

    {:ok, integration} =
      Partners.create_integration(org.id, %{
        namespace: "erp",
        role: :manufacturer,
        site_ids: [site.id],
        grants: ["webhooks:manage"]
      })

    %{
      conn: log_in_user(conn, admin),
      org: org,
      integration: integration,
      path: ~p"/org/partner-api/#{integration.id}/webhooks"
    }
  end

  test "adds an endpoint for chosen events and shows its secret once", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path)
    assert has_element?(view, "#endpoints-empty")

    view |> element("#new-endpoint") |> render_click()
    assert_patch(view, ctx.path <> "/new")

    # Selecting a group's "Clear" drops its events from the form.
    view |> element("#toggle-group-batches") |> render_click()
    refute has_element?(view, "input[value='batch.created'][checked]")
    assert has_element?(view, "input[value='order.created'][checked]")

    view
    |> form("#endpoint-form",
      webhook: %{
        url: "https://erp.example.com/hooks",
        mode: "selected",
        event_types: ["order.created", "outbound_shipment.dispatched"]
      }
    )
    |> render_submit()

    assert view |> element("#webhook-secret") |> render() =~ "whsec_"
    [endpoint] = Webhooks.list_endpoints(ctx.integration)
    assert Enum.sort(endpoint.event_types) == ["order.created", "outbound_shipment.dispatched"]

    view |> element("#dismiss-webhook-secret") |> render_click()
    refute has_element?(view, "#webhook-secret")
    assert has_element?(view, "#webhook-endpoints")
  end

  test "subscribing to all events stores the wildcard", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path <> "/new")

    view
    |> form("#endpoint-form", webhook: %{url: "https://erp.example.com/all", mode: "all"})
    |> render_change()

    refute has_element?(view, "#event-picker")

    view
    |> form("#endpoint-form", webhook: %{url: "https://erp.example.com/all", mode: "all"})
    |> render_submit()

    assert [%{event_types: ["*"]}] = Webhooks.list_endpoints(ctx.integration)
  end

  test "edits, pauses, tests, rotates and removes an endpoint", ctx do
    {:ok, endpoint, _secret} =
      Webhooks.create_endpoint(ctx.integration, %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["order.created"]
      })

    {:ok, view, _html} = live(ctx.conn, ctx.path <> "/#{endpoint.id}/edit")

    view
    |> form("#endpoint-form",
      webhook: %{
        url: "https://erp.example.com/v2",
        mode: "selected",
        event_types: ["batch.completed"]
      }
    )
    |> render_submit()

    assert_patch(view, ctx.path)
    endpoint = Repo.reload(endpoint)
    assert endpoint.url == "https://erp.example.com/v2"
    assert endpoint.event_types == ["batch.completed"]

    view |> element("#test-endpoint-#{endpoint.id}") |> render_click()
    assert [%Delivery{event_type: "webhook.test"}] = Repo.all(Delivery)

    view |> element("#toggle-endpoint-#{endpoint.id}") |> render_click()
    refute Repo.reload(endpoint).active
    refute has_element?(view, "#test-endpoint-#{endpoint.id}")

    view |> element("#rotate-endpoint-#{endpoint.id}") |> render_click()
    view |> element("#confirm-rotate-secret") |> render_click()
    assert view |> element("#webhook-secret") |> render() =~ "whsec_"
    assert Repo.reload(endpoint).previous_secret == endpoint.secret

    view |> element("#dismiss-webhook-secret") |> render_click()
    view |> element("#delete-endpoint-#{endpoint.id}") |> render_click()
    view |> element("#confirm-delete-endpoint") |> render_click()
    assert Webhooks.list_endpoints(ctx.integration) == []
    assert has_element?(view, "#endpoints-empty")
  end

  test "lists, filters and opens deliveries, and redelivers one", ctx do
    {:ok, endpoint, _secret} =
      Webhooks.create_endpoint(ctx.integration, %{
        "url" => "https://erp.example.com/hooks",
        "event_types" => ["*"]
      })

    {:ok, 1} = Webhooks.emit(ctx.integration, "batch.created", %{"id" => 1})
    {:ok, _test} = Webhooks.send_test(endpoint)

    [failed | _] = Repo.all(Delivery)
    failed |> Ecto.Changeset.change(state: "failed", last_error: "HTTP 500") |> Repo.update!()

    {:ok, view, _html} = live(ctx.conn, ctx.path <> "/deliveries")
    assert has_element?(view, "#webhook-deliveries tr", "batch.created")
    assert has_element?(view, "#webhook-deliveries tr", "webhook.test")

    view |> element("#deliveries-state-failed") |> render_click()
    assert_patch(view, ctx.path <> "/deliveries?state=failed")
    assert has_element?(view, "#webhook-deliveries tr", failed.event_type)
    refute has_element?(view, "#redeliver-#{other_id(failed)}")

    view |> element("#redeliver-#{failed.id}") |> render_click()
    assert Repo.reload(failed).state == "pending"

    {:ok, view, _html} = live(ctx.conn, ctx.path <> "/deliveries?delivery=#{failed.id}")
    assert has_element?(view, "#delivery-drawer")
    assert view |> element("#delivery-payload") |> render() =~ failed.event_id
  end

  test "the event catalogue shows the role's events with sample payloads", ctx do
    {:ok, view, _html} = live(ctx.conn, ctx.path <> "/events")

    assert has_element?(view, "#event-order\\.created")
    assert has_element?(view, "#event-batch\\.completed")
    refute has_element?(view, "#event-receipt\\.created")

    view |> element("#sample-batch\\.completed") |> render_click()
    assert view |> element("#sample-payload") |> render() =~ "batch.completed"
  end

  test "another organization's integration is not found", ctx do
    other = organization_fixture(%{operating_models: [:manufacturer]})
    other_site = site_fixture(%{organization_id: other.id, activities: [:manufacturing]})

    {:ok, foreign} =
      Partners.create_integration(other.id, %{
        namespace: "theirs",
        role: :manufacturer,
        site_ids: [other_site.id],
        grants: ["webhooks:manage"]
      })

    assert {:error, {:live_redirect, %{to: "/org/partner-api"}}} =
             live(ctx.conn, ~p"/org/partner-api/#{foreign.id}/webhooks")
  end

  defp other_id(delivery) do
    Repo.one!(from d in Delivery, where: d.id != ^delivery.id, select: d.id, limit: 1)
  end
end
