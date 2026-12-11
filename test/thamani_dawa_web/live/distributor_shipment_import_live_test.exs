defmodule ThamaniDawaWeb.DistributorShipmentImportLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawa.Distributor.ShipmentImport

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> ThamaniDawaWeb.UserAuth.log_in_user(distributor)
    %{conn: conn, distributor: distributor}
  end

  test "downloads the template", %{conn: conn} do
    conn = get(conn, ~p"/distributor/shipments/import/template")
    assert response(conn, 200) == ShipmentImport.template()
  end

  test "downloads the simple template", %{conn: conn} do
    conn = get(conn, ~p"/distributor/shipments/import/template?format=simple")
    assert response(conn, 200) == ShipmentImport.template(:simple)
  end

  test "simple format ignores pick columns and creates drafts without pick lists", %{conn: conn} do
    destination = destination_fixture(nil)

    content =
      Enum.join(
        [
          Enum.join(ShipmentImport.columns(:simple) ++ ["pick_gtin"], ","),
          "PO-SIMPLE-1,,#{destination.gln},,,,,,,06199999999999"
        ],
        "\n"
      )

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/import")
    view |> element("#shipment-import-format-simple") |> render_click()

    file =
      file_input(view, "#shipment-import-form", :shipment_file, [
        %{name: "orders.csv", content: content, type: "text/csv"}
      ])

    render_upload(file, "orders.csv")
    view |> form("#shipment-import-form") |> render_submit()
    assert has_element?(view, "#import-order-0")

    view |> element("#shipment-import-confirm") |> render_click()
    assert has_element?(view, "#import-created-count", "1")
    refute has_element?(view, "#import-failures")
  end

  test "uploads a CSV, previews orders, and creates drafts", %{conn: conn} do
    destination = destination_fixture(nil)

    content =
      Enum.join(
        [
          Enum.join(ShipmentImport.columns(), ","),
          "PO-IMP-1,,#{destination.gln},,,,,,,,,,",
          "PO-IMP-2,,,,,,,,,,,,"
        ],
        "\n"
      )

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/import")
    view |> element("#shipment-import-format-full") |> render_click()

    file =
      file_input(view, "#shipment-import-form", :shipment_file, [
        %{name: "orders.csv", content: content, type: "text/csv"}
      ])

    render_upload(file, "orders.csv")
    view |> form("#shipment-import-form") |> render_submit()

    assert has_element?(view, "#import-order-0")
    assert has_element?(view, "#import-order-1")

    view |> element("#shipment-import-confirm") |> render_click()
    assert has_element?(view, "#import-created-count", "1")
    assert has_element?(view, "#import-failures")
  end

  test "the shipment form adds and removes pick lines", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/new")
    refute has_element?(view, "#pick-line-0")

    assert has_element?(view, "#add-pick-line")

    view
    |> form("#distributor-shipment-form")
    |> render_change(%{"shipment" => %{"pick_list_sort" => ["new"]}})

    assert has_element?(view, "#pick-line-0")
    assert has_element?(view, "#remove-pick-line-0")

    view
    |> form("#distributor-shipment-form")
    |> render_change(%{
      "shipment" => %{
        "pick_list" => %{"0" => %{"gtin" => ""}},
        "pick_list_sort" => ["0"],
        "pick_list_drop" => ["0"]
      }
    })

    refute has_element?(view, "#pick-line-0")
  end

  test "items show FEFO batches and split into shippers", %{conn: conn, distributor: distributor} do
    product =
      ThamaniDawa.ProductsFixtures.product_fixture(%{
        organization_id: distributor.organization_id
      })

    for {lot, days, qty} <- [{"LOTLATE", 400, 40}, {"LOTSOON", 60, 10}] do
      batch =
        received_unit_fixture(
          distributor.organization_id,
          distributor.current_site_id,
          distributor.id,
          %{
            product: product,
            batch_no: lot,
            expiry_date: Date.add(Date.utc_today(), days)
          }
        )

      ThamaniDawa.Repo.update!(
        Ecto.Changeset.change(batch, remaining_quantity: qty, quantity: qty)
      )
    end

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/new")

    params = fn extra ->
      %{
        "shipment" =>
          Map.merge(
            %{
              "pick_list_sort" => ["0"],
              "pick_list" => %{
                "0" => %{"gtin" => product.gtin, "quantity" => "30", "batch" => ""}
              }
            },
            extra
          )
      }
    end

    view |> form("#distributor-shipment-form") |> render_change(params.(%{}))

    assert has_element?(view, "#pick-line-0-plan", "LOTSOON")
    assert has_element?(view, "#pick-line-0-plan", "LOTLATE")
    assert has_element?(view, "#pick-total", "30 units")
    refute has_element?(view, "#shipper-preview")

    assert has_element?(view, "#split-mode-none[aria-checked=true]")

    view |> element("#split-mode-shippers") |> render_click()
    assert has_element?(view, "#split-mode-shippers[aria-checked=true]")
    assert has_element?(view, "#shipper-preview-1", "15")
    assert has_element?(view, "#shipper-preview-2", "15")
    assert has_element?(view, "#split-summary", "2 shippers of 15 units")

    view |> element("#split-value-up") |> render_click()
    assert has_element?(view, "#shipper-preview-3")
    assert has_element?(view, "#split-summary", "3 shippers of 10 units")
  end

  test "the shipment page opens on its packing list", %{conn: conn, distributor: distributor} do
    product =
      ThamaniDawa.ProductsFixtures.product_fixture(%{
        organization_id: distributor.organization_id
      })

    batch =
      received_unit_fixture(
        distributor.organization_id,
        distributor.current_site_id,
        distributor.id,
        %{
          product: product,
          batch_no: "LOTA"
        }
      )

    ThamaniDawa.Repo.update!(Ecto.Changeset.change(batch, remaining_quantity: 30, quantity: 30))

    warehouse =
      ThamaniDawa.Sites.get_site!(distributor.organization_id, distributor.current_site_id)

    shipment =
      shipment_fixture(distributor.organization_id, distributor, %{warehouse: warehouse})

    {:ok, _} =
      ThamaniDawa.Distributor.update_shipment(
        distributor.organization_id,
        distributor,
        shipment,
        %{
          "split_mode" => "shippers",
          "split_value" => "2",
          "pick_list" => %{"0" => %{"gtin" => product.gtin, "quantity" => "20"}}
        }
      )

    {:ok, view, _html} = live(conn, ~p"/distributor/shipments/#{shipment.id}")

    assert has_element?(view, "#shipment-tab-packing")
    assert has_element?(view, "#shipment-packing-panel:not([hidden])")
    assert has_element?(view, "#shipment-packing-plan-1", "0 / 10 packed")
    assert has_element?(view, "#shipment-packing-plan-2", "LOTA")
  end
end
