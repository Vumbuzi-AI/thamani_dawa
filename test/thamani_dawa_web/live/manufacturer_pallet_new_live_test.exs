defmodule ThamaniDawaWeb.ManufacturerPalletNewLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GS1.MemberApiStub
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawa.Manufacturing.ShipmentItem
  alias ThamaniDawa.Repo

  setup %{conn: conn} do
    MemberApiStub.reset()

    organization = manufacturer_organization_fixture()
    site = manufacturing_site_fixture(organization.id)
    user = manufacturer_user_fixture(%{organization_id: organization.id, site_id: site.id})
    Process.put(:origin_gln, site.gln)
    %{conn: log_in_user(conn, user), organization: organization, site: site, user: user}
  end

  defp shipper!(organization_id, _code, opts \\ []) do
    pallet_ready_shipper_fixture(
      organization_id,
      opts
      |> Keyword.take([:batch, :count, :to_gln, :from_gln, :order_number])
      |> Keyword.put_new(:from_gln, Process.get(:origin_gln))
    )
  end

  defp dom_id(code), do: String.replace(code, ~r/[^A-Za-z0-9]/, "")

  defp pick(view, shipper) do
    view |> element("#pallet-pick-#{shipper.id}") |> render_click()
  end

  test "adds shippers from the pick list, mints a pallet SSCC, and records aggregation", %{
    conn: conn,
    organization: organization
  } do
    a = shipper!(organization.id, "SHIP-A", batch: "LOT-A")
    b = shipper!(organization.id, "SHIP-B", batch: "LOT-B")
    _other = shipper!(organization.id, "SHIP-C")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    assert has_element?(view, "#pallet-back", "Back to Aggregation")
    assert has_element?(view, "#pallet-pick-list")
    assert has_element?(view, "#pallet-pick-row-#{a.id}", "Paracetamol 500mg")
    assert has_element?(view, "#pallet-group-#{a.to_gln}", "Warehouse")
    refute has_element?(view, "#open-create-pallet")

    pick(view, a)
    pick(view, b)
    assert has_element?(view, "#pallet-scanned-#{a.id}")
    assert has_element?(view, "#pallet-scanned-#{b.id}")
    assert has_element?(view, "#pallet-scanned-#{a.id}", "Paracetamol 500mg")
    assert has_element?(view, "#pallet-origin", "GLN")
    assert has_element?(view, "#pallet-destination", "Warehouse")
    refute has_element?(view, "#pallet-pick-#{a.id}")
    refute has_element?(view, "#pallet-pick-#{b.id}")

    view |> element("#open-create-pallet") |> render_click()
    assert has_element?(view, "#create-pallet-modal")
    assert has_element?(view, ~s(input#pallet-order-number[value="PO-24109"]))

    view
    |> form("#pallet-details-form", %{
      "pallet" => %{"order_number" => "PO-PALLET-1"}
    })
    |> render_submit()

    [pallet] = Manufacturing.list_pallets(organization.id)
    assert String.match?(pallet.code, ~r/^\d{18}$/)
    refute String.starts_with?(pallet.code, "PAL-")

    assert pallet.order_number == "PO-PALLET-1"
    assert pallet.to_gln == a.to_gln
    assert pallet.to_address == a.to_address
    assert_redirect(view, ~p"/manufacturer/aggregations/pallets/#{pallet.id}")
    assert pallet.shipper_ssccs |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([a.id, b.id])

    [event] =
      Enum.filter(Outbox.list_events(organization.id), &(&1.event_type == "pallet_packing"))

    assert event.source_type == "manufacturer_pallet"
    assert event.source_id == pallet.id
    assert event.payload["type"] == "AggregationEvent"
    assert event.payload["action"] == "ADD"
    assert length(event.payload["childEPCs"]) == 2

    {:ok, show, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/#{pallet.id}")
    assert has_element?(show, "#pallet-shipper-#{a.id}")
    assert has_element?(show, "#ship-pallet", "Ship this pallet")
    assert has_element?(show, "#print-pallet-label", "Print label")
  end

  test "the draft survives a remount", %{conn: conn, organization: organization} do
    shipper = shipper!(organization.id, "SHIP-REMOUNT")
    path = ~p"/manufacturer/aggregations/pallets/new"

    {:ok, view, _html} = live(conn, path)
    draft_path = latest_draft_path()
    pick(view, shipper)

    assert has_element?(view, "#pallet-scanned-#{shipper.id}")
    assert has_element?(view, "#pallet-origin", Process.get(:origin_gln))
    assert has_element?(view, "#pallet-destination", "Warehouse")
    assert has_element?(view, "#pallet-destination", shipper.to_gln)

    {:ok, remounted, _html} = live(conn, draft_path)

    assert has_element?(remounted, "#pallet-scanned-#{shipper.id}")
    assert has_element?(remounted, "#pallet-origin", Process.get(:origin_gln))
    assert has_element?(remounted, "#pallet-destination", "Warehouse")
    assert has_element?(remounted, "#pallet-destination", shipper.to_gln)
  end

  test "the destination stays locked after removing the last shipper until changed", %{
    conn: conn,
    organization: organization
  } do
    shipper = shipper!(organization.id, "SHIP-PICK")
    other = shipper!(organization.id, "SHIP-PICK-OTHER", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    pick(view, shipper)
    assert has_element?(view, "#pallet-scanned-#{shipper.id}")
    assert has_element?(view, "#pallet-destination", shipper.to_gln)
    refute has_element?(view, "#pallet-pick-#{other.id}")

    view |> element("#pallet-remove-#{shipper.id}") |> render_click()

    refute has_element?(view, "#pallet-scanned-#{shipper.id}")
    assert has_element?(view, "#pallet-destination", shipper.to_gln)
    refute has_element?(view, "#pallet-pick-#{other.id}")

    view |> element("#pallet-change-destination") |> render_click()

    assert has_element?(view, "#pallet-destination-empty")
    assert has_element?(view, "#pallet-pick-#{other.id}")
  end

  test "a destination can be searched and chosen before any shipper, and survives a remount", %{
    conn: conn,
    organization: organization
  } do
    wanted_gln = Gln.generate!()
    wanted = shipper!(organization.id, "SHIP-WANTED", to_gln: wanted_gln)
    other = shipper!(organization.id, "SHIP-UNWANTED")
    path = ~p"/manufacturer/aggregations/pallets/new"

    {:ok, view, _html} = live(conn, path)
    draft_path = latest_draft_path()
    view |> form("#pallet-search-form", %{"q" => wanted_gln}) |> render_change()
    refute has_element?(view, "#pallet-destination-#{other.to_gln}")

    view |> element("button#pallet-destination-#{wanted_gln}") |> render_click()

    assert has_element?(view, "#pallet-destination", wanted_gln)
    assert has_element?(view, "#pallet-contents-empty")
    assert has_element?(view, "#pallet-pick-#{wanted.id}")
    refute has_element?(view, "#pallet-pick-#{other.id}")

    {:ok, remounted, _html} = live(conn, draft_path)

    assert has_element?(remounted, "#pallet-destination", wanted_gln)
    refute has_element?(remounted, "#pallet-pick-#{other.id}")
  end

  test "scanning adds a shipper and explains a rejected destination", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-SCAN")
    other = shipper!(organization.id, "SHIP-SCAN-OTHER", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    view |> form("#pallet-scan-form", %{"scan" => %{"code" => first.code}}) |> render_submit()

    assert has_element?(view, "#pallet-scanned-#{first.id}")
    assert has_element?(view, "#pallet-scan-success", first.code)
    assert_push_event(view, "pallet:scanned", %{})

    view |> form("#pallet-scan-form", %{"scan" => %{"code" => other.code}}) |> render_submit()

    assert has_element?(
             view,
             "#pallet-rejection-#{dom_id(other.code)}",
             "Different destination"
           )

    refute has_element?(view, "#pallet-scanned-#{other.id}")
  end

  test "clearing the pallet releases every shipper and unlocks the destination", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-CLEAR-A")
    second = shipper!(organization.id, "SHIP-CLEAR-B")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")
    pick(view, first)
    pick(view, second)

    view |> element("#pallet-clear") |> render_click()

    assert has_element?(view, "#pallet-destination-empty")
    assert has_element?(view, "#pallet-pick-#{first.id}")
    assert has_element?(view, "#pallet-pick-#{second.id}")
  end

  test "mixed POs are allowed and leave the pallet PO blank", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-PO-A")
    second = shipper!(organization.id, "SHIP-PO-B", order_number: "PO-OTHER")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")
    pick(view, first)
    pick(view, second)
    view |> element("#open-create-pallet") |> render_click()

    assert has_element?(view, "#pallet-po-mixed", "PO-OTHER")
    refute has_element?(view, ~s(input#pallet-order-number[value="PO-24109"]))
  end

  test "the confirmation modal only asks for a suggested PO", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-SUGGEST-A")
    second = shipper!(organization.id, "SHIP-SUGGEST-B")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")
    pick(view, first)
    pick(view, second)

    view |> element("#open-create-pallet") |> render_click()

    assert has_element?(view, "#create-pallet-modal")
    assert has_element?(view, ~s(input#pallet-order-number[value="PO-24109"]))
    assert has_element?(view, "#pallet-modal-destination", "Warehouse")
    assert has_element?(view, "#pallet-modal-destination", first.to_gln)
    assert has_element?(view, "#create-pallet-preview", "Paracetamol 500mg")
    assert has_element?(view, "#pallet-modal-origin", Process.get(:origin_gln))
    refute has_element?(view, "#pallet-details-form input:not(#pallet-order-number)")
    refute has_element?(view, "#pallet-details-form select")
  end

  test "the pick list hides ineligible shippers and seeded claims report errors", %{
    conn: conn,
    organization: organization
  } do
    kept = shipper!(organization.id, "SHIP-KEEP")
    empty = shipper!(organization.id, "SHIP-EMPTY", count: 0)
    other_dest = shipper!(organization.id, "SHIP-OTHER", to_gln: Gln.generate!())
    shipped = shipper!(organization.id, "SHIP-GONE")

    shipment =
      Repo.insert!(%Shipment{
        organization_id: organization.id,
        reference: "SHP-#{System.unique_integer([:positive])}",
        order_number: "PO-24109",
        origin_gln: shipped.from_gln,
        origin_company: "Factory",
        origin_address: "Nairobi",
        destination_gln: shipped.to_gln,
        destination_company: "Warehouse",
        destination_address: "Mombasa"
      })

    Repo.insert!(%ShipmentItem{
      manufacturer_shipment_id: shipment.id,
      manufacturer_shipper_sscc_id: shipped.id
    })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")
    draft_path = latest_draft_path()

    assert has_element?(view, "#pallet-pick-#{kept.id}")
    assert has_element?(view, "#pallet-pick-#{other_dest.id}")
    refute has_element?(view, "#pallet-pick-#{empty.id}")
    refute has_element?(view, "#pallet-pick-#{shipped.id}")

    pick(view, kept)
    refute has_element?(view, "#pallet-pick-#{kept.id}")
    refute has_element?(view, "#pallet-pick-#{other_dest.id}")

    {:ok, empty_seed, _html} =
      live(conn, "#{draft_path}?#{URI.encode_query(sscc: empty.id)}")

    assert has_element?(
             empty_seed,
             "#pallet-rejection-#{dom_id(empty.code)}",
             "Empty shipper"
           )

    {:ok, dest_seed, _html} =
      live(conn, "#{draft_path}?#{URI.encode_query(sscc: other_dest.id)}")

    assert has_element?(
             dest_seed,
             "#pallet-rejection-#{dom_id(other_dest.code)}",
             "Different destination"
           )

    {:ok, shipped_seed, _html} =
      live(conn, "#{draft_path}?#{URI.encode_query(sscc: shipped.id)}")

    assert has_element?(
             shipped_seed,
             "#pallet-rejection-#{dom_id(shipped.code)}",
             "Already on shipment PO-24109"
           )
  end

  test "opening from a shipper preselects it and names the back link", %{
    conn: conn,
    organization: organization
  } do
    shipper = shipper!(organization.id, "SHIP-FROM")

    {:ok, view, _html} =
      live(
        conn,
        ~p"/manufacturer/aggregations/pallets/new?#{[sscc: shipper.id, return_to: ~p"/manufacturer/sscc/#{shipper.id}/serials"]}"
      )

    assert has_element?(view, "#pallet-back", "Back to shipper #{shipper.code}")
    assert has_element?(view, "#pallet-scanned-#{shipper.id}")
  end

  test "only lists and accepts shippers packed at the current site", %{
    conn: conn,
    organization: organization
  } do
    local = shipper!(organization.id, "SHIP-LOCAL")
    elsewhere = shipper!(organization.id, "SHIP-ELSEWHERE", from_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    assert has_element?(view, "#pallet-pick-#{local.id}")
    refute has_element?(view, "#pallet-pick-#{elsewhere.id}")

    {:ok, seeded, _html} =
      live(conn, ~p"/manufacturer/aggregations/pallets/new?#{[sscc: elsewhere.id]}")

    assert has_element?(
             seeded,
             "#pallet-rejection-#{dom_id(elsewhere.code)}",
             "Packed at a different site"
           )
  end

  test "viewing all sites cannot open the builder or see its action", %{
    organization: organization
  } do
    admin =
      ThamaniDawa.AccountsFixtures.staff_fixture(%{
        organization_id: organization.id,
        role: :admin
      })

    admin
    |> Ecto.Changeset.change(current_site_id: nil)
    |> Repo.update!()

    conn = log_in_user(build_conn(), admin)

    assert {:error, {:live_redirect, %{to: "/manufacturer/aggregations"}}} =
             live(conn, ~p"/manufacturer/aggregations/pallets/new")

    {:ok, dashboard, _html} = live(conn, ~p"/manufacturer/aggregations?tab=pallets")

    refute has_element?(dashboard, "#create-pallet")
    refute has_element?(dashboard, "#start-pallet-aggregation")
    assert has_element?(dashboard, "#aggregation-pallets-site-hint")
  end

  test "an open builder is left once the user switches away from its site", %{
    conn: conn,
    organization: organization,
    user: user
  } do
    shipper = shipper!(organization.id, "SHIP-STALE")
    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    user
    |> Ecto.Changeset.change(current_site_id: nil)
    |> Repo.update!()

    pick(view, shipper)

    assert_redirect(view, ~p"/manufacturer/aggregations")
  end

  test "the pick list is paginated and search returns to the first page", %{
    conn: conn,
    organization: organization
  } do
    shippers = for index <- 1..11, do: shipper!(organization.id, "SHIP-PAGE-#{index}")
    oldest = hd(shippers)

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    assert has_element?(view, "#pallet-pagination", "of 11 shippers")
    refute has_element?(view, "#pallet-pick-#{oldest.id}")

    view |> element(~s(#pallet-pagination button[aria-label="Next page"])) |> render_click()

    assert has_element?(view, "#pallet-pick-#{oldest.id}")

    view |> form("#pallet-search-form", %{"q" => oldest.code}) |> render_change()

    assert has_element?(view, "#pallet-pick-#{oldest.id}")
    refute has_element?(view, "#pallet-pagination")
  end

  defp latest_draft_path do
    box =
      ThamaniDawa.Repo.one!(
        from b in ThamaniDawa.Manufacturing.PalletBox,
          where: b.status == "draft",
          order_by: [desc: b.inserted_at, desc: b.id],
          limit: 1
      )

    ~p"/manufacturer/aggregations/pallets/drafts/#{box.id}"
  end
end
