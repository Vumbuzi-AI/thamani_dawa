defmodule ThamaniDawaWeb.Gs1SsoController do
  @moduledoc "Sign in, register and connect an organization with GS1 Kenya."
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Gs1Sso
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.SessionController
  alias ThamaniDawaWeb.UserAuth

  @pending "gs1_sso_pending"
  @state "gs1_sso_state"
  @verifier "gs1_sso_verifier"
  @connect "gs1_sso_connect_user"

  @doc "The GS1 identity waiting in this session, if any."
  def pending_identity(conn), do: conn |> get_session(@pending) |> Gs1Sso.open()

  def new(conn, params) do
    if Gs1Sso.enabled?() do
      state = random_token()
      verifier = random_token()
      user = current_user(conn)

      conn
      |> put_session(@state, state)
      |> put_session(@verifier, verifier)
      |> put_session(@connect, if(params["connect"] == "1" && user, do: user.id))
      |> redirect(external: Gs1Sso.authorization_url(state, verifier))
    else
      fail(conn, "Signing in with GS1 Kenya isn't available right now.")
    end
  end

  def callback(conn, params) do
    state = get_session(conn, @state)
    verifier = get_session(conn, @verifier)
    connect_user_id = get_session(conn, @connect)

    conn =
      conn
      |> delete_session(@state)
      |> delete_session(@verifier)
      |> delete_session(@connect)
      |> delete_session(@pending)

    with true <- same_state?(state, params["state"]) and is_binary(verifier),
         code when is_binary(code) <- params["code"],
         {:ok, identity} <- Gs1Sso.fetch_identity(code, verifier) do
      if connect_user_id,
        do: connect(conn, connect_user_id, identity),
        else: sign_in(conn, identity)
    else
      false ->
        fail(conn, "That GS1 Kenya sign-in expired. Please try again.")

      nil ->
        if params["error"] == "access_denied",
          do: fail(conn, "You cancelled the GS1 Kenya sign-in."),
          else: fail(conn, "GS1 Kenya couldn't sign you in. Please try again.")

      _ ->
        fail(conn, "We couldn't reach GS1 Kenya. Please try again in a moment.")
    end
  end

  @doc "Signs in the administrator who just finished registering with GS1 Kenya."
  def complete(conn, _params) do
    with %{sub: sub} <- pending_identity(conn),
         %User{is_active: true} = user <- Accounts.get_user_by_gs1_sub(sub) do
      log_in(conn, user, true)
    else
      _ -> fail(conn, "Your account is ready. Sign in with GS1 Kenya to continue.")
    end
  end

  @doc "Drops the waiting GS1 identity so the person can register another way."
  def cancel(conn, _params) do
    conn |> delete_session(@pending) |> redirect(to: ~p"/signup")
  end

  defp sign_in(conn, identity) do
    case Accounts.get_user_by_gs1_sub(identity.sub) do
      %User{is_active: true} = user ->
        Organizations.refresh_gs1_connection(user, identity)
        log_in(conn, user, false)

      %User{} ->
        fail(conn, "This account is inactive. Ask your administrator.")

      nil ->
        first_sign_in(conn, identity, Accounts.get_user_by_email(identity.email))
    end
  end

  # GS1 Kenya has verified this email, so it opens the account that has it.
  defp first_sign_in(conn, identity, %User{} = user) when identity.email_verified do
    cond do
      not user.is_active ->
        fail(conn, "This account is inactive. Ask your administrator.")

      true ->
        case Accounts.link_gs1_identity(user, identity) do
          {:ok, user} ->
            Organizations.refresh_gs1_connection(user, identity)
            log_in(conn, user, false)

          {:error, _} ->
            fail(conn, "That GS1 Kenya sign-in belongs to another Thamani Dawa account.")
        end
    end
  end

  # Unverified email: its owner proves it with the password once, in
  # SessionController.
  defp first_sign_in(conn, identity, %User{hashed_password: password})
       when is_binary(password) do
    conn
    |> put_session(@pending, Gs1Sso.seal(identity))
    |> put_flash(
      :info,
      "You already have a Thamani Dawa account for #{identity.email}. Log in with your password once to connect it to GS1 Kenya."
    )
    |> redirect(to: ~p"/login")
  end

  defp first_sign_in(conn, _identity, %User{}) do
    fail(conn, "You have an invitation waiting. Open the link in your invitation email first.")
  end

  defp first_sign_in(conn, identity, nil) do
    organization = Organizations.get_gs1_member_organization(identity.member_id)

    cond do
      organization && identity.email_verified ->
        join_organization(conn, organization, identity)

      organization ->
        fail(
          conn,
          "#{identity.company || "Your company"} is already on Thamani Dawa. Ask your administrator to invite you."
        )

      not identity.can_manage_api ->
        fail(
          conn,
          "Only someone who manages your company's GS1 Kenya account can register it. Ask them to register, then invite you."
        )

      is_nil(identity.api_key) ->
        fail(conn, "We couldn't connect to your company's GS1 account. Please try again.")

      true ->
        conn
        |> put_session(@pending, Gs1Sso.seal(identity))
        |> redirect(to: ~p"/signup")
    end
  end

  defp join_organization(conn, organization, identity) do
    case Accounts.register_gs1_member(organization.id, organization.operating_models, identity) do
      {:ok, user} -> log_in(conn, user, true)
      {:error, _} -> fail(conn, "We couldn't create your account. Please try again.")
    end
  end

  # An administrator pressed "Connect with GS1 Kenya" in settings.
  defp connect(conn, user_id, identity) do
    user = current_user(conn)

    result =
      if user && user.id == user_id,
        do: Organizations.connect_gs1(user, identity),
        else: {:error, :signed_out}

    case result do
      {:ok, organization} ->
        # Best effort: the settings page has its own sync button.
        Organizations.sync_gs1_prefixes(organization)

        conn
        |> put_flash(:info, "Your organization is connected to GS1 Kenya.")
        |> redirect(to: ~p"/org/settings?tab=integrations")

      {:error, reason} ->
        conn
        |> put_flash(:error, connect_error(reason))
        |> redirect(to: ~p"/org/settings?tab=integrations")
    end
  end

  defp connect_error(:member_taken),
    do: "That GS1 Kenya account is already connected to another organization."

  defp connect_error(:different_member),
    do: "This organization is connected to a different GS1 Kenya member."

  defp connect_error(:no_api_key),
    do: "That GS1 Kenya account can't manage your company's API access."

  defp connect_error(:identity_taken),
    do: "That GS1 Kenya sign-in belongs to another Thamani Dawa account."

  defp connect_error(_), do: "We couldn't connect to GS1 Kenya. Please try again."

  defp log_in(conn, user, start_tour?) do
    conn
    |> UserAuth.log_in_user(user)
    |> redirect(to: SessionController.login_redirect_path(user, start_tour?, false))
  end

  defp current_user(conn) do
    scope = conn.assigns[:current_scope]
    scope && scope.user
  end

  defp same_state?(expected, given) when is_binary(expected) and is_binary(given),
    do: Plug.Crypto.secure_compare(expected, given)

  defp same_state?(_, _), do: false

  defp fail(conn, message), do: conn |> put_flash(:error, message) |> redirect(to: ~p"/login")

  defp random_token, do: 48 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
end
