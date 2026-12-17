defmodule ThamaniDawaWeb.SimulatorLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.UserAuth

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

  describe "distributor" do
    setup %{conn: conn} do
      user = distributor_user_fixture(%{roles: [:admin, :distributor]})
      %{conn: log_in(conn, user)}
    end

    test "shows the consignment, label, journey and cost", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/simulator")

      for id <-
            ~w(#sim-form #sim-totals #sim-pallet-label #sim-cases #sim-scan-form #sim-journey #sim-cost #sim-rates) do
        assert has_element?(view, id)
      end

      assert has_element?(view, "#sim-step-receive .td-badge", "You")
    end

    test "changing the plan updates the hierarchy", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/simulator")

      view
      |> form("#sim-form", sim: %{units_per_case: "5", cases_per_pallet: "3", pallets: "2"})
      |> render_change()

      assert has_element?(view, "#sim-case-3")
      refute has_element?(view, "#sim-case-4")
      assert has_element?(view, "#sim-pallet-2")
      assert has_element?(view, "#sim-total-units", "30")
    end

    test "opening a case lists its serials", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/simulator")

      view |> element("#sim-open-case-2") |> render_click()

      assert has_element?(view, "#sim-case-2-detail")
      assert has_element?(view, "#sim-units-2 tbody tr")
    end

    test "scans resolve without receiving anything", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/distributor/simulator")

      view |> element("#sim-sample-pallet") |> render_click()
      assert has_element?(view, "#sim-scan-result", "Pallet")

      view |> element("#sim-sample-unit") |> render_click()
      assert has_element?(view, "#sim-scan-result", "Single pack")

      view |> form("#sim-scan-form", scan: %{code: "nope"}) |> render_submit()
      assert has_element?(view, "#sim-scan-result", "Not recognised")

      assert Repo.aggregate(GoodsReceipt, :count) == 0
    end
  end

  test "manufacturers get their own view", %{conn: conn} do
    user = manufacturer_user_fixture()
    {:ok, view, _html} = live(log_in(conn, user), ~p"/manufacturer/simulator")

    assert has_element?(view, "#sim-step-serialise .td-badge", "You")
    assert has_element?(view, "#sim-cost")
  end
end
