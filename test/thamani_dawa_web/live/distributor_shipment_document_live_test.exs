defmodule ThamaniDawaWeb.DistributorShipmentDocumentLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Sites

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    %{conn: log_in(conn, distributor), distributor: distributor}
  end

  defp log_in(conn, user) do
    conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(user)
  end

  test "an approved shipment offers a delivery note and a packing list", %{
    conn: conn,
    distributor: distributor
  } do
    prepay_allowance_fixture(distributor.organization_id, distributor)

    warehouse =
      Sites.get_site!(distributor.organization_id, distributor.current_site_id)

    batch =
      received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

    shipment =
      submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
        order_number: "PO-DOC-1",
        warehouse: warehouse
      })

    {:ok, submitted, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
    refute has_element?(submitted, "#delivery-note")
    refute has_element?(submitted, "#packing-list")

    assert {:ok, approved} =
             Distributor.approve_shipment(distributor.organization_id, distributor, shipment.id)

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{approved.id}")
    assert has_element?(view, "#delivery-note")
    assert has_element?(view, "#packing-list")
    refute has_element?(view, "#shipment-document-modal")

    view |> element("#delivery-note") |> render_click()
    assert has_element?(view, "#shipment-document-modal", "Delivery note")
    assert has_element?(view, "#shipment-delivery-note")
    assert has_element?(view, "#shipment-document-destination", approved.destination_company)
    assert has_element?(view, "#delivery-note-lines", batch.batch_no)
    assert has_element?(view, "#delivery-note-received-by")
    refute has_element?(view, "#delivery-note-lines", batch.serial)

    view |> element("#close-shipment-document") |> render_click()
    refute has_element?(view, "#shipment-document-modal")

    view |> element("#packing-list") |> render_click()
    assert has_element?(view, "#shipment-document-modal", "Packing list")
    assert has_element?(view, "#shipment-packing-list")
    assert has_element?(view, "#packing-list-shippers", batch.serial)

    {:ok, note, _html} = live(conn, ~p"/distributor/shipments/#{approved.id}/delivery-note")
    assert has_element?(note, "#shipment-delivery-note")
    assert has_element?(note, "#shipment-document-destination", approved.destination_company)
    assert has_element?(note, "#delivery-note-lines", batch.batch_no)
    assert has_element?(note, "#delivery-note-received-by")
    refute has_element?(note, "#delivery-note-lines", batch.serial)

    {:ok, list, _html} = live(conn, ~p"/distributor/shipments/#{approved.id}/packing-list")
    assert has_element?(list, "#shipment-packing-list")
    assert has_element?(list, "#packing-list-shippers", batch.serial)
    assert has_element?(list, "#packing-list-shippers", "SSCC")
  end

  test "documents stay closed until the shipment is approved", %{
    conn: conn,
    distributor: distributor
  } do
    warehouse = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
    batch = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

    shipment =
      submitted_shipment_fixture(distributor.organization_id, distributor, [batch], %{
        warehouse: warehouse
      })

    assert {:error, {:redirect, %{to: "/distributor/shipments/" <> _id, flash: flash}}} =
             live(conn, ~p"/distributor/shipments/#{shipment.id}/delivery-note")

    assert flash["error"] == "Delivery documents are available once the shipment is approved."
  end

  test "a pallet label lists the units inside its shippers", %{
    conn: conn,
    distributor: distributor
  } do
    prepay_allowance_fixture(distributor.organization_id, distributor)

    warehouse = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
    first = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

    second =
      received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id, %{
        product: first.product
      })

    shipment =
      shipment_fixture(distributor.organization_id, distributor, %{warehouse: warehouse})

    mobile_user = mobile_user_fixture(distributor.organization_id)
    {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
    {:ok, alpha} = Distributor.create_shipper(mobile_user, shipment.id, %{})
    {:ok, beta} = Distributor.create_shipper(mobile_user, shipment.id, %{})

    {:ok, _} =
      Distributor.scan_item(mobile_user, alpha.id, %{"raw_data_matrix" => data_matrix_for(first)})

    {:ok, _} =
      Distributor.scan_item(mobile_user, beta.id, %{"raw_data_matrix" => data_matrix_for(second)})

    {:ok, pallet} = Distributor.wrap_in_pallet(mobile_user, shipment.id, [alpha.id, beta.id])
    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)

    assert {:ok, approved} =
             Distributor.approve_shipment(distributor.organization_id, distributor, shipment.id)

    {:ok, shippers, _html} = live(conn, ~p"/distributor/shipments/#{approved.id}")
    refute has_element?(shippers, "#approve-distributor-shipment")
    refute has_element?(shippers, "#reject-distributor-shipment")
    refute has_element?(shippers, "#export-distributor-shipment")
    assert has_element?(shippers, "#packing-list")
    assert has_element?(shippers, "#delivery-note")

    {:ok, view, _html} =
      live(conn, ~p"/distributor/shipments/#{approved.id}?#{%{section: "labels"}}")

    refute has_element?(view, "#shipment-labels-panel[hidden]")
    refute has_element?(view, "#approve-distributor-shipment")
    refute has_element?(view, "#reject-distributor-shipment")
    refute has_element?(view, "#export-distributor-shipment")
    assert has_element?(view, "#distributor-pallet-labels")
    assert has_element?(view, "#pallet-label-card-#{pallet.id}", "2 units inside")
    assert has_element?(view, "#pallet-shipper-#{alpha.id}", "1 unit")
    assert has_element?(view, "#pallet-shipper-#{beta.id}", "1 unit")
    refute has_element?(view, "#pallet-label-card-#{pallet.id}", "0 unit")
    refute has_element?(view, "#sscc-label-#{pallet.id}")
    assert has_element?(view, "#sscc-label-#{alpha.id}", first.serial)
    assert has_element?(view, "#distributor-sscc-labels .printable-sscc-label")
    assert has_element?(view, "#print-pallet-label-#{pallet.id}")
    assert has_element?(view, "#print-distributor-label-#{alpha.id}")

    {:ok, rows, _html} =
      live(conn, ~p"/distributor/shipments/#{approved.id}?#{%{section: "shippers"}}")

    refute has_element?(rows, "#shipper-row-dm-#{alpha.id}")
    rows |> element("#view-label-#{alpha.id}") |> render_click()
    assert has_element?(rows, "#view-sscc-label-modal #view-sscc-label-content-#{alpha.id}")
    assert has_element?(rows, "#view-label-print")
    rows |> element("#view-label-close") |> render_click()
    refute has_element?(rows, "#view-sscc-label-modal")

    rows |> element("#view-label-#{pallet.id}") |> render_click()
    assert has_element?(rows, "#view-pallet-label-content-#{pallet.id}")

    shippers |> element("#packing-list") |> render_click()
    assert has_element?(shippers, "#shipment-document-modal", "Packing list")
    assert has_element?(shippers, "#packing-pallet-units-#{pallet.id}", "2 units inside")

    {:ok, list, _html} = live(conn, ~p"/distributor/shipments/#{approved.id}/packing-list")
    assert has_element?(list, "#packing-pallet-units-#{pallet.id}", "2 units inside")
    refute has_element?(list, "#packing-shipper-#{pallet.id}", "no units")
    assert has_element?(list, "#packing-shipper-#{alpha.id}", first.serial)
  end

  test "an approved shipment's shippers can be palletised before ship-out", %{
    conn: conn,
    distributor: distributor
  } do
    prepay_allowance_fixture(distributor.organization_id, distributor)
    warehouse = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
    first = received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id)

    second =
      received_unit_fixture(distributor.organization_id, warehouse.id, distributor.id, %{
        product: first.product
      })

    shipment = shipment_fixture(distributor.organization_id, distributor, %{warehouse: warehouse})
    mobile_user = mobile_user_fixture(distributor.organization_id)
    {:ok, _} = Distributor.select_shipment(mobile_user, shipment.id)
    {:ok, alpha} = Distributor.create_shipper(mobile_user, shipment.id, %{})
    {:ok, beta} = Distributor.create_shipper(mobile_user, shipment.id, %{})

    {:ok, _} =
      Distributor.scan_item(mobile_user, alpha.id, %{"raw_data_matrix" => data_matrix_for(first)})

    {:ok, _} =
      Distributor.scan_item(mobile_user, beta.id, %{"raw_data_matrix" => data_matrix_for(second)})

    {:ok, _} = Distributor.submit_shipment(mobile_user, shipment.id)

    {:ok, approved} =
      Distributor.approve_shipment(distributor.organization_id, distributor, shipment.id)

    {:ok, view, _html} =
      live(conn, ~p"/distributor/shipments/#{approved.id}?#{%{section: "shippers"}}")

    assert has_element?(view, "#palletise-bar")
    view |> element("#pallet-pick-#{alpha.id}") |> render_click()
    view |> element("#pallet-pick-#{beta.id}") |> render_click()
    view |> element("#palletise-submit") |> render_click()

    reloaded = Distributor.get_shipment!(distributor.organization_id, approved.id)
    pallet = Enum.find(reloaded.shippers, &(&1.kind == "new_pallet"))
    assert is_binary(pallet.sscc)
    assert Enum.all?(reloaded.shippers -- [pallet], &(&1.parent_shipper_id == pallet.id))
    assert has_element?(view, "#shipper-row-#{pallet.id}")
    refute has_element?(view, "#pallet-pick-#{alpha.id}")

    assert {:ok, shipped} =
             Distributor.ship_shipment(distributor.organization_id, distributor, approved.id)

    assert shipped.shipped_at
  end
end
