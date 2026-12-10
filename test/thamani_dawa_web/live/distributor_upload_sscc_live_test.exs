defmodule ThamaniDawaWeb.DistributorUploadSsccLiveTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.DistributorFixtures

  alias ThamaniDawaWeb.UserAuth

  setup %{conn: conn} do
    distributor = distributor_user_fixture(%{roles: [:admin, :distributor]})
    conn = conn |> init_test_session(%{}) |> UserAuth.log_in_user(distributor)
    %{conn: conn}
  end

  test "adds a pallet, a shipper on it, its contents, and uploads it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/data-upload")
    assert has_element?(view, "#add-upload-sscc")

    {:ok, view, _html} = live(conn, ~p"/distributor/data-upload/ssccs/new")
    assert has_element?(view, "#upload-party-from")

    {:ok, pallet_view, _html} =
      view
      |> form("#upload-sscc-form",
        sscc: %{
          sscc: "061600000000000029",
          from_gln: "0614141000784",
          from_company_name: "Origin Ltd",
          from_address: "Nairobi",
          from_po_box: "P.O. Box 1",
          to_gln: "0614141000456",
          to_company_name: "Destination Ltd",
          to_address: "Mombasa",
          to_po_box: "P.O. Box 2"
        }
      )
      |> render_submit()
      |> follow_redirect(conn)

    assert has_element?(pallet_view, "#add-pallet-shipper")

    {:ok, shipper_form, _html} =
      pallet_view |> element("#add-pallet-shipper") |> render_click() |> follow_redirect(conn)

    refute has_element?(shipper_form, "#upload-party-from")

    {:ok, shipper_view, _html} =
      shipper_form
      |> form("#upload-sscc-form", sscc: %{sscc: "061600000000000012"})
      |> render_submit()
      |> follow_redirect(conn)

    shipper_view
    |> form("#upload-line-form",
      line: %{
        gtin: "06160000000000",
        batch: "B1",
        production_date: "2026-01-01",
        expiry_date: "2028-01-01"
      }
    )
    |> render_submit()

    assert has_element?(shipper_view, "#upload-shipper-lines")

    shipper_view
    |> form("#upload-serials-form", serials: %{serials: "S1\nS2"})
    |> render_submit()

    refute has_element?(shipper_view, "#upload-serials-error")

    shipper_view |> element("#upload-shipper-to-gs1") |> render_click()
    {path, _flash} = assert_redirect(shipper_view)
    assert path =~ ~r"^/distributor/data-upload/pallets/\d+$"

    {:ok, uploaded_view, _html} = live(conn, path)
    refute has_element?(uploaded_view, "#upload-shipper-error")

    {:ok, index, _html} = live(conn, ~p"/distributor/data-upload")
    assert has_element?(index, "#upload-pallets")
  end

  test "shows a loose shipper's validation errors", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/distributor/data-upload/ssccs/new")
    view |> element("#upload-kind-shipper") |> render_click()

    html = view |> form("#upload-sscc-form", sscc: %{sscc: "123"}) |> render_submit()
    assert html =~ "must be a valid 18-digit SSCC"
  end
end
