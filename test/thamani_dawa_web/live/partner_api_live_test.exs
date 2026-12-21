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
    ["td_live_" <> credential_id, _] = String.split(token, ".")

    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")

    view |> element("#revoke-#{credential_id}") |> render_click()
    view |> element("#confirm-revoke-key") |> render_click()

    refute has_element?(view, "#credential-#{credential_id}")
    assert {:error, :unauthorized} = Partners.authenticate(token)

    view |> element("#toggle-#{integration.id}") |> render_click()
    refute has_element?(view, "#issue-live-key-#{integration.id}")
    refute Repo.reload!(integration).active
  end

  test "an admin turns account test mode on and off; live keys are hidden while on", ctx do
    {:ok, integration} =
      Partners.create_integration(ctx.org.id, %{
        namespace: "wms",
        role: :manufacturer,
        site_ids: [ctx.site.id],
        grants: ["events:read"]
      })

    {:ok, live} = Partners.issue_credential(integration.id, :live)
    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")
    assert has_element?(view, "#issue-live-key-#{integration.id}")

    view |> element("#toggle-test-mode") |> render_click()

    assert Repo.get!(ThamaniDawa.Organizations.Organization, ctx.org.id).partner_test_mode
    refute has_element?(view, "#issue-live-key-#{integration.id}")
    assert has_element?(view, "#issue-test-key-#{integration.id}")
    assert {:ok, %{mode: :test}} = Partners.authenticate(live)

    view |> element("#toggle-test-mode") |> render_click()

    refute Repo.get!(ThamaniDawa.Organizations.Organization, ctx.org.id).partner_test_mode
    assert has_element?(view, "#issue-live-key-#{integration.id}")
    assert {:ok, %{mode: :live}} = Partners.authenticate(live)
  end

  test "rejects an invalid name without creating anything", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api/new")

    view
    |> form("#integration-form", integration: %{namespace: "Bad Name!"})
    |> render_submit()

    assert Repo.all(Integration) == []
    assert has_element?(view, "#integration-form")
  end

  test "the documentation tab opens the shared API reference", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")
    assert has_element?(view, ~s(#tab-docs[href="/docs/reference"]))

    assert {:error, {:redirect, %{to: "/docs/reference"}}} =
             live(ctx.conn, ~p"/org/partner-api/docs")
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

  test "the Webhooks button opens the integration's webhooks page", ctx do
    {:ok, integration} =
      Partners.create_integration(ctx.org.id, %{
        namespace: "erp",
        role: :manufacturer,
        site_ids: [ctx.site.id],
        grants: ["webhooks:manage"]
      })

    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")

    assert {:error, {:live_redirect, %{to: to}}} =
             view |> element("#webhooks-#{integration.id}") |> render_click()

    assert to == ~p"/org/partner-api/#{integration.id}/webhooks"
  end

  defp extract_token(html) do
    [token] = Regex.run(~r/td_(?:live|test)_[A-Za-z0-9_.-]+/, html)
    token
  end

  test "explains the API on its tabs", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/org/partner-api")

    view |> element("#tab-start") |> render_click()
    assert has_element?(view, "#partner-getting-started")

    view |> element("#tab-permissions") |> render_click()
    assert has_element?(view, "#grant-serial_batches-write")

    view |> element("#tab-usage") |> render_click()
    assert has_element?(view, "#partner-token-usage")
  end
end
