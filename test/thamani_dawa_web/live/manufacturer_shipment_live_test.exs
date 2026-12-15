defmodule ThamaniDawaWeb.ManufacturerShipmentLiveTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Ecto.Query
  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures
  import ThamaniDawa.OrganizationsFixtures

  alias ThamaniDawa.Authorization.UserOrgRole
  alias ThamaniDawa.Batches.LogisticUnit
  alias ThamaniDawa.Distributor.Shipment, as: LegacyShipment
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.Urn
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo

  defp portal_organization_fixture(models) do
    organization = organization_fixture(operating_models: models)
    {:ok, _prefix} = Organizations.add_gs1_prefix(organization, %{prefix: "0614141"})
    organization
  end

  defp assign_preset(user, preset) do
    organization = Organizations.get_organization!(user.organization_id)
    role = find_or_create_preset_role(organization.id, preset, organization.operating_models)

    Repo.delete_all(from assignment in UserOrgRole, where: assignment.user_id == ^user.id)

    %UserOrgRole{}
    |> UserOrgRole.changeset(%{user_id: user.id, org_role_id: role.id})
    |> Ecto.Changeset.put_change(:organization_id, user.organization_id)
    |> Repo.insert!()

    user
  end

  defp create_draft(organization, user, origin, destination, selections, order_number) do
    {:ok, shipment} =
      Manufacturing.create_shipment(
        organization.id,
        user,
        %{
          "origin_gln" => origin.gln,
          "destination_gln" => destination.gln,
          "order_number" => order_number
        },
        selections
      )

    shipment
  end

  defp linked_shipper(organization, batch) do
    shipper =
      pallet_ready_shipper_fixture(organization.id,
        batch: batch.batch_no,
        from_gln:
          ThamaniDawa.Sites.list_sites(organization.id)
          |> Enum.find(&(:manufacturing in &1.activities))
          |> Map.fetch!(:gln),
        to_gln:
          ThamaniDawa.Sites.list_sites(organization.id)
          |> Enum.find(&(:distribution in &1.activities))
          |> then(&if(&1, do: &1.gln, else: "6164003000024"))
      )

    Repo.delete_all(
      from b in ThamaniDawa.Manufacturing.SsccBatch,
        where: b.manufacturer_shipper_sscc_id == ^shipper.id
    )

    {:ok, _batch} = Manufacturing.add_batch_to_sscc(organization.id, shipper.id, batch.id)

    {:ok, _serial} =
      Manufacturing.create_manual_serial(organization.id, batch, shipper, %{
        "serial" => "SER-#{System.unique_integer([:positive])}"
      })

    shipper
  end

  defp select_destination(view, gln) do
    if has_element?(view, "#summary-choose-destination") do
      view |> element("#summary-choose-destination") |> render_click()
      view |> element("#destination-gln-search-input") |> render_keyup(%{"value" => gln})
      render_async(view)
      view |> element("#destination-gln-search-option-#{gln}") |> render_click()
    else
      assert has_element?(view, "#summary-destination", gln)
    end
  end

  defp dispatch_from_builder(view, _gln) do
    view |> form("#shipment-summary-form") |> render_submit()
    view |> element("#confirm-dispatch") |> render_click()
  end

  test "the shipments list filters by date and tab", %{conn: conn} do
    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    {:ok, view, _} = live(log_in_user(conn, user), ~p"/manufacturer/shipments")
    assert has_element?(view, "#shipments-awaiting-tab")
    assert has_element?(view, "#shipments-dispatched-tab")
    view |> element("#manufacturer-shipments-date-preset-7d") |> render_click()
    assert_patch(view, ~p"/manufacturer/shipments?date=7d&tab=awaiting")
    assert has_element?(view, "#manufacturer-shipments-date-chip .td-chip-value", "Last 7 days")

    view
    |> form("#manufacturer-shipments-date-form", %{
      "date_from" => "2026-11-01",
      "date_to" => "2026-11-20"
    })
    |> render_submit()

    assert_patch(
      view,
      ~p"/manufacturer/shipments?date=custom&date_from=2026-11-01&date_to=2026-11-20&tab=awaiting"
    )
  end

  test "refresh reloads an Engine 1 shipment created after the page was loaded", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    shipper = pallet_ready_shipper_fixture(organization.id)
    order_number = "PO-REFRESH-#{System.unique_integer([:positive])}"

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments?tab=pending")

    shipment =
      create_draft(
        organization,
        user,
        origin,
        destination,
        [{:shipper, shipper.id}],
        order_number
      )

    refute has_element?(view, "#pending-shipment-m-#{shipment.id}-link")

    html = view |> element("#refresh-manufacturer-shipments") |> render_click()

    assert has_element?(view, "#pending-shipment-m-#{shipment.id}-link", order_number)
    assert html =~ "Shipments refreshed."
  end

  test "dispatch tells automatic mode the TNT event was sent", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    shipper =
      pallet_ready_shipper_fixture(organization.id, from_gln: origin.gln, to_gln: destination.gln)

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments")

    view |> element("#dispatch-shipper-#{shipper.id}") |> render_click()
    html = view |> form("#dispatch-form") |> render_submit()

    assert html =~ "dispatched to #{destination.name}"
    refute html =~ "dispatched on"
    assert html =~ "TNT shipping event sent."
    refute html =~ "TNT shipping event queued."
  end

  test "dispatch tells manual mode the TNT event was queued", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    {:ok, _} = Organizations.update_epcis_submission_mode(organization, "manual")
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    shipper =
      pallet_ready_shipper_fixture(organization.id, from_gln: origin.gln, to_gln: destination.gln)

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments")

    view |> element("#dispatch-shipper-#{shipper.id}") |> render_click()
    html = view |> form("#dispatch-form") |> render_submit()

    assert html =~ "dispatched to #{destination.name}"
    refute html =~ "dispatched on"
    assert html =~ "TNT shipping event queued."
    refute html =~ "TNT shipping event sent."
  end

  test "a pallet is dispatched directly from the builder and emits the shipping event", %{
    conn: conn
  } do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "LOTA"})
    shipper = linked_shipper(organization, batch)
    pallet = pallet_from_shippers_fixture(organization.id, user, [shipper], "PO-PALLET")

    {:ok, view, _html} =
      live(
        log_in_user(conn, user),
        ~p"/manufacturer/shipments/new?#{[pallet_id: pallet.id]}"
      )

    assert has_element?(view, "#shipment-summary-form")
    assert has_element?(view, "#shipment-units")
    assert has_element?(view, "#shipment-view-pallets")
    assert has_element?(view, "#shipment-view-shippers")
    assert has_element?(view, "#shipment-summary")
    refute has_element?(view, "#consignment-submit")

    assert has_element?(view, "#unit-pallet-#{pallet.id}-check[checked]")

    select_destination(view, destination.gln)
    assert has_element?(view, "#summary-destination", destination.name)
    assert has_element?(view, "#open-dispatch:not([disabled])")

    dispatch_from_builder(view, destination.gln)

    [shipment] = Manufacturing.list_shipments(organization.id)
    assert shipment.status == "approved"
    assert Enum.map(shipment.shipper_ssccs, & &1.id) == [shipper.id]
    assert_redirect(view, ~p"/manufacturer/shipments/#{shipment.id}")

    [event] = Enum.filter(Outbox.list_events(organization.id), &(&1.event_type == "shipping"))
    assert event.source_type == "manufacturer_shipment"
    assert event.source_id == shipment.id
    assert event.payload["bizStep"] == "shipping"
    assert event.payload["bizTransactionList"] != []

    assert [
             %{"type" => "owning_party", "source" => source_owner},
             %{"type" => "location", "source" => source_location}
           ] = event.payload["sourceList"]

    assert source_owner == source_location

    assert [
             %{"type" => "owning_party", "destination" => destination_owner},
             %{"type" => "location", "destination" => destination_location}
           ] = event.payload["destinationList"]

    assert destination_owner == destination_location

    assert {:ok, pallet_epc} = Urn.sscc(pallet.code, 7)
    assert event.payload["epcList"] == [pallet_epc]

    {:ok, show, _html} =
      live(log_in_user(conn, user), ~p"/manufacturer/shipments/#{shipment.id}?tab=activity")

    refute has_element?(show, "#shipment-status", "EPCIS")
    assert has_element?(show, "#packed-shipment-epcis", "EPCIS shipping event")
    assert has_element?(show, "#packed-shipment-epcis", "Pending")
  end

  test "scanning a pallet SSCC adds the whole pallet", %{conn: conn} do
    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    product = manufacturer_product_fixture(organization.id)
    batch = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "LOTA"})
    shipper = linked_shipper(organization, batch)
    pallet = pallet_from_shippers_fixture(organization.id, user, [shipper], "PO-SCAN")

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/new")

    view
    |> form("#shipment-scan-form", %{"search" => pallet.code})
    |> render_submit()

    assert has_element?(view, "#shipment-scan-notice", pallet.code)
    assert has_element?(view, "#unit-pallet-#{pallet.id}-check[checked]")
    assert has_element?(view, "#shipment-summary", "LOTA")
    assert has_element?(view, "#summary-counts", "1 pallet")
  end

  test "scanning a palletised shipper offers the whole pallet instead", %{conn: conn} do
    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    shipper =
      pallet_ready_shipper_fixture(organization.id, from_gln: origin.gln, to_gln: "6164003000024")

    pallet = pallet_from_shippers_fixture(organization.id, user, [shipper], "PO-NESTED")

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/new")

    view
    |> form("#shipment-scan-form", %{"search" => shipper.code})
    |> render_submit()

    assert has_element?(view, "#shipment-scan-notice", pallet.code)
    refute has_element?(view, "#shipment-summary", shipper.code)

    view |> element("#unit-pallet-#{pallet.id}-check") |> render_click()

    assert has_element?(view, "#unit-pallet-#{pallet.id}-check[checked]")
  end

  test "selecting a batch group leaves mixed pallets unselected", %{conn: conn} do
    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    product = manufacturer_product_fixture(organization.id)
    batch_a = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "LOTA"})
    batch_b = manufacturer_batch_fixture(organization.id, product.id, %{batch_no: "LOTB"})

    a1 = linked_shipper(organization, batch_a)
    a2 = linked_shipper(organization, batch_a)
    a3 = linked_shipper(organization, batch_a)
    free = linked_shipper(organization, batch_a)
    other = linked_shipper(organization, batch_b)

    same_batch_pallet = pallet_from_shippers_fixture(organization.id, user, [a1, a2], "PO-SAME")
    mixed_pallet = pallet_from_shippers_fixture(organization.id, user, [a3, other], "PO-MIXED")

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/new")

    view |> element("#shipment-view-batches") |> render_click()
    view |> element("#group-#{batch_a.id}-#{destination.gln}-check") |> render_click()
    assert has_element?(view, "#shipment-summary", "LOTA")
    assert has_element?(view, "#group-#{batch_a.id}-#{destination.gln}-check[checked]")
    refute has_element?(view, "#unit-pallet-#{mixed_pallet.id}-check[checked]")
    assert has_element?(view, "#shipment-batch-groups", same_batch_pallet.to_company_name)
    refute has_element?(view, "#open-dispatch[disabled]")

    select_destination(view, destination.gln)
    dispatch_from_builder(view, destination.gln)

    [shipment] = Manufacturing.list_shipments(organization.id)

    assert Enum.sort(Enum.map(shipment.shipper_ssccs, & &1.id)) ==
             Enum.sort([a1.id, a2.id, free.id])
  end

  test "an unresolved destination disables dispatch", %{conn: conn} do
    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    shipper = pallet_ready_shipper_fixture(organization.id, from_gln: origin.gln, to_gln: nil)

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/new")

    view |> element("#shipment-view-shippers") |> render_click()
    view |> element("#unit-shipper-#{shipper.id}-check") |> render_click()

    assert has_element?(view, "#open-dispatch[disabled]")
    assert Manufacturing.list_shipments(organization.id) == []
  end

  test "dispatch is denied server-side without the dispatch capability", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)

    user =
      organization.id
      |> then(&manufacturer_user_fixture(%{organization_id: &1, site_id: origin.id}))
      |> assign_preset(:production_supervisor)

    shipper = pallet_ready_shipper_fixture(organization.id, from_gln: origin.gln, to_gln: nil)

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/new")

    view |> element("#shipment-view-shippers") |> render_click()
    view |> element("#unit-shipper-#{shipper.id}-check") |> render_click()
    select_destination(view, destination.gln)

    html = render_click(view, "confirm_dispatch", %{})

    assert html =~ "You do not have permission for that action."
    assert Manufacturing.list_shipments(organization.id) == []
  end

  test "cancelling a draft releases its shipper for a new draft", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    shipper = pallet_ready_shipper_fixture(organization.id)

    shipment =
      create_draft(
        organization,
        user,
        origin,
        destination,
        [{:shipper, shipper.id}],
        "PO-CANCEL"
      )

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/#{shipment.id}")

    assert has_element?(view, "#shipment-status", "Draft")
    refute has_element?(view, "#packed-shipment-epcis")
    assert {:ok, _} = Manufacturing.cancel_shipment(organization.id, user, shipment.id)
    {:ok, view, _} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/#{shipment.id}")
    assert has_element?(view, "#shipment-status", "Cancelled")
    refute has_element?(view, "#dispatch-shipment")

    reused =
      create_draft(
        organization,
        user,
        origin,
        destination,
        [{:shipper, shipper.id}],
        "PO-REUSE"
      )

    assert reused.id != shipment.id
  end

  test "the destination can be changed before dispatch with a reason", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    other = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    shipper = pallet_ready_shipper_fixture(organization.id)

    shipment =
      create_draft(organization, user, origin, destination, [{:shipper, shipper.id}], "PO-MOVE")

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/manufacturer/shipments/#{shipment.id}")

    view |> element("#change-destination") |> render_click()
    assert has_element?(view, "#change-destination-modal")

    view
    |> element("#change-destination-gln-input")
    |> render_keyup(%{"value" => other.gln})

    render_async(view)
    view |> element("#change-destination-gln-option-#{other.gln}") |> render_click()

    view
    |> form("#change-destination-form", destination: %{reason: ""})
    |> render_submit()

    assert has_element?(view, "#change-destination-error")

    view
    |> form("#change-destination-form", destination: %{reason: "Wrong branch"})
    |> render_submit()

    refute has_element?(view, "#change-destination-modal")
    assert has_element?(view, "#destination-changed-note")
    assert has_element?(view, "#packed-shipment-destination", other.name)
    assert Repo.reload!(shipment).destination_gln == other.gln
  end

  test "a legacy Engine 2 manufacturer shipment stays readable but read-only", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    shipment =
      %LegacyShipment{
        organization_id: organization.id,
        created_by_id: user.id,
        reference: "LEGACY-#{System.unique_integer([:positive])}",
        participant_tier: "manufacturer",
        status: "submitted"
      }
      |> LegacyShipment.changeset(%{
        "order_number" => "PO-LEGACY",
        "origin_gln" => origin.gln,
        "destination_gln" => destination.gln
      })
      |> Repo.insert!()

    {:ok, view, _html} =
      live(log_in_user(conn, user), ~p"/manufacturer/shipments/legacy/#{shipment.id}")

    assert has_element?(view, "#legacy-shipment-note")
    refute has_element?(view, "#approve-manufacturer-shipment")
    assert has_element?(view, ".td-idh", "Ready to dispatch")
  end

  test "create and packed routes redirect or resolve to the Engine 1 pages", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})
    shipper = pallet_ready_shipper_fixture(organization.id)

    shipment =
      create_draft(
        organization,
        user,
        origin,
        destination,
        [{:shipper, shipper.id}],
        "PO-ROUTES"
      )

    conn = log_in_user(conn, user)

    assert {:error, {:live_redirect, %{to: "/manufacturer/shipments/new"}}} =
             live(conn, ~p"/manufacturer/shipments/create")

    {:ok, packed_view, _html} = live(conn, ~p"/manufacturer/shipments/packed/#{shipment.id}")
    assert has_element?(packed_view, "#shipment-status", "Draft")

    {:ok, show_view, _html} = live(conn, ~p"/manufacturer/shipments/#{shipment.id}")
    assert has_element?(show_view, "#shipment-status", "Draft")

    {:ok, note_view, _html} =
      live(conn, ~p"/manufacturer/shipments/#{shipment.id}/delivery-note")

    assert has_element?(note_view, "#manufacturer-delivery-note-page")
  end

  test "the receiving page lists incoming shipments and refreshes on dispatch", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer, :distributor])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)

    manufacturer =
      manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    receiver =
      distributor_user_fixture(%{organization_id: organization.id, site_id: destination.id})

    shipper = pallet_ready_shipper_fixture(organization.id)

    shipment =
      create_draft(
        organization,
        manufacturer,
        origin,
        destination,
        [{:shipper, shipper.id}],
        "PO-INCOMING"
      )

    {:ok, view, _html} =
      live(log_in_user(conn, receiver), ~p"/distributor/receiving?tab=incoming")

    assert has_element?(view, "#incoming-empty")
    refute has_element?(view, "#incoming-#{shipment.id}")

    {:ok, _approved} =
      Manufacturing.approve_shipment(organization.id, manufacturer, shipment.id)

    assert has_element?(view, "#incoming-ssccs-#{shipment.id}", shipper.code)
    refute has_element?(view, "#incoming-#{shipment.id}", shipment.reference)
    assert has_element?(view, "#tab-incoming", "1")

    {:ok, detail, _html} =
      view
      |> element("#view-incoming-#{shipment.id}")
      |> render_click()
      |> follow_redirect(
        log_in_user(conn, receiver),
        ~p"/distributor/receiving/incoming/#{shipment.id}"
      )

    assert has_element?(detail, "#incoming-contents", shipper.code)

    {:ok, receipt_view, _html} =
      detail
      |> tap(&(&1 |> element("#receive-consignment") |> render_click()))
      |> element("#confirm-receive")
      |> render_click()
      |> follow_redirect(
        log_in_user(conn, receiver),
        ~p"/distributor/receiving/#{receipt_id(organization.id, shipment.id)}"
      )

    assert has_element?(receipt_view, "#goods-receipt-items", "LOTA")
    assert has_element?(receipt_view, "#receipt-total-ssccs", "1")
    assert has_element?(receipt_view, "#receipt-source-shipment", shipment.reference)
    refute has_element?(receipt_view, "#goods-receipt-items", "No case label")

    receipt_view |> element("#goods-receipt-print") |> render_click()
    assert has_element?(receipt_view, "#grn-lines", "LOTA")

    receipt_view |> element("#receipt-tab-activity") |> render_click()
    assert has_element?(receipt_view, "#receipt-epcis")
  end

  test "a consignment received by scanning its pallet leaves the incoming list", %{conn: conn} do
    MemberApiStub.reset()

    organization = portal_organization_fixture([:manufacturer, :distributor])
    origin = manufacturing_site_fixture(organization.id)
    destination = warehouse_fixture(organization.id)

    manufacturer =
      manufacturer_user_fixture(%{organization_id: organization.id, site_id: origin.id})

    receiver =
      distributor_user_fixture(%{organization_id: organization.id, site_id: destination.id})

    shipper =
      pallet_ready_shipper_fixture(organization.id, from_gln: origin.gln, to_gln: destination.gln)

    pallet = pallet_from_shippers_fixture(organization.id, manufacturer, [shipper], "PO-SCANNED")

    shipment =
      create_draft(
        organization,
        manufacturer,
        origin,
        destination,
        [{:pallet, pallet.id}],
        "PO-SCANNED"
      )

    {:ok, _approved} =
      Manufacturing.approve_shipment(organization.id, manufacturer, shipment.id)

    {:ok, waiting, _html} =
      live(log_in_user(conn, receiver), ~p"/distributor/receiving?tab=incoming")

    assert has_element?(waiting, "#incoming-#{shipment.id}")

    Repo.insert!(%LogisticUnit{
      organization_id: organization.id,
      site_id: destination.id,
      sscc: pallet.code,
      kind: :pallet,
      source: :inbound
    })

    {:ok, view, _html} =
      live(log_in_user(conn, receiver), ~p"/distributor/receiving?tab=incoming")

    refute has_element?(view, "#incoming-#{shipment.id}")
    assert has_element?(view, "#incoming-empty")

    assert {:error, {:live_redirect, %{to: "/distributor/receiving?tab=incoming"}}} =
             live(
               log_in_user(conn, receiver),
               ~p"/distributor/receiving/incoming/#{shipment.id}"
             )
  end

  defp receipt_id(organization_id, shipment_id) do
    ThamaniDawa.Repo.get_by!(ThamaniDawa.GoodsReceipts.GoodsReceipt,
      organization_id: organization_id,
      manufacturer_shipment_id: shipment_id
    ).id
  end
end
