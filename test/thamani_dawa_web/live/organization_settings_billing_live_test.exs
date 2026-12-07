defmodule ThamaniDawaWeb.OrganizationSettingsBillingLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.ManufacturerFixtures
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.UserAuth

  @billing "/manufacturer/settings?tab=billing"

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

  defp manufacturer_admin do
    org = OrganizationsFixtures.organization_fixture(%{operating_models: [:manufacturer]})
    AccountsFixtures.staff_fixture(%{organization_id: org.id, roles: [:admin, :manufacturer]})
  end

  defp prepay_balance do
    {:ok,
     MemberApiStub.balance(%{
       plan: "prepay",
       quantity_limit: 100_000,
       remaining: 75_000,
       available: 75_100
     })}
  end

  test "the dashboard balance card opens the settings Billing tab", %{conn: conn} do
    MemberApiStub.put_balance(prepay_balance())
    conn = log_in(conn, manufacturer_admin())

    {:ok, dashboard, _html} = live(conn, ~p"/manufacturer")
    render_async(dashboard)

    assert has_element?(dashboard, "main", "75,000 serials left")
    assert has_element?(dashboard, "#stat-manufacturer-balance[href='#{@billing}']")

    {:ok, view, _html} = live(conn, @billing)
    render_async(view)
    assert has_element?(view, "#billing-remaining", "75,000")
  end

  test "flex without current cycle dates shows no split", %{conn: conn} do
    {:ok, view, _html} = live(log_in(conn, manufacturer_admin()), @billing)
    render_async(view)

    assert has_element?(view, "#billing-generated", "7")
    assert has_element?(view, "#billing-plan-tile", "Active")
    assert has_element?(view, "#billing-cycle", "Not reported by GS1 Kenya")
    assert has_element?(view, "#billing-buffer", "of 100")
    assert has_element?(view, "#billing-updated", "from GS1 Kenya")
    assert has_element?(view, "#billing-invoices")
    refute has_element?(view, "#billing-split")
    refute has_element?(view, "#billing-usage")
    refute has_element?(view, "#billing-alert")
  end

  test "flex splits GS1's figure and lists this cycle's batches", %{conn: conn} do
    MemberApiStub.put_balance(
      {:ok,
       MemberApiStub.balance(%{generated: 500, next_billing_date: Date.add(Date.utc_today(), 10)})}
    )

    user = manufacturer_admin()
    product = ManufacturerFixtures.manufacturer_product_fixture(user.organization_id)
    batch = ManufacturerFixtures.manufacturer_batch_fixture(user.organization_id, product.id)

    for n <- 1..3 do
      Repo.insert!(%Serial{
        serial: "S#{n}-#{System.unique_integer([:positive])}",
        organization_id: user.organization_id,
        manufacturer_product_id: product.id,
        manufacturer_batch_id: batch.id
      })
    end

    {:ok, view, _html} = live(log_in(conn, user), @billing)
    render_async(view)

    assert has_element?(view, "#billing-split", "3 via Thamani Dawa · 497 elsewhere")
    assert has_element?(view, "#billing-cycle", "Resets in 10 days")
    assert has_element?(view, "#billing-usage-#{product.id}", product.name)
    refute has_element?(view, "#billing-usage-more")
    refute has_element?(view, "#billing-alert")
  end

  test "an overdue plan with a passed billing date warns and skips the split", %{conn: conn} do
    MemberApiStub.put_balance(
      {:ok,
       MemberApiStub.balance(%{
         status: "overdue",
         next_billing_date: Date.add(Date.utc_today(), -30)
       })}
    )

    {:ok, view, _html} = live(log_in(conn, manufacturer_admin()), @billing)
    render_async(view)

    assert has_element?(view, "#billing-alert.is-danger", "Payment overdue")
    assert has_element?(view, "#billing-alert", "has passed")
    assert has_element?(view, "#billing-alert-action", "Pay on GS1 Kenya")
    assert has_element?(view, "#billing-plan-tile", "Overdue")
    assert has_element?(view, "#billing-cycle", "Date passed")
    refute has_element?(view, "#billing-plan")
    refute has_element?(view, "#billing-split")
    refute has_element?(view, "#billing-usage")
  end

  test "a low Flex buffer warns and offers to settle", %{conn: conn} do
    MemberApiStub.put_balance(
      {:ok, MemberApiStub.balance(%{buffer_limit: 100, buffer_used: 90, available: 10})}
    )

    {:ok, view, _html} = live(log_in(conn, manufacturer_admin()), @billing)
    render_async(view)

    assert has_element?(view, "#billing-alert", "Buffer running low")
    refute has_element?(view, "#billing-alert.is-danger")
    assert has_element?(view, "#billing-plan-tile", "Running low")
    assert has_element?(view, "#billing-buffer", "90% used")
  end

  test "only the top five products are listed", %{conn: conn} do
    MemberApiStub.put_balance(
      {:ok,
       MemberApiStub.balance(%{generated: 500, next_billing_date: Date.add(Date.utc_today(), 10)})}
    )

    user = manufacturer_admin()

    for n <- 1..6 do
      product = ManufacturerFixtures.manufacturer_product_fixture(user.organization_id)
      batch = ManufacturerFixtures.manufacturer_batch_fixture(user.organization_id, product.id)

      for _ <- 1..n do
        Repo.insert!(%Serial{
          serial: "S#{System.unique_integer([:positive])}",
          organization_id: user.organization_id,
          manufacturer_product_id: product.id,
          manufacturer_batch_id: batch.id
        })
      end
    end

    {:ok, view, _html} = live(log_in(conn, user), @billing)
    render_async(view)

    assert has_element?(view, "#billing-usage-more", "+ 1 more product · 1 serials")
  end

  test "an outage can be retried", %{conn: conn} do
    MemberApiStub.put_balance({:error, :unavailable})
    {:ok, view, _html} = live(log_in(conn, manufacturer_admin()), @billing)
    render_async(view)
    assert has_element?(view, "#billing-error")

    MemberApiStub.put_balance({:ok, MemberApiStub.balance()})
    view |> element("#billing-refresh") |> render_click()
    render_async(view)
    assert has_element?(view, "#billing-balance")
  end

  test "org billing keeps the last balance when refresh fails", %{conn: conn} do
    MemberApiStub.put_balance(prepay_balance())

    {:ok, view, _html} = live(log_in(conn, manufacturer_admin()), ~p"/org/settings?tab=billing")

    render_async(view)
    assert has_element?(view, "#billing-remaining", "75,000")

    MemberApiStub.put_balance({:error, :unavailable})
    view |> element("#billing-refresh") |> render_click()
    render_async(view)

    assert has_element?(view, "#billing-remaining", "75,000")
    assert has_element?(view, "#billing-refresh-error", "Showing the last balance")
    refute has_element?(view, "#billing-error")
  end

  test "billing sits under Org settings, never as its own menu item", %{conn: conn} do
    {:ok, view, _html} = live(log_in(conn, manufacturer_admin()), ~p"/org/settings?tab=billing")
    render_async(view)
    assert has_element?(view, "#settings-tab-billing")
    assert has_element?(view, "#billing-balance")
    refute has_element?(view, "a.td-nav-item[href='/org/billing']")
  end
end
