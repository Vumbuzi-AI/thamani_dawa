defmodule ThamaniDawaWeb.ManufacturerPalletNewLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Ecto.Query, only: [from: 2]
  import Phoenix.LiveViewTest
  import ThamaniDawa.ManufacturerFixtures

  alias ThamaniDawa.Customers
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

  defp select_tab(view) do
    view |> element("#pallet-tab-ready") |> render_click()
    view
  end

  defp choose(view, gln) do
    view |> element("button#pallet-destination-#{gln}") |> render_click()
  end

  defp toggle(view, shipper) do
    view |> element("#pallet-select-#{shipper.id}") |> render_click()
  end

  defp selected?(view, shipper), do: has_element?(view, "#pallet-select-#{shipper.id}[checked]")

  test "browses pallet destinations by saved customer or location", %{
    conn: conn,
    organization: organization
  } do
    shipper = shipper!(organization.id, "SHIP-CUSTOMER")

    {:ok, _customer} =
      Customers.create_customer(organization.id, %{
        "name" => "My Priority Customer",
        "gln" => shipper.to_gln,
        "customer_type" => "wholesaler"
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")
    select_tab(view)

    assert has_element?(view, "#pallet-destinations-by-customer")
    assert has_element?(view, "#pallet-destination-#{shipper.to_gln}", "My Priority Customer")

    view |> element("#pallet-destinations-by-location") |> render_click()

    assert has_element?(
             view,
             "#pallet-destination-#{shipper.to_gln}",
             "Customer: My Priority Customer"
           )
  end

  test "selects shippers for a destination, mints a pallet SSCC, and lists it with its label", %{
    conn: conn,
    organization: organization
  } do
    a = shipper!(organization.id, "SHIP-A", batch: "LOTA")
    b = shipper!(organization.id, "SHIP-B", batch: "LOTB")
    _left = shipper!(organization.id, "SHIP-LEFT", batch: "LOTA")
    other = shipper!(organization.id, "SHIP-C", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)

    assert has_element?(view, "#pallet-back", "Back to Aggregation")
    assert has_element?(view, "#pallet-parties-to", "Set by the first shipper")
    assert has_element?(view, "#pallet-destination-#{a.to_gln}", "Warehouse")
    assert has_element?(view, "#pallet-destination-#{other.to_gln}")
    assert has_element?(view, "#create-pallet-sscc[disabled]")

    choose(view, a.to_gln)

    assert has_element?(view, "#pallet-parties-to", "Warehouse")
    assert has_element?(view, "#pallet-parties", Process.get(:origin_gln))
    assert has_element?(view, "#pallet-row-#{a.id}")
    refute has_element?(view, "#pallet-row-#{other.id}")
    assert has_element?(view, "#create-pallet-sscc[disabled]")

    toggle(view, a)
    toggle(view, b)

    assert selected?(view, a)
    assert selected?(view, b)
    assert has_element?(view, "#pallet-builder-shippers", "2")
    assert has_element?(view, "#pallet-builder-lines", "Paracetamol 500mg")
    assert has_element?(view, "#pallet-builder-mixed")
    assert has_element?(view, ~s(input#pallet-order-number[value="PO-24109"]))

    view
    |> form("#pallet-details-form", %{"pallet" => %{"order_number" => "PO-PALLET-1"}})
    |> render_submit()

    [pallet] = Manufacturing.list_pallets(organization.id)
    assert String.match?(pallet.code, ~r/^\d{18}$/)
    assert pallet.order_number == "PO-PALLET-1"
    assert pallet.to_gln == a.to_gln
    assert pallet.to_address == a.to_address
    assert pallet.shipper_ssccs |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([a.id, b.id])

    {path, _flash} = assert_redirect(view)
    assert path =~ "tab=pallets"
    assert path =~ "pallet=#{pallet.id}"

    [event] =
      Enum.filter(Outbox.list_events(organization.id), &(&1.event_type == "pallet_packing"))

    assert event.source_type == "manufacturer_pallet"
    assert event.source_id == pallet.id
    assert length(event.payload["childEPCs"]) == 2

    {:ok, next, _html} = live(conn, path)

    assert has_element?(next, "#pallet-parties-to", "Warehouse")
    assert has_element?(next, "#pallet-tab-ready", "1")
    assert has_element?(next, "#pallet-created-#{pallet.id}")
    assert has_element?(next, "#pallet-detail-#{pallet.id}", a.code)
    assert has_element?(next, "#pallet-preview-content-value-#{pallet.id}", "MIXED")
    assert has_element?(next, "#pallet-preview-mixed-note-#{pallet.id}")
    assert has_element?(next, "#pallet-preview-order-number-#{pallet.id}", "PO-PALLET-1")

    next |> element("#pallet-print-#{pallet.id}") |> render_click()
    assert has_element?(next, "#pallet-label-modal")

    {:ok, show, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/#{pallet.id}")
    assert has_element?(show, "#pallet-shipper-#{a.id}")
    assert has_element?(show, "#print-pallet-label", "Print label")
  end

  test "a single-batch pallet label carries the full GS1 content", %{
    conn: conn,
    organization: organization
  } do
    a = shipper!(organization.id, "SHIP-ONE-A", batch: "LOTONE")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)
    choose(view, a.to_gln)
    toggle(view, a)
    refute has_element?(view, "#pallet-builder-mixed")

    view |> form("#pallet-details-form") |> render_submit()
    [pallet] = Manufacturing.list_pallets(organization.id)
    {path, _flash} = assert_redirect(view)
    assert path =~ "tab=pallets"
    assert path =~ "pallet=#{pallet.id}"

    {:ok, show, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/#{pallet.id}")
    show |> element("#print-pallet-label") |> render_click()

    assert has_element?(
             show,
             "#pallet-label-content-value-#{pallet.id}",
             String.pad_leading(a.gtin, 14, "0")
           )

    assert has_element?(show, "#pallet-label-quantity-#{pallet.id}", "1")
    refute has_element?(show, "#pallet-label-mixed-note-#{pallet.id}")
  end

  test "the selection survives a remount", %{conn: conn, organization: organization} do
    shipper = shipper!(organization.id, "SHIP-REMOUNT")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)
    draft_path = latest_draft_path()
    choose(view, shipper.to_gln)
    toggle(view, shipper)
    assert selected?(view, shipper)

    {:ok, remounted, _html} = live(conn, draft_path)

    select_tab(remounted)

    assert selected?(remounted, shipper)
    assert has_element?(remounted, "#pallet-parties", shipper.to_gln)
  end

  test "unticking the last shipper keeps the destination until it is changed", %{
    conn: conn,
    organization: organization
  } do
    shipper = shipper!(organization.id, "SHIP-PICK")
    other = shipper!(organization.id, "SHIP-PICK-OTHER", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)
    choose(view, shipper.to_gln)
    toggle(view, shipper)
    toggle(view, shipper)

    refute selected?(view, shipper)
    assert has_element?(view, "#pallet-parties", shipper.to_gln)
    refute has_element?(view, "#pallet-row-#{other.id}")

    view |> element("#pallet-change-destination") |> render_click()

    assert has_element?(view, "#pallet-parties-to", "Set by the first shipper")
    assert has_element?(view, "#pallet-destination-#{other.to_gln}")
  end

  test "a destination can be searched and chosen, and survives a remount", %{
    conn: conn,
    organization: organization
  } do
    wanted_gln = Gln.generate!()
    wanted = shipper!(organization.id, "SHIP-WANTED", to_gln: wanted_gln)
    other = shipper!(organization.id, "SHIP-UNWANTED")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)
    draft_path = latest_draft_path()

    view
    |> form("#pallet-destination-search-form", %{"q" => wanted_gln})
    |> render_change()

    refute has_element?(view, "#pallet-destination-#{other.to_gln}")

    choose(view, wanted_gln)

    assert has_element?(view, "#pallet-parties", wanted_gln)
    assert has_element?(view, "#pallet-builder-empty")
    assert has_element?(view, "#pallet-row-#{wanted.id}")
    refute has_element?(view, "#pallet-row-#{other.id}")

    {:ok, remounted, _html} = live(conn, draft_path)

    select_tab(remounted)

    assert has_element?(remounted, "#pallet-parties", wanted_gln)
    refute has_element?(remounted, "#pallet-row-#{other.id}")
  end

  test "destination search also finds stock and shipper SSCCs are selected from the list", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-SCAN", batch: "LOTFINDME")
    other = shipper!(organization.id, "SHIP-SCAN-OTHER", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)

    assert has_element?(view, "#pallet-destination-search-form")
    refute has_element?(view, "#pallet-scan-form")
    assert has_element?(view, "#pallet-destination-#{first.to_gln}-batches", "LOTFINDME")

    view
    |> form("#pallet-destination-search-form", %{"q" => "findme"})
    |> render_change()

    assert has_element?(
             view,
             "#pallet-destination-#{first.to_gln}-batches mark.td-match",
             "FINDME"
           )

    assert has_element?(view, "#pallet-destination-#{first.to_gln}")
    refute has_element?(view, "#pallet-destination-#{other.to_gln}")

    choose(view, first.to_gln)
    assert has_element?(view, "#pallet-row-#{first.id}")
    view |> element("#pallet-change-destination") |> render_click()

    view
    |> form("#pallet-destination-search-form", %{"q" => first.to_gln})
    |> render_change()

    choose(view, first.to_gln)
    toggle(view, first)

    assert selected?(view, first)
    assert has_element?(view, "#pallet-parties", first.to_gln)
    refute has_element?(view, "#pallet-row-#{other.id}")
    refute has_element?(view, "#pallet-destination-search-form")
  end

  test "select all, group toggles, and clear selection keep the destination", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-CLEAR-A", batch: "LOTX")
    second = shipper!(organization.id, "SHIP-CLEAR-B", batch: "LOTX")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)
    choose(view, first.to_gln)

    view |> element("#pallet-select-all") |> render_click()
    assert selected?(view, first)
    assert selected?(view, second)

    view |> element("#pallet-clear-selection") |> render_click()
    refute selected?(view, first)
    refute selected?(view, second)
    assert has_element?(view, "#pallet-parties", first.to_gln)

    group = "#pallet-group-check-#{dom_id(first.gtin <> "LOTX")}"

    view |> element(group) |> render_click()
    assert selected?(view, first)
    refute selected?(view, second)

    view |> element(group) |> render_click()
    refute selected?(view, first)
  end

  test "mixed order numbers leave the optional pallet order number blank", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-PO-A")
    second = shipper!(organization.id, "SHIP-PO-B", order_number: "PO-OTHER")

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)
    choose(view, first.to_gln)
    toggle(view, first)
    assert has_element?(view, ~s(input#pallet-order-number[value="PO-24109"]))

    toggle(view, second)
    refute has_element?(view, ~s(input#pallet-order-number[value="PO-24109"]))

    view
    |> form("#pallet-details-form", %{"pallet" => %{"order_number" => ""}})
    |> render_submit()

    [pallet] = Manufacturing.list_pallets(organization.id)
    assert pallet.order_number == nil
  end

  test "ineligible shippers are hidden and seeded claims report errors", %{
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

    select_tab(view)
    draft_path = latest_draft_path()

    assert has_element?(view, "#pallet-destination-#{other_dest.to_gln}")
    choose(view, kept.to_gln)

    assert has_element?(view, "#pallet-row-#{kept.id}")
    refute has_element?(view, "#pallet-row-#{empty.id}")
    refute has_element?(view, "#pallet-row-#{shipped.id}")
    refute has_element?(view, "#pallet-row-#{other_dest.id}")

    toggle(view, kept)

    {:ok, empty_seed, _html} =
      live(conn, "#{draft_path}?#{URI.encode_query(sscc: empty.id)}")

    assert has_element?(empty_seed, "#pallet-rejection-#{dom_id(empty.code)}", "Empty shipper")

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
    select_tab(view)
    assert selected?(view, shipper)
  end

  test "batch shortcut preselects every matching shipper for one pallet", %{
    conn: conn,
    organization: organization
  } do
    first = shipper!(organization.id, "SHIP-BATCH-A", batch: "LOTAUTO")
    second = shipper!(organization.id, "SHIP-BATCH-B", batch: "LOTAUTO")
    other = shipper!(organization.id, "SHIP-OTHER", batch: "LOTOTHER")

    {:ok, view, _html} =
      live(
        conn,
        ~p"/manufacturer/aggregations/pallets/new?#{[sscc: first.id, q: "LOTAUTO", tab: "ready", all: "1"]}"
      )

    assert selected?(view, first)
    assert selected?(view, second)
    refute selected?(view, other)
    assert has_element?(view, "#pallet-builder-shippers", "2")
  end

  test "only lists and accepts shippers packed at the current site", %{
    conn: conn,
    organization: organization
  } do
    local = shipper!(organization.id, "SHIP-LOCAL", to_gln: Gln.generate!())

    elsewhere =
      shipper!(organization.id, "SHIP-ELSEWHERE",
        from_gln: Gln.generate!(),
        to_gln: Gln.generate!()
      )

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)

    assert has_element?(view, "#pallet-destination-#{local.to_gln}")
    refute has_element?(view, "#pallet-destination-#{elsewhere.to_gln}")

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
  end

  test "an open builder is left once the user switches away from its site", %{
    conn: conn,
    organization: organization,
    user: user
  } do
    shipper = shipper!(organization.id, "SHIP-STALE")
    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")
    select_tab(view)

    user
    |> Ecto.Changeset.change(current_site_id: nil)
    |> Repo.update!()

    choose(view, shipper.to_gln)

    assert_redirect(view, ~p"/manufacturer/aggregations")
  end

  test "destination cards are paginated and search returns to the first page", %{
    conn: conn,
    organization: organization
  } do
    shippers =
      for index <- 1..10,
          do: shipper!(organization.id, "SHIP-PAGE-#{index}", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)

    assert has_element?(view, "#pallet-destination-pagination", "of 10 destinations")

    hidden =
      Enum.find(shippers, &(not has_element?(view, "#pallet-destination-#{&1.to_gln}")))

    view
    |> element(~s(#pallet-destination-pagination button[aria-label="Next page"]))
    |> render_click()

    assert has_element?(view, "#pallet-destination-#{hidden.to_gln}")

    view
    |> form("#pallet-destination-search-form", %{"q" => hidden.to_gln})
    |> render_change()

    assert has_element?(view, "#pallet-destination-#{hidden.to_gln}")
    refute has_element?(view, "#pallet-destination-pagination")
  end

  test "a batch search finds the destination and opens on that stock", %{
    conn: conn,
    organization: organization
  } do
    yes = shipper!(organization.id, "SHIP-YES", batch: "yes")
    crowded = shipper!(organization.id, "SHIP-CROWD", batch: "b7891738")
    elsewhere = shipper!(organization.id, "SHIP-ELSE", batch: "otherlot", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)

    view
    |> form("#pallet-destination-search-form", %{"q" => "yes"})
    |> render_change()

    assert has_element?(view, "#pallet-destination-#{yes.to_gln}")
    assert has_element?(view, "#pallet-destination-#{yes.to_gln}-batches", "yes")
    assert has_element?(view, "#pallet-destination-match-#{yes.to_gln}", "1 of 2 shippers")
    refute has_element?(view, "#pallet-destination-#{elsewhere.to_gln}")

    choose(view, yes.to_gln)

    assert has_element?(view, ~s(#pallet-ready-search[value="yes"]))
    assert has_element?(view, "#pallet-row-#{yes.id}")
    refute has_element?(view, "#pallet-row-#{crowded.id}")

    view
    |> form("#pallet-ready-search-form", %{"q" => ""})
    |> render_change()

    assert has_element?(view, "#pallet-row-#{yes.id}")
    assert has_element?(view, "#pallet-row-#{crowded.id}")
  end

  test "batch groups are listed newest first", %{conn: conn, organization: organization} do
    older = shipper!(organization.id, "SHIP-OLD", batch: "AAA")
    newer = shipper!(organization.id, "SHIP-NEW", batch: "ZZZ")

    older
    |> Ecto.Changeset.change(gtin: newer.gtin, inserted_at: ~U[2020-01-01 00:00:00Z])
    |> Repo.update!()

    newer
    |> Ecto.Changeset.change(inserted_at: ~U[2024-06-01 00:00:00Z])
    |> Repo.update!()

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new")

    select_tab(view)
    choose(view, older.to_gln)

    html = render(view)
    newer_at = html_index(html, "pallet-group-#{dom_id(newer.gtin <> "ZZZ")}")
    older_at = html_index(html, "pallet-group-#{dom_id(newer.gtin <> "AAA")}")

    assert newer_at < older_at
  end

  defp html_index(html, id) do
    {index, _length} = :binary.match(html, id)
    index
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

  test "the pallets tab lists only pallets made in this build, not older ones on the route", %{
    conn: conn,
    organization: organization
  } do
    shipper = shipper!(organization.id, "SHIP-NEW", batch: "LOTNEW")

    {:ok, old} =
      manufacturer_pallet_fixture(organization.id, %{
        "code" => "006141410000000024",
        "status" => "completed",
        "from_gln" => Process.get(:origin_gln),
        "to_gln" => shipper.to_gln
      })

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new?tab=pallets")
    select_tab(view)
    choose(view, shipper.to_gln)

    view |> element("#pallet-tab-pallets, [phx-value-tab=pallets]") |> render_click()
    refute has_element?(view, "#pallet-created-#{old.id}")
  end

  test "building from a batch opens filtered to that batch", %{
    conn: conn,
    organization: organization
  } do
    wanted = shipper!(organization.id, "SHIP-WANT", batch: "LOTWANTED")
    other = shipper!(organization.id, "SHIP-OTHER", batch: "LOTELSE", to_gln: Gln.generate!())

    {:ok, view, _html} = live(conn, ~p"/manufacturer/aggregations/pallets/new?q=LOTWANTED")

    select_tab(view)

    assert has_element?(view, "#pallet-destination-#{wanted.to_gln}")
    refute has_element?(view, "#pallet-destination-#{other.to_gln}")
  end
end
