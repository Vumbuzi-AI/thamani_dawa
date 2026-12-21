defmodule ThamaniDawaWeb.SimulatorLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.UserAuth

  defp log_in(conn, user), do: conn |> init_test_session(%{}) |> UserAuth.log_in_user(user)

  defp go(view, step), do: view |> element("#sim-tab-#{step}") |> render_click()

  describe "public" do
    test "runs without logging in, with the demo product and sign-up CTAs", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/simulator")

      assert has_element?(view, "#sim-scene")
      assert has_element?(view, "#sim-stage-serialise .td-badge", "You")
      assert has_element?(view, "#sim-signup[href='/signup']")
      assert has_element?(view, "#sim-cta-signup[href='/signup']")
      assert has_element?(view, "#sim-as-manufacturer.is-active")
      refute has_element?(view, "#sim-product")
    end

    test "switches to the distributor's view", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/simulator?as=distributor")

      assert has_element?(view, "#sim-as-distributor.is-active")
      go(view, "receive")
      assert has_element?(view, "#sim-stage-receive .td-badge", "You")
    end

    test "cost uses list prices", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/simulator")
      go(view, "cost")
      assert has_element?(view, "#sim-cost", "list prices")
    end
  end

  describe "voice" do
    test "toggles narration of the current step", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/simulator")

      assert has_element?(view, "#sim-narrator[data-on='false']")
      assert has_element?(view, "#sim-narrator[data-say^='Step 1 of 6']")

      view |> element("#sim-voice-toggle") |> render_click()
      assert has_element?(view, "#sim-narrator[data-on='true']")
      assert has_element?(view, "#sim-voice-toggle[aria-pressed='true']")

      go(view, "pack")
      assert has_element?(view, "#sim-narrator[data-say^='Step 2 of 6']")
    end
  end

  describe "manufacturer" do
    setup %{conn: conn} do
      %{conn: log_in(conn, manufacturer_user_fixture())}
    end

    test "starts at serial generation with the scene and the event sent", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/manufacturer/simulator")

      assert has_element?(view, "#sim-form")
      assert has_element?(view, "#sim-scene")
      assert has_element?(view, "#sim-stage-serialise #sim-label-sheet .td-serial-label")
      assert has_element?(view, "#sim-tnt", "Commissioning")
      assert has_element?(view, "#sim-stage-serialise .td-badge", "You")

      assert has_element?(
               view,
               "#sim-gln-manufacturer",
               ThamaniDawa.Simulator.gln_of(:manufacturer)
             )

      assert has_element?(
               view,
               "#sim-gln-distributor",
               ThamaniDawa.Simulator.gln_of(:distributor)
             )

      assert has_element?(view, "#sim-standards")
    end

    test "walks the whole flow, including the distributor's receiving", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/manufacturer/simulator")

      go(view, "pack")
      assert has_element?(view, "#sim-case-label .td-shipper-label canvas[phx-hook=DataMatrix]")
      view |> element("#sim-scan-case-3") |> render_click()
      assert has_element?(view, "#sim-scan-units-3 tbody tr")

      go(view, "palletise")
      assert has_element?(view, "#sim-pallet-label .td-shipper-label")
      assert has_element?(view, "#sim-cases")

      go(view, "ship")
      assert has_element?(view, "#sim-tnt", "Shipping")

      go(view, "receive")
      assert has_element?(view, "#sim-scan-result", "Pallet found")
      refute has_element?(view, "#sim-stage-receive .td-badge", "You")

      go(view, "dispatch")
      assert has_element?(view, "#sim-dispatch-whole")
      assert has_element?(view, "#sim-whole-new")
      assert has_element?(view, "#sim-bulk-label .td-shipper-label")
      assert has_element?(view, "#sim-tnt", "Unpacking")

      view |> form("#sim-bulk-form", bulk: %{packs: "3"}) |> render_change()
      assert has_element?(view, "#sim-bulk-unit-3")
      refute has_element?(view, "#sim-bulk-unit-4")
      assert has_element?(view, "#sim-bulk-new", "3 packs")

      go(view, "cost")
      assert has_element?(view, "#sim-rates")
    end

    test "play steps through the flow", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/manufacturer/simulator")

      view |> element("#sim-play") |> render_click()
      assert has_element?(view, "#sim-pause")

      send(view.pid, :advance)
      assert has_element?(view, "#sim-stage-pack")
    end

    test "changing the plan updates the shipment", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/manufacturer/simulator")

      view
      |> form("#sim-form", sim: %{units_per_case: "5", cases_per_pallet: "3", pallets: "2"})
      |> render_change()

      assert has_element?(view, "#sim-total-units", "30")
      go(view, "palletise")
      assert has_element?(view, "#sim-case-3")
      refute has_element?(view, "#sim-case-4")
      assert has_element?(view, "#sim-pallet-2")
    end
  end

  test "a distributor scan shows everything inside, without receiving anything", %{conn: conn} do
    user = distributor_user_fixture(%{roles: [:admin, :distributor]})
    {:ok, view, _html} = live(log_in(conn, user), ~p"/distributor/simulator")
    go(view, "receive")

    assert has_element?(view, "#sim-stage-receive .td-badge", "You")
    assert has_element?(view, "#sim-scan-units-1 tbody tr")

    view |> element("#sim-sample-unit") |> render_click()
    assert has_element?(view, "#sim-scan-result", "Pack found")
    assert has_element?(view, "#sim-scan-result .td-sim-path")

    view |> form("#sim-scan-form", scan: %{code: "nope"}) |> render_submit()
    assert has_element?(view, "#sim-scan-result", "Not found")

    assert Repo.aggregate(GoodsReceipt, :count) == 0
  end
end
