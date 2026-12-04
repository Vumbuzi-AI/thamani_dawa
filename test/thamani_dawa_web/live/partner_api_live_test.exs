defmodule ThamaniDawaWeb.PartnerApiLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.Integration
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    org = organization_fixture(%{operating_models: [:manufacturer]})
    site = site_fixture(%{organization_id: org.id, activities: [:manufacturing]})
    admin = user_fixture(%{organization_id: org.id, roles: [:admin]})
    %{conn: log_in_user(conn, admin), org: org, site: site}
  end

  test "creates an integration, shows its key once, and the key authenticates", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")
    assert has_element?(view, "#integrations-empty")

    view |> element("#new-integration") |> render_click()
    assert_patch(view, ~p"/org/partner-api/new")

    # Selecting the role preselects every eligible site and the role's grants.
    assert has_element?(
             view,
             "input[name='integration[site_ids][]'][value='#{ctx.site.id}'][checked]"
           )

    assert has_element?(view, "input[value='serial_batches:write'][checked]")

    view
    |> form("#integration-form", integration: %{namespace: "sap-erp"})
    |> render_submit()

    assert_patch(view, ~p"/org/partner-api")
    token = view |> element("#issued-token") |> render() |> extract_token()

    assert [%Integration{namespace: "sap-erp", role: :manufacturer} = integration] =
             Repo.all(Integration)

    assert integration.organization_id == ctx.org.id
    assert {:ok, %Integration{}} = Partners.authenticate(token)

    view |> element("#done-issued") |> render_click()
    refute has_element?(view, "#issued-token")
    assert has_element?(view, "#integration-#{integration.id}")
  end

  test "revoking a key stops it authenticating; disabling hides key generation", ctx do
    {:ok, integration} =
      Partners.create_integration(ctx.org.id, %{
        namespace: "wms",
        role: :manufacturer,
        site_ids: [ctx.site.id],
        grants: ["events:read"]
      })

    {:ok, token} = Partners.issue_credential(integration.id)
    ["tdp_" <> credential_id, _] = String.split(token, ".")

    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")

    view |> element("#revoke-#{credential_id}") |> render_click()
    view |> element("#confirm-revoke-key") |> render_click()

    refute has_element?(view, "#credential-#{credential_id}")
    assert {:error, :unauthorized} = Partners.authenticate(token)

    view |> element("#toggle-#{integration.id}") |> render_click()
    refute has_element?(view, "#issue-key-#{integration.id}")
    refute Repo.reload!(integration).active
  end

  test "rejects an invalid name without creating anything", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api/new")

    view
    |> form("#integration-form", integration: %{namespace: "Bad Name!"})
    |> render_submit()

    assert Repo.all(Integration) == []
    assert has_element?(view, "#integration-form")
  end

  test "documentation lists only endpoints for the organization's roles", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api/docs")

    assert has_element?(view, "#partner-api-docs")
    assert has_element?(view, "#base-url", "https://thamanidawa.com/partner/v1")
    assert has_element?(view, "#post-serial-batches")
    assert has_element?(view, "#get-events")
    refute has_element?(view, "#post-imports")
  end

  test "another organization's integrations are not visible", ctx do
    other = organization_fixture(%{operating_models: [:manufacturer]})
    other_site = site_fixture(%{organization_id: other.id, activities: [:manufacturing]})

    {:ok, foreign} =
      Partners.create_integration(other.id, %{
        namespace: "theirs",
        role: :manufacturer,
        site_ids: [other_site.id],
        grants: ["events:read"]
      })

    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")
    refute has_element?(view, "#integration-#{foreign.id}")

    render_hook(view, "issue_key", %{"id" => foreign.id})
    assert Repo.preload(foreign, :credentials).credentials == []
  end

  test "manages webhook endpoints for an integration", ctx do
    {:ok, integration} =
      Partners.create_integration(ctx.org.id, %{
        namespace: "erp",
        role: :manufacturer,
        site_ids: [ctx.site.id],
        grants: ["webhooks:manage"]
      })

    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")
    view |> element("#webhooks-#{integration.id}") |> render_click()
    assert_patch(view, ~p"/org/partner-api/#{integration.id}/webhooks")

    view
    |> form("#webhook-form", webhook: %{url: "https://erp.example.com/hooks"})
    |> render_submit()

    assert view |> element("#webhook-secret") |> render() =~ "whsec_"
    [endpoint] = ThamaniDawa.Partners.Webhooks.list_endpoints(integration)
    assert endpoint.event_types == ThamaniDawa.Partners.Webhooks.event_types()

    view |> element("#delete-endpoint-#{endpoint.id}") |> render_click()
    refute has_element?(view, "#endpoint-#{endpoint.id}")
  end

  defp extract_token(html) do
    [token] = Regex.run(~r/tdp_[A-Za-z0-9_.-]+/, html)
    token
  end
end
