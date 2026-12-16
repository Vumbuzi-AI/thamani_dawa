defmodule ThamaniDawaWeb.DistributorNotificationLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ProductsFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Notifications
  alias ThamaniDawa.Notifications.{Delivery, Rule}
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    org = distributor_organization_fixture()
    site = warehouse_fixture(org.id)
    admin = staff_fixture(%{organization_id: org.id, role: :admin, site_id: site.id})
    %{conn: log_in_user(conn, admin), org: org, scope: Authorization.scope_for_user(admin)}
  end

  test "distributor shell links to rules and offers relevant templates", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/email-rules")
    assert has_element?(view, "#notification-rules-empty")
    assert has_element?(view, "a.td-nav-item[href='/distributor/email-rules']")
    assert has_element?(view, "#new-notification-rule[href='/distributor/email-rules/new']")

    {:ok, view, _html} = live(conn, ~p"/distributor/email-rules/new")
    assert has_element?(view, "#template-received_team")
    assert has_element?(view, "#template-distributor_dispatch")
    refute has_element?(view, "#template-partner_serials")

    {:error, {:live_redirect, %{to: to}}} =
      view |> element("#template-received_team") |> render_click()

    rule = Repo.one!(Rule)
    assert rule.trigger == "stock_received"
    assert to == "/distributor/email-rules/#{rule.id}?step=who&flow=quick"
  end

  test "sets up recipients, previews, activates and pauses a distributor rule", ctx do
    {:ok, rule} = Notifications.create_draft(ctx.scope, %{trigger: "stock_received"})
    {:ok, view, _html} = live(ctx.conn, "/distributor/email-rules/#{rule.id}?step=who")
    view |> form("#email-form", %{email: "warehouse@acmepharma.com"}) |> render_submit()

    {:ok, view, _html} = live(ctx.conn, "/distributor/email-rules/#{rule.id}?step=review")
    assert has_element?(view, "#email-preview")
    view |> element("#activate-rule") |> render_click()
    assert has_element?(view, "#done-modal")
    assert has_element?(view, "#done-back[href='/distributor/email-rules']")
    assert Repo.get!(Rule, rule.id).status == "active"

    {:ok, view, _html} = live(ctx.conn, ~p"/distributor/email-rules")
    view |> element("#toggle-rule-#{rule.id}") |> render_click()
    assert Repo.get!(Rule, rule.id).status == "paused"
  end

  test "uses distributor products and limits the event choices", ctx do
    product = product_fixture(%{organization_id: ctx.org.id, generic_name: "Amoxicillin 250mg"})
    {:ok, rule} = Notifications.create_draft(ctx.scope, %{trigger: "stock_received"})
    {:ok, view, _html} = live(ctx.conn, "/distributor/email-rules/#{rule.id}?step=when")
    assert has_element?(view, "#trigger-stock_received")
    assert has_element?(view, "#trigger-shipment_dispatched")
    refute has_element?(view, "#trigger-serials_created")
    refute has_element?(view, "#trigger-damaged")

    view |> element("#trigger-shipment_dispatched") |> render_click()
    assert Repo.get!(Rule, rule.id).trigger == "shipment_dispatched"

    {:ok, view, _html} = live(ctx.conn, "/distributor/email-rules/#{rule.id}?step=products")
    view |> element("#products-some") |> render_click()
    view |> form("#product-search-form", %{q: product.gtin}) |> render_change()
    view |> element("#add-product-#{product.id}") |> render_click()
    assert Repo.get!(Rule, rule.id).product_ids == [product.id]
  end

  test "sent history retries failed distributor emails", ctx do
    {:ok, rule} =
      Notifications.create_draft(ctx.scope, %{
        trigger: "shipment_dispatched",
        recipients: ["warehouse@acmepharma.com"]
      })

    {:ok, rule} = Notifications.activate_rule(ctx.scope, rule)

    delivery =
      Repo.insert!(%Delivery{
        organization_id: ctx.org.id,
        rule_id: rule.id,
        trigger: "shipment_dispatched",
        event_key: "shipment_dispatched:distributor_shipment_id=1",
        status: "failed",
        subject: "Shipment DSP1 has left",
        error: "timeout"
      })

    {:ok, view, _html} = live(ctx.conn, ~p"/distributor/email-rules/sent")
    assert has_element?(view, "#delivery-#{delivery.id}")
    view |> element("#resend-#{delivery.id}") |> render_click()
    assert Repo.get!(Delivery, delivery.id).status == "queued"
  end

  test "the distributor rule list excludes manufacturer rules", ctx do
    {:ok, distributor_rule} = Notifications.create_draft(ctx.scope, %{trigger: "stock_received"})

    {:ok, manufacturer_rule} =
      Notifications.create_draft(ctx.scope, %{trigger: "serials_created"})

    {:ok, view, _html} = live(ctx.conn, ~p"/distributor/email-rules")
    assert has_element?(view, "#rule-#{distributor_rule.id}")
    refute has_element?(view, "#rule-#{manufacturer_rule.id}")
  end

  test "requires organization settings permission", %{org: org} do
    staff = distributor_user_fixture(%{organization_id: org.id})
    conn = log_in_user(build_conn(), staff)
    assert {:error, {:redirect, _}} = live(conn, ~p"/distributor/email-rules")
  end
end
