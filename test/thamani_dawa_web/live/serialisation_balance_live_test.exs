defmodule ThamaniDawaWeb.SerialisationBalanceLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures, only: [warehouse_fixture: 2]

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawaWeb.UserAuth

  @manage "#manage-serialisation[href='https://gs1kenya.org/healthcare'][target='_blank']"

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

  defp user_for(:manufacturer) do
    org = OrganizationsFixtures.organization_fixture(%{operating_models: [:manufacturer]})
    AccountsFixtures.staff_fixture(%{organization_id: org.id, roles: [:admin, :manufacturer]})
  end

  for portal <- [:manufacturer] do
    test "#{portal} sees the GS1 balance and can only change it on GS1 Kenya", %{conn: conn} do
      MemberApiStub.put_balance(
        {:ok,
         MemberApiStub.balance(%{
           plan: "prepay",
           quantity_limit: 100_000,
           remaining: 75_000,
           available: 75_100
         })}
      )

      conn = log_in(conn, user_for(unquote(portal)))
      {:ok, view, _html} = live(conn, "/#{unquote(portal)}/billing")
      render_async(view)

      assert has_element?(view, "#balance-remaining", "75,000")
      assert has_element?(view, "#balance-plan", "Prepay")
      assert has_element?(view, @manage)
      refute has_element?(view, "#distributor-buy-bundle")

      {:ok, dashboard, _html} = live(conn, "/#{unquote(portal)}")
      render_async(dashboard)
      assert has_element?(dashboard, "main", "75,000 serials left")
    end
  end

  test "flex shows this cycle's usage", %{conn: conn} do
    {:ok, view, _html} = live(log_in(conn, user_for(:manufacturer)), ~p"/manufacturer/billing")
    render_async(view)

    assert has_element?(view, "#balance-generated", "7")
    assert has_element?(view, "#balance-next-billing")
    refute has_element?(view, "#balance-remaining")
  end

  test "a missing key points to API keys and an outage can be retried", %{conn: conn} do
    MemberApiStub.put_balance({:error, :unconfigured})
    {:ok, view, _html} = live(log_in(conn, user_for(:manufacturer)), ~p"/manufacturer/billing")
    render_async(view)
    assert has_element?(view, "#balance-api-keys[href='/manufacturer/settings?tab=integrations']")
    assert has_element?(view, @manage)

    MemberApiStub.put_balance({:ok, MemberApiStub.balance()})
    view |> element("#refresh-balance") |> render_click()
    render_async(view)
    assert has_element?(view, "#serialisation-balance")
  end

  test "a failed refresh keeps the last balance", %{conn: conn} do
    MemberApiStub.put_balance(
      {:ok,
       MemberApiStub.balance(%{
         plan: "prepay",
         quantity_limit: 100_000,
         remaining: 75_000,
         available: 75_100
       })}
    )

    {:ok, view, _html} = live(log_in(conn, user_for(:manufacturer)), ~p"/manufacturer/billing")
    render_async(view)
    assert has_element?(view, "#balance-remaining", "75,000")

    MemberApiStub.put_balance({:error, :unavailable})
    view |> element("#refresh-balance") |> render_click()
    render_async(view)

    assert has_element?(view, "#balance-remaining", "75,000")
    assert has_element?(view, "#balance-refresh-error", "Showing the last balance")
    refute has_element?(view, "#balance-error")
  end

  test "org billing keeps the last balance when refresh fails", %{conn: conn} do
    MemberApiStub.put_balance(
      {:ok,
       MemberApiStub.balance(%{
         plan: "prepay",
         quantity_limit: 100_000,
         remaining: 75_000,
         available: 75_100
       })}
    )

    {:ok, view, _html} =
      live(log_in(conn, user_for(:manufacturer)), ~p"/org/settings?tab=billing")

    render_async(view)
    assert has_element?(view, "#billing-balance", "75,000")

    MemberApiStub.put_balance({:error, :unavailable})
    view |> element("#billing-refresh") |> render_click()
    render_async(view)

    assert has_element?(view, "#billing-balance", "75,000")
    assert has_element?(view, "#billing-refresh-error", "Showing the last balance")
    refute has_element?(view, "#billing-error")
  end

  test "billing sits under Org settings, never as its own menu item", %{conn: conn} do
    user = user_for(:manufacturer)

    {:ok, view, _html} = live(log_in(conn, user), ~p"/org/settings?tab=billing")
    render_async(view)
    assert has_element?(view, "#settings-tab-billing")
    assert has_element?(view, "#billing-balance")
    refute has_element?(view, "a.td-nav-item[href='/org/billing']")
  end
end
