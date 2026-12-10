defmodule ThamaniDawaWeb.ManufacturerAggregationSsccShowTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    MemberApiStub.reset()
    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})

    %{conn: log_in_user(conn, user), organization: organization}
  end

  test "shows packed contents without manual editing controls", %{
    conn: conn,
    organization: organization
  } do
    shipper = pallet_ready_shipper_fixture(organization.id)
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id)

    {:ok, _batch} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    {:ok, _serial} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{
        "serial" => "SER-SSCC-1"
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/ssccs/#{shipper.id}")

    assert has_element?(view, "#sscc-contents")
    assert has_element?(view, "#sscc-batch-#{batch.id} .td-num", "1")
    assert has_element?(view, "h1", "Shipper #{shipper.code}")
    assert has_element?(view, "#shipper-sscc-summary", "Shipper SSCC")
    assert has_element?(view, "#shipper-sscc-code", shipper.code)
    assert has_element?(view, "#unpack-shipper")
    refute has_element?(view, "#add-sscc-batch")
    refute has_element?(view, "#add-sscc-serials")
  end

  test "empty shipper shows an empty state instead of manual entry forms", %{
    conn: conn,
    organization: organization
  } do
    shipper = pallet_ready_shipper_fixture(organization.id)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/ssccs/#{shipper.id}")

    assert has_element?(view, "#sscc-contents", "No GTINs or batches on this SSCC yet")
    refute has_element?(view, "#sscc-serials-modal")
    refute has_element?(view, "#unpack-shipper")
  end

  test "unpacks selected serials into a new shipper from the dashboard", %{
    conn: conn,
    organization: organization
  } do
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id)
    shipper = pallet_ready_shipper_fixture(organization.id, batch: batch.batch_no)

    {:ok, _} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    {:ok, _} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{"serial" => "KEEP-1"})

    {:ok, _} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{"serial" => "MOVE-1"})

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/ssccs/#{shipper.id}")

    view |> element("#unpack-shipper") |> render_click()
    assert has_element?(view, "#unpack-shipper-modal")
    assert has_element?(view, "#unpack-serial-MOVE-1")

    view
    |> form("#unpack-shipper-form", %{"repack" => %{"reason" => "Wrong case"}})
    |> render_submit()

    html = render(view)
    assert html =~ "Moved 2 serials into shipper"
    assert has_element?(view, "#repack-result")
    source = Repo.get!(ShipperSscc, shipper.id)
    assert source.packed_serials == []
    assert source.status == "blocked"
  end

  test "changes locations and regenerates the shipper", %{conn: conn, organization: organization} do
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id)
    shipper = pallet_ready_shipper_fixture(organization.id, batch: batch.batch_no)

    {:ok, _} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    {:ok, _} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{"serial" => "MOVE-1"})

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/ssccs/#{shipper.id}")

    view |> element("#relocate-shipper") |> render_click()
    assert has_element?(view, "#relocate-shipper-modal")

    from = %{gln: "6164000000010", company: "Plant B", address: ""}
    to = %{gln: "6164000000027", company: "New Co", address: ""}
    send(view.pid, {:gln_selected, "relocate-origin-gln", from})
    send(view.pid, {:gln_selected, "relocate-destination-gln", to})

    assert {:error, {:live_redirect, %{to: path}}} =
             view
             |> form("#relocate-shipper-form", %{"relocate" => %{"reason" => "Wrong GLN"}})
             |> render_submit()

    new_shipper =
      Repo.get_by!(ShipperSscc, organization_id: organization.id, to_gln: "6164000000027")

    assert path == ~p"/manufacturer/aggregations/ssccs/#{new_shipper.id}"
    assert new_shipper.from_gln == "6164000000010"
    assert new_shipper.packed_serials == ["MOVE-1"]
    assert Repo.get!(ShipperSscc, shipper.id).status == "blocked"
  end

  test "regenerating without changing a GLN shows an error", %{
    conn: conn,
    organization: organization
  } do
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id)
    shipper = pallet_ready_shipper_fixture(organization.id, batch: batch.batch_no)
    {:ok, _} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    {:ok, _} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{"serial" => "S-1"})

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/ssccs/#{shipper.id}")
    view |> element("#relocate-shipper") |> render_click()

    view
    |> form("#relocate-shipper-form", %{"relocate" => %{"reason" => "Oops"}})
    |> render_submit()

    assert has_element?(view, "#relocate-shipper-error")
    assert Repo.get!(ShipperSscc, shipper.id).status == "completed"
  end
end
