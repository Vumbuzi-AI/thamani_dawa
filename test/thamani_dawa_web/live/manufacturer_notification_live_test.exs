defmodule ThamaniDawaWeb.ManufacturerNotificationLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Notifications
  alias ThamaniDawa.Notifications.{Delivery, Rule}
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    org = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(org.id)
    admin = staff_fixture(%{organization_id: org.id, role: :admin, site_id: site.id})

    %{
      conn: log_in_user(conn, admin),
      org: org,
      site: site,
      scope: Authorization.scope_for_user(admin)
    }
  end

  defp active_rule!(scope, attrs \\ %{}) do
    {:ok, rule} =
      Notifications.create_draft(
        scope,
        Enum.into(attrs, %{trigger: "dispatched", recipients: ["qa@acmepharma.com"]})
      )

    {:ok, rule} = Notifications.activate_rule(scope, rule)
    rule
  end

  test "lists rules and pauses one with its switch", %{conn: conn, scope: scope} do
    rule = active_rule!(scope)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications")

    assert has_element?(view, "#rule-#{rule.id}", "A shipment is dispatched")
    view |> element("#toggle-rule-#{rule.id}") |> render_click()

    assert Repo.get!(Rule, rule.id).status == "paused"
  end

  test "shows the empty state with no rules", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications")
    assert has_element?(view, "#notification-rules-empty")
  end

  test "a ready-made rule goes straight to who gets it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/new")

    {:error, {:live_redirect, %{to: to}}} =
      view |> element("#template-partner_dispatch") |> render_click()

    assert to =~ "step=who"
    rule = Repo.one!(Rule)
    assert rule.trigger == "dispatched"
    assert rule.status == "draft"
  end

  test "setting up and turning on a rule", %{conn: conn, scope: scope} do
    {:ok, rule} = Notifications.create_draft(scope, %{trigger: "serials_created"})
    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/#{rule.id}?step=who")

    view |> element("#step-next") |> render_click()
    assert render(view) =~ "Add at least one email address."

    view |> form("#email-form", %{email: "qa@gmial.com"}) |> render_submit()
    assert has_element?(view, "#email-suggestion", "qa@gmail.com")

    view |> element("#use-suggestion") |> render_click()
    assert Repo.get!(Rule, rule.id).recipients == ["qa@gmail.com"]

    view |> form("#email-form", %{email: "not-an-email"}) |> render_submit()
    assert render(view) =~ "doesn&#39;t look like an email address"

    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/#{rule.id}?step=review")
    assert has_element?(view, "#email-preview")

    view |> element("#activate-rule") |> render_click()
    assert has_element?(view, "#done-modal")
    assert Repo.get!(Rule, rule.id).status == "active"
  end

  test "starting from scratch can pick any step", %{conn: conn, scope: scope} do
    {:ok, rule} = Notifications.create_draft(scope, %{trigger: "serials_created"})
    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/#{rule.id}?step=when")

    for trigger <- ~w(dispatched shipper_packed damaged pallet_built) do
      view |> element("#trigger-#{trigger}") |> render_click()
      assert Repo.get!(Rule, rule.id).trigger == trigger
    end

    view |> element("#grouping-each") |> render_click()
    assert Repo.get!(Rule, rule.id).grouping == "each"
  end

  test "picking only some products searches the catalogue", %{conn: conn, scope: scope, org: org} do
    product = manufacturer_product_fixture(org.id, %{name: "Amoxicillin 250mg"})
    {:ok, rule} = Notifications.create_draft(scope, %{trigger: "dispatched"})
    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/#{rule.id}?step=products")

    view |> element("#products-some") |> render_click()
    view |> form("#product-search-form", %{q: "amox"}) |> render_change()
    view |> element("#add-product-#{product.id}") |> render_click()

    assert Repo.get!(Rule, rule.id).product_ids == [product.id]
  end

  test "the change modal reverts on cancel", %{conn: conn, scope: scope} do
    rule = active_rule!(scope)
    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/#{rule.id}")

    view |> element("#change-when") |> render_click()
    view |> element("#change-modal #trigger-damaged") |> render_click()
    assert Repo.get!(Rule, rule.id).trigger == "damaged"

    view |> element("#modal-cancel") |> render_click()
    assert Repo.get!(Rule, rule.id).trigger == "dispatched"
  end

  test "a failed email can be sent again", %{conn: conn, scope: scope, org: org} do
    rule = active_rule!(scope)

    delivery =
      Repo.insert!(%Delivery{
        organization_id: org.id,
        rule_id: rule.id,
        trigger: "dispatched",
        event_key: "dispatched:shipment_id=1",
        recipients: ["qa@acmepharma.com"],
        subject: "Shipment SHP-1 has left",
        status: "failed",
        error: "timeout",
        link_expires_at: DateTime.utc_now(:second)
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/sent")
    assert has_element?(view, "#delivery-#{delivery.id}", "Failed")

    view |> element("#resend-#{delivery.id}") |> render_click()
    assert Repo.get!(Delivery, delivery.id).status == "queued"
  end

  test "download links of a sent email can be turned off", %{conn: conn, scope: scope, org: org} do
    rule = active_rule!(scope)

    delivery =
      Repo.insert!(%Delivery{
        organization_id: org.id,
        rule_id: rule.id,
        trigger: "dispatched",
        event_key: "dispatched:shipment_id=2",
        recipients: ["qa@acmepharma.com"],
        subject: "Shipment SHP-2 has left",
        status: "sent",
        token_hash: :crypto.hash(:sha256, "t"),
        link_expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/notifications/sent")
    view |> element("#revoke-#{delivery.id}") |> render_click()

    assert %DateTime{} = Repo.get!(Delivery, delivery.id).link_revoked_at
  end

  test "people without settings permission can't open it", %{org: org} do
    operator = manufacturer_user_fixture(%{organization_id: org.id})
    conn = log_in_user(build_conn(), operator)

    assert {:error, {_kind, _}} = live(conn, ~p"/manufacturer/notifications")
  end
end
