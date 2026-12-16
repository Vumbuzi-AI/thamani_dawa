defmodule ThamaniDawaWeb.SessionControllerTest do
  @moduledoc """
  Covers the acceptance criteria for role-based login redirects (§7):
  admin lands on /org/sites, pharmacist lands on /pharmacy, lab technician lands on /lab.
  """

  use ThamaniDawaWeb.ConnCase, async: false

  import Ecto.Changeset
  import ThamaniDawa.AccountsFixtures
  import ThamaniDawa.OrganizationsFixtures
  import ThamaniDawa.SitesFixtures

  alias ThamaniDawa.Repo

  describe "GET /login" do
    test "carries the app's social card", %{conn: conn} do
      html = conn |> get(~p"/login") |> html_response(200)
      image = ThamaniDawaWeb.Hosts.url(:app, "/images/og/og-landing.png")

      assert html =~ ~s(property="og:image" content="#{image}")
      assert html =~ ~s(property="og:image:width" content="1200")
    end

    test "renders the login form for unauthenticated users", %{conn: conn} do
      conn = get(conn, ~p"/login")

      assert html_response(conn, 200) =~ ~s(id="login-submit")
    end

    test "renders one-click login forms with the seeded credentials for all eight roles", %{
      conn: conn
    } do
      document =
        conn
        |> get(~p"/login")
        |> html_response(200)
        |> LazyHTML.from_document()

      assert Enum.count(LazyHTML.query(document, "#demo-login-accounts form")) == 8

      for id <-
            ~w(superadmin admin pharmacist lab pharma-lab distributor manufacturer manufacturer-distributor) do
        assert Enum.count(LazyHTML.query(document, "#demo-login-#{id}")) == 1
        assert Enum.count(LazyHTML.query(document, "#demo-login-#{id} input[name=email]")) == 1
        assert Enum.count(LazyHTML.query(document, "#demo-login-#{id} input[name=password]")) == 1
        assert Enum.count(LazyHTML.query(document, "#demo-login-#{id}-submit")) == 1
      end

      assert Enum.count(
               LazyHTML.query(
                 document,
                 ~s(#demo-login-superadmin input[name=password][value="password123"])
               )
             ) == 1
    end

    test "redirects an authenticated user to their portal", %{conn: conn} do
      pharmacist = staff_fixture(%{role: :pharmacist})

      conn =
        conn
        |> log_in_user(pharmacist)
        |> get(~p"/login")

      assert redirected_to(conn) == ~p"/pharmacy"
    end

    test "redirects an authenticated admin with unfinished setup to onboarding", %{conn: conn} do
      admin = user_fixture()

      conn =
        conn
        |> log_in_user(admin)
        |> get(~p"/login")

      assert redirected_to(conn) == ~p"/onboarding"
    end
  end

  describe "DELETE /logout" do
    test "logs the user out and redirects home", %{conn: conn} do
      admin = user_fixture()

      conn =
        conn
        |> log_in_user(admin)
        |> delete(~p"/logout")

      assert redirected_to(conn) == ~p"/"
      assert get_session(conn, :user_token) == nil

      conn = conn |> recycle() |> get(~p"/")
      assert html_response(conn, 200) =~ "Get compliant"
    end
  end

  describe "POST /login" do
    setup context do
      if context[:without_gs1_sso], do: without_gs1_sso(context), else: :ok
    end

    test "refuses an administrator's password and points them to GS1 Kenya", %{conn: conn} do
      admin = user_fixture(%{roles: [:admin]})

      conn =
        post(conn, ~p"/login", %{"email" => admin.email, "password" => valid_user_password()})

      assert html_response(conn, 200) =~ "Administrators sign in with GS1 Kenya"
      refute get_session(conn, :user_token)
    end

    test "redirects a platform superadmin to the platform console", %{conn: conn} do
      superadmin = superadmin_fixture()

      conn = post(conn, ~p"/login", %{email: superadmin.email, password: valid_user_password()})

      assert redirected_to(conn) == ~p"/platform"
    end

    test "sends a demo admin straight to the dashboard", %{conn: conn} do
      admin = user_fixture(%{email: "admin@gmail.com"})

      conn = post(conn, ~p"/login", %{email: admin.email, password: valid_user_password()})

      assert redirected_to(conn) == ~p"/org/dashboard"
    end

    @tag :without_gs1_sso
    test "sends a freshly-signed-up admin to the onboarding checklist when it's incomplete", %{
      conn: conn
    } do
      admin = user_fixture()

      conn =
        post(conn, ~p"/login", %{
          "user" => %{"email" => admin.email, "password" => valid_user_password()},
          "start_tour" => "true"
        })

      assert redirected_to(conn) == ~p"/onboarding"
    end

    @tag :without_gs1_sso
    test "starts the organization tour after signup once the checklist is already complete", %{
      conn: conn
    } do
      organization = organization_fixture()
      admin = user_fixture(%{organization_id: organization.id})
      user_fixture(%{organization_id: organization.id})

      site =
        site_fixture(%{organization_id: organization.id, address: "12 Market Street"})

      {:ok, _site} =
        ThamaniDawa.Sites.update_site(site, %{
          address: "12 Market Street",
          activities: [:pharmacy]
        })

      site_fixture(%{organization_id: organization.id})

      ThamaniDawa.Products.create_product(organization.id, %{
        generic_name: "Paracetamol",
        gtin: ThamaniDawa.BatchesFixtures.unique_gtin(),
        category: "Analgesic",
        uom: "U2",
        price: 100
      })

      ThamaniDawa.Suppliers.create_supplier(organization.id, %{
        name: "Acme Supplies",
        phone: "0700000000",
        email: "supplier@example.com"
      })

      {:ok, organization} = ThamaniDawa.Organizations.set_gs1_api_key(organization, "gs1-secret")

      {:ok, _organization} =
        ThamaniDawa.Organizations.set_epcis_api_key(organization, "facility", "facility-secret")

      conn =
        post(conn, ~p"/login", %{
          "user" => %{"email" => admin.email, "password" => valid_user_password()},
          "start_tour" => "true"
        })

      assert redirected_to(conn) == ~p"/org/dashboard?tour=1"
    end

    @tag :without_gs1_sso
    test "resumes onboarding for an admin with incomplete setup", %{conn: conn} do
      admin = user_fixture()

      conn =
        post(conn, ~p"/login", %{"email" => admin.email, "password" => valid_user_password()})

      assert redirected_to(conn) == ~p"/onboarding"
    end

    test "redirects a pharmacist to /pharmacy", %{conn: conn} do
      pharmacist = staff_fixture(%{role: :pharmacist})

      conn =
        post(conn, ~p"/login", %{
          "email" => pharmacist.email,
          "password" => valid_user_password()
        })

      assert redirected_to(conn) == ~p"/pharmacy?tour=1"
    end

    test "redirects a lab technician to /lab", %{conn: conn} do
      lab_technician = staff_fixture(%{role: :lab_technician})

      conn =
        post(conn, ~p"/login", %{
          "email" => lab_technician.email,
          "password" => valid_user_password()
        })

      assert redirected_to(conn) == ~p"/lab?tour=1"
    end

    test "redirects combined pharmacy/lab staff to /pharmacy", %{conn: conn} do
      pharma_lab = staff_fixture(%{role: :pharma_lab})

      conn =
        post(conn, ~p"/login", %{
          "email" => pharma_lab.email,
          "password" => valid_user_password()
        })

      assert redirected_to(conn) == ~p"/pharmacy?tour=1"
    end

    test "redirects combined pharmacy/lab staff to /lab when their current site is lab-only", %{
      conn: conn
    } do
      org = organization_fixture()
      lab_site = site_fixture(%{organization_id: org.id, activities: [:laboratory]})

      pharma_lab =
        staff_fixture(%{organization_id: org.id, role: :pharma_lab, site_id: lab_site.id})

      conn =
        post(conn, ~p"/login", %{
          "email" => pharma_lab.email,
          "password" => valid_user_password()
        })

      assert redirected_to(conn) == ~p"/lab?tour=1"
    end

    test "redirects combined pharmacy/lab staff to /pharmacy when their current site is a combined pharmacy+lab site",
         %{conn: conn} do
      org = organization_fixture()

      combined_site =
        site_fixture(%{organization_id: org.id, activities: [:pharmacy, :laboratory]})

      pharma_lab =
        staff_fixture(%{organization_id: org.id, role: :pharma_lab, site_id: combined_site.id})

      conn =
        post(conn, ~p"/login", %{
          "email" => pharma_lab.email,
          "password" => valid_user_password()
        })

      assert redirected_to(conn) == ~p"/pharmacy?tour=1"
    end

    test "redirects combined pharmacy/lab staff to /pharmacy when their current site is pharmacy-only",
         %{conn: conn} do
      org = organization_fixture()
      pharmacy_site = site_fixture(%{organization_id: org.id, activities: [:pharmacy]})

      pharma_lab =
        staff_fixture(%{organization_id: org.id, role: :pharma_lab, site_id: pharmacy_site.id})

      conn =
        post(conn, ~p"/login", %{
          "email" => pharma_lab.email,
          "password" => valid_user_password()
        })

      assert redirected_to(conn) == ~p"/pharmacy?tour=1"
    end

    test "does not automatically replay the tour on a returning staff login", %{conn: conn} do
      pharmacist = staff_fixture(%{role: :pharmacist})
      {:ok, pharmacist} = ThamaniDawa.Accounts.update_user_last_logged_in(pharmacist)

      conn =
        post(conn, ~p"/login", %{
          "email" => pharmacist.email,
          "password" => valid_user_password()
        })

      assert redirected_to(conn) == ~p"/pharmacy"
    end

    test "shows an error and does not log in with an invalid password", %{conn: conn} do
      admin = user_fixture()

      conn = post(conn, ~p"/login", %{"email" => admin.email, "password" => "wrong password"})

      assert html_response(conn, 200) =~ "Invalid email or password"
    end

    test "shows the same generic error and does not log in a deactivated user", %{conn: conn} do
      admin = user_fixture()
      {:ok, deactivated} = admin |> change(is_active: false) |> Repo.update()

      conn =
        post(conn, ~p"/login", %{
          "email" => deactivated.email,
          "password" => valid_user_password()
        })

      assert html_response(conn, 200) =~ "Invalid email or password"
    end
  end

  # Runs a test on the email and password path, which only exists while GS1
  # Kenya sign-in is switched off.
  defp without_gs1_sso(_context) do
    config = Application.get_env(:thamani_dawa, ThamaniDawa.Gs1Sso)
    Application.put_env(:thamani_dawa, ThamaniDawa.Gs1Sso, Keyword.put(config, :enabled, false))
    on_exit(fn -> Application.put_env(:thamani_dawa, ThamaniDawa.Gs1Sso, config) end)
    :ok
  end
end
