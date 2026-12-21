defmodule ThamaniDawaWeb.UserManualPdfControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import ThamaniDawa.DistributorFixtures
  import ThamaniDawa.ManufacturerFixtures

  test "manufacturer downloads a freshly rendered PDF", %{conn: conn} do
    conn = sign_in(conn, manufacturer_user_fixture())
    conn = get(conn, ~p"/manufacturer/manual/pdf")

    assert response(conn, 200) =~ "%PDF-"
    assert get_resp_header(conn, "content-type") == ["application/pdf"]
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ "thamani-dawa-manufacturer-manual.pdf"
  end

  test "distributor downloads their manual", %{conn: conn} do
    conn = sign_in(conn, distributor_user_fixture(%{roles: [:distributor]}))
    conn = get(conn, ~p"/distributor/manual/pdf")

    assert response(conn, 200) =~ "%PDF-"
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ "thamani-dawa-distributor-manual.pdf"
  end

  test "admin downloads the Headquarters manual", %{conn: conn} do
    conn = sign_in(conn, manufacturer_user_fixture(%{roles: [:admin]}))
    conn = get(conn, ~p"/org/manual/pdf")

    assert response(conn, 200) =~ "%PDF-"
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ "thamani-dawa-headquarters-manual.pdf"
  end

  test "anonymous visitors must sign in before downloading", %{conn: conn} do
    conn = get(conn, ~p"/manufacturer/manual/pdf")
    assert redirected_to(conn) == ~p"/"
  end

  defp sign_in(conn, user) do
    conn
    |> init_test_session(%{})
    |> ThamaniDawaWeb.UserAuth.log_in_user(user)
  end
end
