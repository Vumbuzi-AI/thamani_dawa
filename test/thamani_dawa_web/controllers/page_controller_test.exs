defmodule ThamaniDawaWeb.PageControllerTest do
  use ThamaniDawaWeb.ConnCase

  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.Scope

  test "GET / unauthenticated shows the landing page", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "The link between your GS1 codes and Kenya"
    assert html =~ "Log in"
    assert html =~ "Get compliant"
    assert html =~ ~s(href="/signup")
    assert html =~ "GS1 traceability for Kenyan medicine supply · Thamani Dawa</title>"
    assert html =~ ~s(name="robots" content="index, follow")
    assert html =~ ~s(rel="canonical" href="#{ThamaniDawaWeb.Endpoint.url()}/")
    assert html =~ ~s(property="og:title")
    assert html =~ ~s(property="og:image")
    assert html =~ ~s(name="twitter:card" content="summary_large_image")

    image = ThamaniDawaWeb.Hosts.url(:app, "/images/og/og-landing.png")
    assert html =~ ~s(property="og:image" content="#{image}")
    assert html =~ ~s(name="twitter:image" content="#{image}")
    assert html =~ ~s(property="og:image:width" content="1200")
    assert html =~ ~s(property="og:title" content="GS1 traceability for Kenyan medicine supply")
    assert html =~ ~s(name="twitter:image:alt")

    assert File.exists?(
             Application.app_dir(:thamani_dawa, "priv/static/images/og/og-landing.png")
           )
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
    assert html =~ ~s(id="contact-form")
  end

  describe "POST /contact" do
    import Swoosh.TestAssertions

    @valid %{
      "name" => "Jane Wanjiru",
      "email" => "jane@example.co.ke",
      "organization" => "Acme Pharma",
      "message" => "We would like a walkthrough for our plant."
    }

    test "emails the team with the agreed recipients", %{conn: conn} do
      html = conn |> post(~p"/contact", %{"contact" => @valid}) |> html_response(200)
      assert html =~ ~s(id="contact-sent")

      assert_email_sent(fn email ->
        assert email.to == [{"", "munavu@vumbuzi-ai.com"}]

        assert email.cc |> Enum.map(&elem(&1, 1)) |> Enum.sort() ==
                 Enum.sort([
                   "lucy@vumbuzi-ai.com",
                   "sean@vumbuzi-ai.com",
                   "jackline.wavinya@gs1kenya.org",
                   "joss@gs1kenya.org",
                   "nelson@gs1kenya.org"
                 ])

        assert email.reply_to == {"Jane Wanjiru", "jane@example.co.ke"}
        assert email.subject =~ "Jane Wanjiru (Acme Pharma)"
        assert email.text_body =~ "walkthrough for our plant"
      end)
    end

    test "re-renders with errors and sends nothing when invalid", %{conn: conn} do
      html =
        conn
        |> post(~p"/contact", %{"contact" => %{@valid | "email" => "nope"}})
        |> html_response(422)

      assert html =~ "must be a valid email"
      assert_no_email_sent()
    end

    test "silently drops honeypot submissions", %{conn: conn} do
      html =
        conn
        |> post(~p"/contact", %{"contact" => Map.put(@valid, "website", "spam.example")})
        |> html_response(200)

      assert html =~ ~s(id="contact-sent")
      assert_no_email_sent()
    end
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
    assert html =~ "https://thamanidawa.com/partner/v1"
    refute html =~ "localhost"
  end

  test "GET /developers/openapi.yaml is public", %{conn: conn} do
    conn = get(conn, ~p"/developers/openapi.yaml")
    body = response(conn, 200)

    assert get_resp_header(conn, "content-type") |> hd() =~ "application/yaml"
    assert body =~ "openapi: 3.1.0"
    assert body =~ "/serial-batches:"
    assert body =~ "securitySchemes"
    assert body =~ "scheme: bearer"
    assert body =~ "https://thamanidawa.com/partner/v1"
    refute body =~ "localhost"
  end
end
