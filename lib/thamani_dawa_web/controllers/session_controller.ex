defmodule ThamaniDawaWeb.SessionController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.LoginRateLimiter
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.Gs1SsoController
  alias ThamaniDawaWeb.Portals

  import Phoenix.Component, only: [to_form: 2]
  import ThamaniDawaWeb.UserAuth, only: [log_in_user: 3, log_out_user: 1]

  # The browser pipeline already applies the root document. A second root
  # layout nested a full page inside the body and loaded app.js twice, so the
  # password toggle flipped on and straight back off.
  plug :put_layout, [html: false] when action in [:new, :create]

  def new(conn, _params) do
    if Phoenix.Flash.get(conn.assigns.flash, :invite_accepted) do
      conn
      |> log_out_user()
      |> put_flash(:info, "Password set. Log in with your new account below.")
      |> render_login(%{"email" => "", "password" => ""})
    else
      if conn.assigns[:current_scope] && conn.assigns.current_scope.user do
        redirect(conn, to: login_redirect_path(conn.assigns.current_scope.user, false, false))
      else
        render_login(conn, %{"email" => "", "password" => ""})
      end
    end
  end

  def create(conn, %{"email" => email, "password" => password} = params) do
    authenticate(conn, email, password, false, remember?(params))
  end

  # Signup submits its validated LiveView form through a regular browser POST
  # so the session cookie can be established after the organization commits.
  def create(conn, %{
        "user" => %{"email" => email, "password" => password},
        "start_tour" => "true"
      }) do
    authenticate(conn, email, password, true)
  end

  def create(conn, %{"user" => %{"email" => email, "password" => password}} = params) do
    authenticate(conn, email, password, false, remember?(params))
  end

  defp authenticate(conn, email, password, start_tour?, remember? \\ false) do
    rate_keys = ["ip:" <> remote_ip(conn), "email:" <> String.downcase(String.trim(email))]

    case LoginRateLimiter.allow?(rate_keys) do
      :ok ->
        case Accounts.get_user_by_email_and_password(email, password) do
          %User{} = user ->
            if gs1_only?(user) do
              gs1_only_login(conn, email, remember?)
            else
              LoginRateLimiter.reset(rate_keys)

              first_staff_login? =
                :admin not in user.roles and :superadmin not in user.roles and
                  is_nil(user.last_logged_in_at)

              {conn, oauth_return} = take_oauth_return(conn)

              conn
              |> connect_pending_gs1(user)
              |> log_in_user(user, remember: remember?)
              |> redirect(
                to: oauth_return || login_redirect_path(user, start_tour?, first_staff_login?)
              )
            end

          nil ->
            invalid_login(conn, email, remember?)
        end

      {:error, :rate_limited} ->
        conn
        |> put_flash(:error, "Too many login attempts. Please wait before trying again.")
        |> render_login(%{
          "email" => email,
          "password" => "",
          "remember_me" => remember_value(remember?)
        })
    end
  end

  # Came from "Continue with GS1 Kenya" with an email we already know. The
  # password just proved the account is theirs, so link the two.
  defp connect_pending_gs1(conn, user) do
    with %{} = identity <- Gs1SsoController.pending_identity(conn),
         true <- identity.email == user.email |> String.trim() |> String.downcase(),
         {:ok, user} <- Accounts.link_gs1_identity(user, identity) do
      Organizations.refresh_gs1_connection(user, identity)
      put_flash(conn, :info, "Connected. You can sign in with GS1 Kenya from now on.")
    else
      _ -> conn
    end
  end

  # Administrators sign in only with GS1 Kenya, so their access follows their
  # GS1 membership. Team accounts keep email and password. Superadmins and
  # demo logins are exempt, and so is every account while GS1 sign-in is off.
  @doc false
  def gs1_only?(%User{} = user) do
    ThamaniDawa.Gs1Sso.enabled?() and :admin in user.roles and
      :superadmin not in user.roles and not Accounts.demo_login_account?(user)
  end

  defp gs1_only_login(conn, email, remember?) do
    conn
    |> put_flash(:error, "Administrators sign in with GS1 Kenya. Use the button below.")
    |> render_login(%{
      "email" => email,
      "password" => "",
      "remember_me" => remember_value(remember?)
    })
  end

  defp invalid_login(conn, email, remember?) do
    conn
    |> put_flash(
      :error,
      "Invalid email or password. Check both and try again, or reset your password."
    )
    |> render_login(%{
      "email" => email,
      "password" => "",
      "remember_me" => remember_value(remember?)
    })
  end

  defp remote_ip(conn), do: conn.remote_ip |> :inet.ntoa() |> to_string()

  def delete(conn, _params) do
    conn
    |> log_out_user()
    |> redirect(to: ~p"/")
  end

  # The portal a fresh sign-in lands in is inherited from context, not
  # chosen: the account's current site decides which panel exists there
  # and its roles decide which of the site's panels they can work. An
  # admin in org context (no current site) lands on the org dashboard.
  defp redirect_path_for(%User{} = user), do: Portals.default_path(Scope.for_user(user))

  # Set by the OAuth consent page before sending a signed-out user here. Only
  # the consent path is honoured, so this is never an open redirect.
  @doc false
  def take_oauth_return(conn) do
    cookie = ThamaniDawaWeb.OAuthController.return_cookie()
    conn = fetch_cookies(conn, signed: [cookie])

    case conn.cookies[cookie] do
      "/oauth/authorize?" <> _ = path -> {delete_resp_cookie(conn, cookie), path}
      _ -> {conn, nil}
    end
  end

  # A fresh self-signup starts the full-screen checklist and then the product
  # tour. Returning admins also resume the checklist while database-backed
  # setup tasks remain; invited staff continue to their own portal tour.
  # Demo logins skip that screen and land on their portal.
  @doc false
  def login_redirect_path(user, start_tour?, first_staff_login?) do
    if Accounts.demo_login_account?(user) do
      redirect_path_for(user)
    else
      portal_redirect_path(user, start_tour?, first_staff_login?) || redirect_path_for(user)
    end
  end

  defp portal_redirect_path(user, start_tour?, first_staff_login?) do
    cond do
      start_tour? and onboarding_pending?(user) ->
        ~p"/onboarding"

      start_tour? ->
        redirect_path_for(user) <> "?tour=1"

      onboarding_pending?(user) ->
        ~p"/onboarding"

      first_staff_login? ->
        redirect_path_for(user) <> "?tour=1"

      true ->
        nil
    end
  end

  defp onboarding_pending?(user), do: :admin in user.roles and onboarding_incomplete?(user)

  defp onboarding_incomplete?(user) do
    organization = Organizations.get_organization!(user.organization_id)
    primary_site = user.organization_id |> Sites.list_sites() |> List.first()

    organization
    |> Organizations.onboarding_checklist(primary_site)
    |> Enum.any?(&(not &1.done?))
  end

  defp render_login(conn, params) do
    render(conn, :new,
      form: to_form(params, as: nil),
      # The login page is where the app host's base URL lands, so it carries
      # the app's social card (the landing's og-landing.png).
      social_image_url: ThamaniDawaWeb.Hosts.url(:app, "/images/og/og-landing.png"),
      social_image_png?: true,
      remember: remember?(params),
      gs1_sso?: ThamaniDawa.Gs1Sso.enabled?(),
      demo_accounts: demo_accounts()
    )
  end

  defp remember?(%{"remember_me" => "true"}), do: true
  defp remember?(%{"remember_me" => values}) when is_list(values), do: "true" in values
  defp remember?(%{"remember_me" => _}), do: false
  defp remember?(_params), do: true

  defp remember_value(true), do: "true"
  defp remember_value(false), do: "false"

  defp demo_accounts do
    :thamani_dawa
    |> Application.get_env(:demo_login_accounts, [])
    |> Enum.map(fn account ->
      account
      |> Map.put(
        :form,
        to_form(%{"email" => account.email, "password" => account.password}, as: nil)
      )
      |> Map.put(:icon, demo_account_icon(account.id))
    end)
  end

  defp demo_account_icon("superadmin"), do: "hero-shield-check"
  defp demo_account_icon("admin"), do: "hero-cog-6-tooth"
  defp demo_account_icon("pharmacist"), do: "hero-clipboard-document-check"
  defp demo_account_icon("lab"), do: "hero-beaker"
  defp demo_account_icon("pharma-lab"), do: "hero-user-group"
  defp demo_account_icon("distributor"), do: "hero-cube"
  defp demo_account_icon("manufacturer"), do: "hero-cog-8-tooth"
  defp demo_account_icon("manufacturer-distributor"), do: "hero-cog-8-tooth"
  defp demo_account_icon(_), do: "hero-user"
end
