defmodule ThamaniDawaWeb.SerialisationBalanceLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawaWeb.UserAuth

  @manage "#manage-serialisation[href='https://gs1kenya.org/healthcare'][target='_blank']"

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

  defp user_for(:distributor), do: distributor_user_fixture(%{roles: [:admin, :distributor]})

  defp user_for(:manufacturer) do
    org = OrganizationsFixtures.organization_fixture(%{operating_models: [:manufacturer]})
    AccountsFixtures.staff_fixture(%{organization_id: org.id, roles: [:admin, :manufacturer]})
  end

  for portal <- [:distributor, :manufacturer] do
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
    {:ok, view, _html} = live(log_in(conn, user_for(:distributor)), ~p"/distributor/billing")
    render_async(view)

    assert has_element?(view, "#balance-generated", "7")
    assert has_element?(view, "#balance-next-billing")
    refute has_element?(view, "#balance-remaining")
  end

  test "a missing key points to API keys and an outage can be retried", %{conn: conn} do
    MemberApiStub.put_balance({:error, :unconfigured})
    {:ok, view, _html} = live(log_in(conn, user_for(:distributor)), ~p"/distributor/billing")
    render_async(view)
    assert has_element?(view, "#balance-api-keys[href='/distributor/api-keys']")
    assert has_element?(view, @manage)

    MemberApiStub.put_balance({:ok, MemberApiStub.balance()})
    view |> element("#refresh-balance") |> render_click()
    render_async(view)
    assert has_element?(view, "#serialisation-balance")
  end

  test "the balance link is organization-wide, never in a site's menu", %{conn: conn} do
    user = user_for(:manufacturer)
    link = "a.td-nav-item[href='/org/billing']"

    {:ok, view, _html} = live(log_in(conn, user), ~p"/org/billing")
    render_async(view)
    assert has_element?(view, link)
    assert has_element?(view, "#serialisation-balance")

    site = warehouse_fixture(user.organization_id, %{activities: [:manufacturing]})

    {:ok, user} =
      user
      |> ThamaniDawa.Accounts.Scope.for_user()
      |> ThamaniDawa.Accounts.switch_current_site(site.id)

    {:ok, view, _html} = live(log_in(conn, user), ~p"/manufacturer")
    refute has_element?(view, link)
    refute has_element?(view, "a.td-nav-item[href='/manufacturer/billing']")
  end

  test "past invoices stay readable", %{conn: conn} do
    user = user_for(:distributor)
    payment = prepay_allowance_fixture(user.organization_id, user, 200)
    {:ok, view, _html} = live(log_in(conn, user), ~p"/distributor/billing")
    assert has_element?(view, "#view-invoice-#{payment.id}", payment.invoice_number)
  end
end
