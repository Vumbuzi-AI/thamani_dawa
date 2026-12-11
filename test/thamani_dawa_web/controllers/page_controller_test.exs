defmodule ThamaniDawaWeb.PageControllerTest do
  use ThamaniDawaWeb.ConnCase

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.Scope

  test "GET / unauthenticated shows Get started and Log in", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "Every batch tracked. Every branch connected."
    assert html =~ "Log in"
    assert html =~ "Get started"
    assert html =~ "Medicine Traceability &amp; Pharmacy Operations · Thamani Dawa</title>"
    assert html =~ ~s(name="robots" content="index, follow")
    assert html =~ ~s(rel="canonical" href="#{ThamaniDawaWeb.Endpoint.url()}/")
    assert html =~ ~s(property="og:title")
    assert html =~ ~s(property="og:image")
    assert html =~ ~s(name="twitter:card" content="summary_large_image")
  end

  test "GET / authenticated as pharmacist redirects to /pharmacy", %{conn: conn} do
    user = staff_fixture(%{name: "Alice Specialist", role: :pharmacist})

    conn =
      conn
      |> log_in_user(user)
      |> get(~p"/")

    assert redirected_to(conn) == ~p"/pharmacy"
  end

  test "GET / authenticated as pharma_lab staff redirects to /pharmacy", %{conn: conn} do
    user = staff_fixture(%{name: "Bob Dual", role: :pharma_lab})

    conn =
      conn
      |> log_in_user(user)
      |> get(~p"/")

    assert redirected_to(conn) == ~p"/pharmacy"
  end

  test "GET / authenticated as admin redirects to /org/dashboard", %{conn: conn} do
    admin = user_fixture(%{name: "Charlie Admin"})

    conn =
      conn
      |> log_in_user(admin)
      |> get(~p"/")

    assert redirected_to(conn) == ~p"/org/dashboard"
  end

  test "GET / restores an admin's last selected site portal", %{conn: conn} do
    organization = organization_fixture(%{operating_models: [:distributor]})
    admin = user_fixture(%{organization_id: organization.id})
    site = site_fixture(%{organization_id: organization.id, activities: [:distribution]})
    {:ok, admin} = Accounts.switch_current_site(Scope.for_user(admin), site.id)

    conn =
      conn
      |> log_in_user(admin)
      |> get(~p"/")

    assert redirected_to(conn) == ~p"/distributor"
  end

  test "GET /get shows both store badges on a desktop browser", %{conn: conn} do
    conn =
      conn
      |> put_req_header("user-agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)")
      |> get(~p"/get")

    html = html_response(conn, 200)
    assert html =~ "Get the app"
    assert html =~ ~s(id="get-app-store")
    assert html =~ ~s(id="get-play-store")
    assert html =~ ThamaniDawa.AppStores.app_store_url()
    assert html =~ ThamaniDawa.AppStores.play_store_url()
  end

  test "GET /get sends an iPhone straight to the App Store", %{conn: conn} do
    conn =
      conn
      |> put_req_header("user-agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X)")
      |> get(~p"/get")

    assert redirected_to(conn, 302) == ThamaniDawa.AppStores.app_store_url()
  end

  test "GET /get keeps a signed-in phone on the store redirect", %{conn: conn} do
    user = staff_fixture(%{name: "Alice Specialist", role: :pharmacist})

    conn =
      conn
      |> log_in_user(user)
      |> put_req_header("user-agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X)")
      |> get(~p"/get")

    assert redirected_to(conn, 302) == ThamaniDawa.AppStores.app_store_url()
  end

  test "GET /get sends an Android phone to Google Play", %{conn: conn} do
    conn =
      conn
      |> put_req_header("user-agent", "Mozilla/5.0 (Linux; Android 14; Pixel 8)")
      |> get(~p"/get")

    assert redirected_to(conn, 302) ==
             "https://play.google.com/store/apps/details?id=com.gs1kenya.thamanimanufacturer"
  end

  test "GET /get sends Android to Play once the listing URL is set", %{conn: conn} do
    play_url = "https://play.google.com/store/apps/details?id=com.thamani.dawa"
    previous = Application.get_env(:thamani_dawa, :play_store_url)
    Application.put_env(:thamani_dawa, :play_store_url, play_url)
    on_exit(fn -> Application.put_env(:thamani_dawa, :play_store_url, previous) end)

    conn =
      conn
      |> put_req_header("user-agent", "Mozilla/5.0 (Linux; Android 14; Pixel 8)")
      |> get(~p"/get")

    assert redirected_to(conn, 302) == play_url
  end

  test "GET /privacy", %{conn: conn} do
    conn = get(conn, ~p"/privacy")
    assert html_response(conn, 200) =~ "Privacy"
  end

  test "GET /terms", %{conn: conn} do
    conn = get(conn, ~p"/terms")
    assert html_response(conn, 200) =~ "Terms"
  end

  test "GET /contact", %{conn: conn} do
    conn = get(conn, ~p"/contact")
    html = html_response(conn, 200)
    assert html =~ "Contact"
    assert html =~ "<form"
  end

  test "GET /developers is public and documents real partner workflows", %{conn: conn} do
    html = conn |> get(~p"/developers") |> html_response(200)

    assert html =~ "Partner API v1"
    assert html =~ "Common production use cases"
    assert html =~ "Serialize a production lot"
    assert html =~ "Receive, allocate and dispatch"
    assert html =~ "/serial-batches"
    assert html =~ "/receipts"
    assert html =~ "/developers/openapi.yaml"
  end

  test "GET /developers/openapi.yaml is public", %{conn: conn} do
    conn = get(conn, ~p"/developers/openapi.yaml")
    body = response(conn, 200)

    assert get_resp_header(conn, "content-type") |> hd() =~ "application/yaml"
    assert body =~ "openapi: 3.1.0"
    assert body =~ "/serial-batches:"
    assert body =~ "securitySchemes"
    assert body =~ "scheme: bearer"
  end
end
