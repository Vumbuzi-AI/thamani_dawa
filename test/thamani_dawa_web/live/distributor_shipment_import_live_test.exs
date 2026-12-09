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

    file =
      file_input(view, "#shipment-import-form", :csv_file, [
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
end
