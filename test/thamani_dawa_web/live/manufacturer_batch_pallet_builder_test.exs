defmodule ThamaniDawaWeb.ManufacturerBatchPalletBuilderTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing.{Batch, ShipperSscc}
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    MemberApiStub.reset()
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})

    shipper =
      pallet_ready_shipper_fixture(organization.id, batch: "PALLOT", from_gln: site.gln)

    batch = Repo.get_by!(Batch, organization_id: organization.id, batch_no: "PALLOT")

    %{conn: log_in_user(conn, user), batch: batch, shipper: shipper}
  end

  test "picks shippers in a popup and creates the pallet", %{
    conn: conn,
    batch: batch,
    shipper: shipper
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=pallets")

    view |> element("#batch-pallets-build") |> render_click()
    assert has_element?(view, "#batch-pallet-modal")
    assert has_element?(view, "#batch-pallet-shipper-#{shipper.id}", shipper.code)
    # A single destination is preselected.
    assert has_element?(view, "#batch-pallet-check-#{shipper.id}[checked]")

    view |> element("#batch-pallet-shipper-#{shipper.id}") |> render_click()
    refute has_element?(view, "#batch-pallet-check-#{shipper.id}[checked]")
    view |> element("#batch-pallet-shipper-#{shipper.id}") |> render_click()

    view |> form("#batch-pallet-form", pallet: %{order_number: "PO-77"}) |> render_submit()

    refute has_element?(view, "#batch-pallet-modal")
    assert Repo.get!(ShipperSscc, shipper.id).manufacturer_pallet_id
    assert has_element?(view, "#batch-pallets [id^='batch-pallet-']")
  end

  test "shows an error when nothing is selected", %{conn: conn, batch: batch, shipper: shipper} do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=pallets")

    view |> element("#batch-pallets-build") |> render_click()
    view |> element("#batch-pallet-shipper-#{shipper.id}") |> render_click()
    view |> form("#batch-pallet-form") |> render_submit()

    assert has_element?(view, "#batch-pallet-error")
  end

  test "expands a pallet to its shippers and prints the pallet label", %{
    conn: conn,
    batch: batch,
    shipper: shipper
  } do
    {:ok, view, _html} = live(conn, ~p"/manufacturer/batches/#{batch.id}?tab=pallets")
    view |> element("#batch-pallets-build") |> render_click()
    view |> form("#batch-pallet-form") |> render_submit()

    pallet_id = Repo.get!(ShipperSscc, shipper.id).manufacturer_pallet_id

    view |> element("#batch-pallet-#{pallet_id}") |> render_click()
    assert has_element?(view, "#batch-pallet-shipper-row-#{shipper.id}", shipper.code)
    assert has_element?(view, "#batch-pallet-shipper-open-#{shipper.id}")

    view |> element("#batch-pallet-label-#{pallet_id}") |> render_click()
    assert has_element?(view, "#pallet-label-modal")
    assert has_element?(view, "#print-pallet-label-confirm")

    view |> element("#batch-pallet-shipper-label-#{shipper.id}") |> render_click()
    assert has_element?(view, "#batch-pallet-view-#{pallet_id}")
  end
end
