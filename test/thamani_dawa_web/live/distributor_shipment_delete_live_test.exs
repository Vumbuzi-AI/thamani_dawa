defmodule ThamaniDawaWeb.DistributorShipmentDeleteLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Shipment
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)
    %{conn: conn, distributor: distributor}
  end

  test "a draft nobody has started picking can be deleted", %{
    conn: conn,
    distributor: distributor
  } do
    shipment = shipment_fixture(distributor.organization_id, distributor)

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
    view |> element("#delete-distributor-shipment") |> render_click()
    assert has_element?(view, "#delete-shipment-confirm")

    assert {:error, {:live_redirect, %{to: "/distributor/shipments"}}} =
             view |> element("#confirm-delete-shipment") |> render_click()

    refute Repo.get(Shipment, shipment.id)
  end

  test "a shipment with picked stock cannot be deleted", %{
    conn: conn,
    distributor: distributor
  } do
    org_id = distributor.organization_id
    warehouse = Sites.get_site!(org_id, distributor.current_site_id)
    batch = received_unit_fixture(org_id, warehouse.id, distributor.id)
    shipment = submitted_shipment_fixture(org_id, distributor, [batch], %{warehouse: warehouse})

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
    refute has_element?(view, "#delete-distributor-shipment")

    refute Distributor.deletable?(Repo.get!(Shipment, shipment.id))
  end

  test "a draft with a shipper started on mobile cannot be deleted", %{
    conn: conn,
    distributor: distributor
  } do
    org_id = distributor.organization_id
    shipment = shipment_fixture(org_id, distributor)
    mobile_user = mobile_user_fixture(org_id)
    {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
    {:ok, _shipper} = Distributor.create_shipper(mobile_user, shipment.id, %{})

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
    refute has_element?(view, "#delete-distributor-shipment")
    refute Distributor.deletable?(Repo.get!(Shipment, shipment.id))
  end
end
