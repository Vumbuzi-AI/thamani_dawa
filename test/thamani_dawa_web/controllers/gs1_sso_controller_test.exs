defmodule ThamaniDawaWeb.Gs1SsoControllerTest do
  use ThamaniDawaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ThamaniDawa.AccountsFixtures

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Repo

  @site_gln "0614141000784"

  defp stub_gs1(attrs \\ %{}, key \\ "issued-key-1234") do
    test_pid = self()

    organization =
      Map.merge(
        %{"id" => "member-1", "name" => "Afya GS1 Ltd", "can_manage_api" => true},
        attrs[:organization] || %{}
      )

    userinfo =
      Map.merge(
        %{
          "sub" => "gs1-42",
          "email" => "jane@gs1.example",
          "email_verified" => true,
          "name" => "Jane Admin",
          "given_name" => "Jane",
          "family_name" => "Admin",
          "organization" => organization
        },
        Map.drop(attrs, [:organization])
      )

    Req.Test.stub(ThamaniDawa.Gs1Sso, fn conn ->
      case conn.request_path do
        "/oauth/token" ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_pid, {:token_form, URI.decode_query(body)})
          Req.Test.json(conn, %{"access_token" => "token"})

        "/oauth/userinfo" ->
          Req.Test.json(conn, userinfo)

        "/oauth/api-key" when is_nil(key) ->
          conn |> Plug.Conn.put_status(503) |> Req.Test.json(%{"error" => "unavailable"})

        "/oauth/api-key" ->
          Req.Test.json(conn, %{"api_key" => key, "organization_id" => organization["id"]})
      end
    end)
  end

  defp sign_in(conn, query \\ "") do
    conn = get(conn, "/auth/gs1" <> query)
    get(conn, ~p"/auth/gs1/callback?code=one-time&state=#{get_session(conn, "gs1_sso_state")}")
  end

  defp error(conn), do: Phoenix.Flash.get(conn.assigns.flash, :error)
  defp organization(user), do: Repo.get!(Organization, user.organization_id)

  describe "starting and returning" do
    test "sends the person to GS1 with PKCE and swaps the code with the matching verifier",
         %{conn: conn} do
      stub_gs1()
      conn = get(conn, ~p"/auth/gs1")
      query = conn |> redirected_to() |> URI.parse() |> Map.get(:query) |> URI.decode_query()

      assert query["scope"] == "openid email profile organization api_key"
      assert query["prompt"] == "login"
      assert query["state"] == get_session(conn, "gs1_sso_state")

      get(conn, ~p"/auth/gs1/callback?code=one-time&state=#{query["state"]}")
      assert_received {:token_form, form}

      assert query["code_challenge"] ==
               :sha256
               |> :crypto.hash(form["code_verifier"])
               |> Base.url_encode64(padding: false)
    end

    test "rejects a wrong state without contacting GS1", %{conn: conn} do
      stub_gs1()
      conn = conn |> get(~p"/auth/gs1") |> get(~p"/auth/gs1/callback?code=x&state=wrong")

      assert redirected_to(conn) == ~p"/login"
      assert error(conn) =~ "expired"
      refute_received {:token_form, _}
    end

    test "explains a cancelled sign-in", %{conn: conn} do
      conn = get(conn, ~p"/auth/gs1")
      state = get_session(conn, "gs1_sso_state")
      conn = get(conn, ~p"/auth/gs1/callback?error=access_denied&state=#{state}")
      assert error(conn) =~ "cancelled"
    end
  end

  describe "registering" do
    test "needs no API key or password and signs the new admin in", %{conn: conn} do
      stub_gs1()
      conn = sign_in(conn)
      assert redirected_to(conn) == ~p"/signup"
      # The session cookie is readable in the browser, so the key must not be.
      refute inspect(get_session(conn)) =~ "issued-key"

      {:ok, view, _html} = live(conn, ~p"/signup")
      render_async(view, 5_000)
      assert has_element?(view, "#gs1-identity", "Afya GS1 Ltd")

      view
      |> form("#organization-setup-form", organization: %{operating_models: ["pharmacy"]})
      |> render_submit()

      refute has_element?(view, "#gs1-key-form")
      view |> form("#site-setup-form", site: %{gln: @site_gln}) |> render_submit()

      assert has_element?(view, "#user_gs1_email[readonly][value='jane@gs1.example']")
      refute has_element?(view, "input[type=password]")

      view
      |> form("#signup-form",
        user: %{first_name: "Jane", last_name: "Admin", accepted_legal_terms: "true"}
      )
      |> render_submit()

      assert has_element?(
               view,
               "#signup-form[phx-trigger-action][action='/auth/gs1/complete']"
             )

      user = Repo.get_by!(User, gs1_sso_sub: "gs1-42")
      assert user.email == "jane@gs1.example"
      assert user.confirmed_at
      assert :admin in user.roles
      refute user.hashed_password

      organization = organization(user)
      assert organization.name == "Afya GS1 Ltd"
      assert organization.gs1_member_id == "member-1"
      assert Organizations.gs1_api_key(organization) == "issued-key-1234"

      conn = post(conn, ~p"/auth/gs1/complete", %{"start_tour" => "true"})
      assert get_session(conn, :user_token)
      refute get_session(conn, "gs1_sso_pending")
    end

    for {sector, model, activity} <- [
          {"Healthcare Manufacturer", :manufacturer, :manufacturing},
          {"Healthcare Distributor", :distributor, :distribution}
        ] do
      @sector sector
      @model model
      @activity activity
      test "automatically creates the #{@model} site from GS1 without asking for type", %{
        conn: conn
      } do
        ThamaniDawa.GS1.MemberApiStub.put_glns([
          %{
            "gln" => @site_gln,
            "description" => "GS1 Main Site",
            "address" => "Nairobi",
            "status" => "active"
          }
        ])

        stub_gs1(%{organization: %{"sector" => @sector}})
        conn = sign_in(conn)
        {:ok, view, _html} = live(conn, ~p"/signup")
        render_async(view, 5_000)
        refute has_element?(view, "#organization-setup-form")
        refute has_element?(view, "#site-setup-form")
        assert has_element?(view, "#signup-form")

        view
        |> form("#signup-form",
          user: %{first_name: "Jane", last_name: "Admin", accepted_legal_terms: "true"}
        )
        |> render_submit()

        user = Repo.get_by!(User, gs1_sso_sub: "gs1-42")
        org = organization(user)
        assert org.operating_models == [@model]
        assert [%{gln: @site_gln, activities: [@activity]}] = ThamaniDawa.Sites.list_sites(org.id)
      end
    end

    test "complete does nothing without a GS1 identity", %{conn: conn} do
      conn = post(conn, ~p"/auth/gs1/complete", %{})
      assert redirected_to(conn) == ~p"/login"
      refute get_session(conn, :user_token)
    end

    test "joins a company that is already here as staff", %{conn: conn} do
      user = user_fixture()
      user |> organization() |> Ecto.Changeset.change(gs1_member_id: "member-1") |> Repo.update!()
      stub_gs1()

      conn = sign_in(conn)
      assert get_session(conn, :user_token)
      joined = Accounts.get_user_by_gs1_sub("gs1-42")
      assert joined.organization_id == user.organization_id
      assert joined.email == "jane@gs1.example"
      refute :admin in joined.roles
    end

    test "is refused for someone who can't manage the GS1 account", %{conn: conn} do
      stub_gs1(%{organization: %{"can_manage_api" => false}})
      assert conn |> sign_in() |> error() =~ "manages your company's GS1 Kenya account"
    end

    test "stops when GS1 issues no key", %{conn: conn} do
      stub_gs1(%{}, nil)
      conn = sign_in(conn)
      assert redirected_to(conn) == ~p"/login"
      assert error(conn) =~ "couldn't connect"
    end
  end

  describe "existing accounts" do
    test "GS1 sign-in resumes OAuth consent and clears the return cookie", %{conn: conn} do
      conn = %{conn | secret_key_base: @endpoint.config(:secret_key_base)}
      user = user_fixture()
      stub_gs1(%{"email" => user.email})
      cookie = ThamaniDawaWeb.OAuthController.return_cookie()
      return_path = "/oauth/authorize?client_id=test-client"

      conn =
        conn
        |> put_resp_cookie(cookie, return_path, sign: true)
        |> recycle()
        |> sign_in()

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == return_path
      assert conn.resp_cookies[cookie].max_age == 0
    end

    test "a verified email match links the account and signs in", %{conn: conn} do
      user = user_fixture()
      stub_gs1(%{"email" => user.email})

      conn = sign_in(conn)
      assert get_session(conn, :user_token)
      assert Accounts.get_user_by_gs1_sub("gs1-42").id == user.id
    end

    test "an unverified email match still links the account", %{conn: conn} do
      user = user_fixture()
      stub_gs1(%{"email" => user.email, "email_verified" => false})

      conn = sign_in(conn)
      assert get_session(conn, :user_token)
      assert Accounts.get_user_by_gs1_sub("gs1-42").id == user.id
    end

    test "a linked admin signs in and the key is refreshed", %{conn: conn} do
      user = user_fixture()
      {:ok, user} = Accounts.link_gs1_identity(user, %{sub: "gs1-42"})

      user
      |> organization()
      |> Organization.gs1_connection_changeset("member-1", "old-key")
      |> Repo.update!()

      stub_gs1()
      assert conn |> sign_in() |> get_session(:user_token)
      assert Organizations.gs1_api_key(organization(user)) == "issued-key-1234"
    end

    test "signing in leaves a pasted key alone, and works when GS1 issues none", %{conn: conn} do
      user = user_fixture()
      {:ok, user} = Accounts.link_gs1_identity(user, %{sub: "gs1-42"})
      {:ok, _} = Organizations.set_gs1_api_key(organization(user), "pasted-key")

      stub_gs1()
      assert conn |> sign_in() |> get_session(:user_token)
      assert Organizations.gs1_api_key(organization(user)) == "pasted-key"

      stub_gs1(%{}, nil)
      assert build_conn() |> sign_in() |> get_session(:user_token)
    end

    test "an inactive user can't sign in", %{conn: conn} do
      user = user_fixture()
      user |> Ecto.Changeset.change(gs1_sso_sub: "gs1-42", is_active: false) |> Repo.update!()
      stub_gs1()

      conn = sign_in(conn)
      refute get_session(conn, :user_token)
      assert error(conn) =~ "inactive"
    end
  end

  describe "connecting from settings" do
    test "replaces the pasted key and hides the key buttons", %{conn: conn} do
      user = user_fixture()
      {:ok, _} = Organizations.set_gs1_api_key(organization(user), "pasted-key")
      conn = log_in_user(conn, user)

      {:ok, view, _html} = live(conn, ~p"/org/settings?tab=integrations")
      assert has_element?(view, "#connect-gs1", "Connect with GS1 Kenya")
      assert has_element?(view, "#edit-gs1-key")

      stub_gs1()
      done = sign_in(conn, "?connect=1")
      assert redirected_to(done) == ~p"/org/settings?tab=integrations"
      assert Organizations.gs1_api_key(organization(user)) == "issued-key-1234"

      {:ok, view, _html} = live(done, ~p"/org/settings?tab=integrations")
      assert has_element?(view, "#connect-gs1", "Reconnect")
      refute has_element?(view, "#edit-gs1-key")
      refute has_element?(view, "#clear-gs1-key")
    end

    test "won't take a member that belongs to another organization", %{conn: conn} do
      owner = user_fixture()

      owner
      |> organization()
      |> Ecto.Changeset.change(gs1_member_id: "member-1")
      |> Repo.update!()

      user = user_fixture()
      stub_gs1()

      conn = conn |> log_in_user(user) |> sign_in("?connect=1")
      assert error(conn) =~ "another organization"
      refute organization(user).gs1_member_id
      refute Accounts.get_user_by_gs1_sub("gs1-42")
    end
  end
end
