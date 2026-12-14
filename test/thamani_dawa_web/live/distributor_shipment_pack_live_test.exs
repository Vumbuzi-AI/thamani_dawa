defmodule ThamaniDawaWeb.DistributorShipmentPackLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Gln
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.ProductsFixtures
  alias ThamaniDawa.Sites

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    warehouse = Sites.get_site!(distributor.organization_id, distributor.current_site_id)
    destination = destination_fixture(distributor.organization_id)

    shipment =
      shipment_fixture(distributor.organization_id, distributor, %{
        warehouse: warehouse,
        destination: destination
      })

    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)
    %{conn: conn, shipment: shipment, distributor: distributor, warehouse: warehouse}
  end

  defp sscc do
    body =
      "0616" <> String.pad_leading(Integer.to_string(System.unique_integer([:positive])), 13, "0")

    body <> Integer.to_string(Sscc.mod10_check_digit(body))
  end

  defp receive_pallet(ctx, product, shippers) do
    line = fn serials ->
      %{
        gtin: product.gtin,
        product_name: product.generic_name,
        batch_no: "LOTW",
        production_date: ~D[2026-01-01],
        expiry_date: Date.add(Date.utc_today(), 400),
        serials: serials
      }
    end

    contents = %{
      sscc: sscc(),
      kind: :pallet,
      source: :platform,
      origin: nil,
      lines: [],
      cases: Enum.map(shippers, &%{sscc: sscc(), lines: [line.(&1)]})
    }

    scope = Authorization.scope_for_user(ctx.distributor)
    origin = %{gln: Gln.generate!(), company: "Factory"}
    {:ok, _receipt} = GoodsReceipts.receive_sscc(scope, ctx.warehouse, contents, origin)
    contents
  end

  defp pack_tab(view, shipment) do
    render_patch(view, ~p"/distributor/shipments/#{shipment.id}/pack?tab=pack")
    view
  end

  defp shipper_ids(shipment, kind) do
    ThamaniDawa.Repo.all(
      from sh in ThamaniDawa.Distributor.Shipper,
        where: sh.shipment_id == ^shipment.id and sh.kind == ^kind,
        order_by: sh.id,
        select: sh.id
    )
  end

  test "an empty draft shows the pick tab and nothing to arrange", %{
    conn: conn,
    shipment: shipment
  } do
    {:ok, show, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
    assert has_element?(show, "#pack-distributor-shipment")

    {:ok, pack, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}/pack")

    pack |> element("#pack-mode-break_bulk") |> render_click()
    assert has_element?(pack, "#pack-search-form")
    assert has_element?(pack, "#submit-packed-shipment[disabled]")
    refute has_element?(pack, "#pack-picked")

    pack |> form("#pack-search-form", search: %{q: "061600000000099999"}) |> render_submit()
    assert has_element?(pack, "#pack-find-error")

    pack
    |> form("#pack-search-form", search: %{q: "010614141000001221NOTSTOCKED"})
    |> render_submit()

    assert has_element?(pack, "#pack-find-error")

    pack_tab(pack, shipment)
    assert has_element?(pack, "#pack-empty")
    refute has_element?(pack, "#pack-search-form")
  end

  test "stock is found by product name and picked whole or as packs", ctx do
    product =
      ProductsFixtures.product_fixture(%{
        organization_id: ctx.distributor.organization_id,
        generic_name: "Zentramycin"
      })

    contents = receive_pallet(ctx, product, [["W1", "W2", "W3"], ["W4", "W5", "W6"]])
    [first, second] = contents.cases

    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")

    pack |> element("#pack-mode-break_bulk") |> render_click()

    pack |> form("#pack-search-form", search: %{q: "zentra"}) |> render_change()
    assert has_element?(pack, "#pack-result-#{product.id}")

    pack |> element("#pack-result-#{product.id}") |> render_click()
    assert has_element?(pack, "#pack-stock")

    pack |> element("button[phx-value-sscc='#{first.sscc}']") |> render_click()
    assert has_element?(pack, "#pack-picked")

    pack |> form("#pack-search-form", search: %{q: product.gtin}) |> render_submit()
    assert has_element?(pack, "#pack-product")

    pack
    |> element("form[id^='pack-take-'][id$='-#{unit_id(second.sscc)}']")
    |> render_submit(%{take: %{count: "2"}})

    refute has_element?(pack, "#submit-packed-shipment[disabled]")

    pack_tab(pack, ctx.shipment)
    assert has_element?(pack, "#pack-units tr", "As received")
    assert has_element?(pack, "#pack-units tr", "New shipper of loose packs")
  end

  test "received pallets are listed and added whole", ctx do
    product =
      ProductsFixtures.product_fixture(%{organization_id: ctx.distributor.organization_id})

    contents = receive_pallet(ctx, product, [["R1", "R2"], ["R3", "R4"]])

    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")
    assert has_element?(pack, "#pack-mode-choice")
    refute has_element?(pack, "#pack-search-form")

    pack |> element("#pack-mode-whole") |> render_click()
    assert has_element?(pack, "#pack-units", contents.sscc)

    pack |> element("#pack-units button[phx-value-sscc='#{contents.sscc}']") |> render_click()
    assert has_element?(pack, "#pack-picked")
    refute has_element?(pack, "#pack-units button[phx-value-sscc='#{contents.sscc}']")
  end

  test "one field filters received units and adds a scanned SSCC", ctx do
    org_id = ctx.distributor.organization_id
    amoxil = ProductsFixtures.product_fixture(%{organization_id: org_id, generic_name: "Amoxil"})
    brufen = ProductsFixtures.product_fixture(%{organization_id: org_id, generic_name: "Brufen"})
    first = receive_pallet(ctx, amoxil, [["F1", "F2"]])
    second = receive_pallet(ctx, brufen, [["G1", "G2"]])

    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")
    assert has_element?(pack, "#pack-picked-empty")

    pack |> form("#pack-sscc-form", units: %{q: "amox"}) |> render_change()
    assert has_element?(pack, "#pack-units-ready", first.sscc)
    refute has_element?(pack, "#pack-units-ready", second.sscc)

    pack |> form("#pack-sscc-form", units: %{q: amoxil.gtin}) |> render_submit()
    assert has_element?(pack, "#pack-sscc-error", "not an SSCC")

    pack |> form("#pack-sscc-form", units: %{q: "00" <> first.sscc}) |> render_submit()
    refute has_element?(pack, "#pack-sscc-error")
    assert has_element?(pack, "#pack-picked", first.sscc)
    assert has_element?(pack, "#pack-units-ready", second.sscc)
  end

  test "an opened unit breaks bulk straight into its product", ctx do
    product =
      ProductsFixtures.product_fixture(%{organization_id: ctx.distributor.organization_id})

    contents = receive_pallet(ctx, product, [["O1", "O2"], ["O3", "O4"]])
    pallet_id = unit_id(contents.sscc)

    ThamaniDawa.Repo.update_all(
      from(u in ThamaniDawa.Batches.LogisticUnit, where: u.id == ^pallet_id),
      set: [status: :disaggregated]
    )

    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")
    refute has_element?(pack, "#pack-unit-add-#{pallet_id}")
    pack |> element("#pack-units-opened #pack-unit-bulk-#{pallet_id}") |> render_click()
    assert has_element?(pack, "#pack-product")
    assert has_element?(pack, "#pack-stock", contents.sscc)
  end

  test "scanning adds directly and repeats are refused", ctx do
    product =
      ProductsFixtures.product_fixture(%{organization_id: ctx.distributor.organization_id})

    contents = receive_pallet(ctx, product, [["S1", "S2"], ["S3", "S4"]])
    [first, _second] = contents.cases

    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")

    pack |> element("#pack-mode-break_bulk") |> render_click()

    pack |> form("#pack-search-form", search: %{q: "00" <> first.sscc}) |> render_submit()
    refute has_element?(pack, "#pack-find-error")

    pack |> form("#pack-search-form", search: %{q: first.sscc}) |> render_submit()

    assert has_element?(
             pack,
             "#pack-find-error",
             "Shipper #{first.sscc} is already in this shipment."
           )

    code = "01" <> product.gtin <> "21S3"
    pack |> form("#pack-search-form", search: %{q: code}) |> render_submit()
    refute has_element?(pack, "#pack-find-error")

    pack |> form("#pack-search-form", search: %{q: code}) |> render_submit()
    assert has_element?(pack, "#pack-find-error", "Pack S3 is already in")
    pack |> element("#pack-remove-offered") |> render_click()
    refute has_element?(pack, "#pack-find-error")
    assert shipper_ids(ctx.shipment, "new_shipper") == []

    pack |> form("#pack-search-form", search: %{q: first.sscc}) |> render_submit()
    pack |> element("#pack-remove-offered") |> render_click()
    assert shipper_ids(ctx.shipment, "existing_shipper") == []
    refute has_element?(pack, "#pack-picked")
  end

  test "a started draft offers to continue packing on the pack tab", ctx do
    product =
      ProductsFixtures.product_fixture(%{organization_id: ctx.distributor.organization_id})

    [first] = receive_pallet(ctx, product, [["C1", "C2"]]).cases
    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")
    pack |> element("#pack-mode-break_bulk") |> render_click()
    pack |> form("#pack-search-form", search: %{q: first.sscc}) |> render_submit()

    {:ok, show, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}")
    assert has_element?(show, "#pack-distributor-shipment", "Continue packing")
    assert has_element?(show, "#draft-banner", "Packing has started")

    {:ok, resumed, _html} =
      show |> element("#pack-distributor-shipment") |> render_click() |> follow_redirect(ctx.conn)

    assert has_element?(resumed, "#pack-contents")
    assert has_element?(resumed, "#pack-units tr", "As received")
  end

  test "shippers go on pallets and come off again on the pack tab", ctx do
    product =
      ProductsFixtures.product_fixture(%{organization_id: ctx.distributor.organization_id})

    contents = receive_pallet(ctx, product, [["P1", "P2"], ["P3", "P4"], ["P5", "P6"]])
    [first, second, third] = contents.cases

    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")

    pack |> element("#pack-mode-break_bulk") |> render_click()

    for unit <- [first, second, third],
        do: pack |> form("#pack-search-form", search: %{q: unit.sscc}) |> render_submit()

    pack_tab(pack, ctx.shipment)
    [a, b, c] = shipper_ids(ctx.shipment, "existing_shipper")
    refute has_element?(pack, "#remove-packed-unit-#{a}")
    refute has_element?(pack, "#pack-pallet-bar")

    pack |> element("#pack-select-all") |> render_click()
    assert has_element?(pack, "#pack-pallet-bar", "Put 3 shippers on")
    pack |> element("#pack-select-#{c}") |> render_click()
    pack |> element("#pack-to-new-pallet") |> render_click()
    [pallet] = shipper_ids(ctx.shipment, "new_pallet")
    assert has_element?(pack, "#take-off-#{a}")

    pack |> element("#pack-select-#{c}") |> render_click()
    pack |> element("#pack-to-pallet-#{pallet}") |> render_click()
    assert has_element?(pack, "#take-off-#{c}")

    refute has_element?(pack, "#pack-select-#{a}")

    {:ok, show, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}")
    assert has_element?(show, "#shipper-row-#{pallet}", "3 shippers")
    assert has_element?(show, "#shipper-row-#{pallet}", "6")
    assert has_element?(show, "#distributor-shippers", "1 pallet · 3 shippers")

    pack |> element("#take-off-#{a}") |> render_click()
    refute has_element?(pack, "#take-off-#{a}")
    assert has_element?(pack, "#pack-select-#{a}")

    pack |> element("#unwrap-pallet-#{pallet}") |> render_click()
    assert shipper_ids(ctx.shipment, "new_pallet") == []
    refute has_element?(pack, "#take-off-#{b}")
  end

  test "loose packs can be split across break-bulk shippers", ctx do
    product =
      ProductsFixtures.product_fixture(%{organization_id: ctx.distributor.organization_id})

    receive_pallet(ctx, product, [["L1", "L2", "L3", "L4"]])
    {:ok, pack, _html} = live(ctx.conn, ~p"/distributor/shipments/#{ctx.shipment.id}/pack")
    pack |> element("#pack-mode-break_bulk") |> render_click()

    for serial <- ["L1", "L2", "L3"] do
      pack
      |> form("#pack-search-form", search: %{q: "01" <> product.gtin <> "21" <> serial})
      |> render_submit()
    end

    assert has_element?(pack, "#pack-picked", "3 loose packs")
    assert has_element?(pack, "#pack-picked-units li", "Loose packs")

    pack |> form("#pack-search-form", search: %{q: "L4"}) |> render_change()
    assert has_element?(pack, "#pack-serial-hit", "L4")
    pack |> element("#pack-add-serial") |> render_click()
    refute has_element?(pack, "#pack-find-error")
    assert has_element?(pack, "#pack-picked", "4 loose packs")

    group = element(pack, "[id^='toggle-group-']")
    render_click(group)

    [l4] =
      ThamaniDawa.Repo.all(
        from i in ThamaniDawa.Distributor.ShipmentItem,
          where: i.shipment_id == ^ctx.shipment.id and i.serial == "L4",
          select: i.id
      )

    pack |> element("#remove-item-#{l4}") |> render_click()
    assert has_element?(pack, "#pack-picked", "3 loose packs")

    pack_tab(pack, ctx.shipment)
    [bulk] = shipper_ids(ctx.shipment, "new_shipper")
    pack |> element("#toggle-packs-#{bulk}") |> render_click()

    [item | _] =
      ThamaniDawa.Repo.all(
        from i in ThamaniDawa.Distributor.ShipmentItem,
          where: i.shipper_id == ^bulk,
          order_by: i.id,
          select: i.id
      )

    pack |> element("#pack-items-all-#{bulk}") |> render_click()
    assert has_element?(pack, "#pack-move-bar", "Move 3 packs to")
    pack |> element("#pack-items-all-#{bulk}") |> render_click()
    refute has_element?(pack, "#pack-move-bar")

    pack |> element("#pack-item-#{item}") |> render_click()
    pack |> element("#pack-move-to-new") |> render_click()
    assert length(shipper_ids(ctx.shipment, "new_shipper")) == 2

    [_old, new] = shipper_ids(ctx.shipment, "new_shipper")
    pack |> element("#pack-item-#{item}") |> render_click()
    pack |> element("#pack-move-to-#{bulk}") |> render_click()
    assert shipper_ids(ctx.shipment, "new_shipper") == [bulk]
    refute new in shipper_ids(ctx.shipment, "new_shipper")
  end

  defp unit_id(sscc) do
    ThamaniDawa.Repo.get_by!(ThamaniDawa.Batches.LogisticUnit, sscc: sscc).id
  end

  test "a draft can be packed on the portal", %{conn: conn, shipment: shipment} do
    {:ok, show, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")
    assert has_element?(show, "#pack-distributor-shipment")

    {:ok, pack, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}/pack")

    pack |> element("#pack-mode-break_bulk") |> render_click()
    assert has_element?(pack, "#pack-search-form")
    assert has_element?(pack, "#submit-packed-shipment[disabled]")
    refute has_element?(pack, "#pack-contents")

    pack |> form("#pack-search-form", search: %{q: "061600000000099999"}) |> render_submit()
    assert has_element?(pack, "#pack-find-error")

    pack
    |> form("#pack-search-form", search: %{q: "010614141000001221NOTSTOCKED"})
    |> render_submit()

    assert has_element?(pack, "#pack-find-error")
  end
end
