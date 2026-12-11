defmodule ThamaniDawaWeb.OAuthController do
  @moduledoc """
  The OAuth 2.1 endpoints on the app host: dynamic client registration, the
  consent page (behind the normal app login) and the token endpoint. The logic
  lives in `ThamaniDawa.OAuth`.
  """
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.OAuth
  alias ThamaniDawaWeb.OAuthURLs

  @return_cookie "td_oauth_return"

  def return_cookie, do: @return_cookie

  # --- registration --------------------------------------------------------------

  def register(conn, params) do
    case OAuth.register_client(Map.drop(params, ["_format"])) do
      {:ok, body} ->
        conn |> no_store() |> put_status(201) |> json(body)

      {:error, code, description} ->
        conn
        |> no_store()
        |> put_status(400)
        |> json(%{error: code, error_description: description})
    end
  end

  # --- token ---------------------------------------------------------------------

  def token(conn, params) do
    case OAuth.token(params, OAuthURLs.resources()) do
      {:ok, body} ->
        conn |> no_store() |> json(body)

      {:error, code, description} ->
        status = if code == "invalid_client", do: 401, else: 400

        conn
        |> no_store()
        |> put_status(status)
        |> json(%{error: code, error_description: description})
    end
  end

  # --- authorize -----------------------------------------------------------------

  def authorize(conn, params) do
    case OAuth.validate_authorization(params, OAuthURLs.resources()) do
      {:error, :no_redirect, message} ->
        conn |> put_status(400) |> render(:error, message: message)

      {:error, code, description} ->
        redirect_back(conn, params["redirect_uri"], %{
          "error" => code,
          "error_description" => description,
          "state" => params["state"]
        })

      {:ok, request} ->
        consent(conn, params, request)
    end
  end

  defp consent(conn, params, request) do
    # The consent screen uses the flat docs header and styles (Bau's frames
    # 01-05), not the app's pill header.
    conn = put_root_layout(conn, html: {ThamaniDawaWeb.Layouts, :docs_root})
    conn = put_layout(conn, false)
    conn = assign(conn, :page_title, ThamaniDawaWeb.Docs.Strings.t("oauth_consent_title"))
    conn = assign(conn, :title_suffix, "Thamani Dawa")

    case conn.assigns[:current_scope] do
      %{user: %{} = user} ->
        render(conn, :consent,
          request: request,
          params:
            Map.take(
              params,
              ~w(client_id redirect_uri response_type code_challenge code_challenge_method state resource)
            ),
          integrations: OAuth.consentable_integrations(user),
          sandbox?: ThamaniDawa.Environment.sandbox?(),
          may_consent?: OAuth.may_consent?(user),
          user: user
        )

      _signed_out ->
        # Back here after the normal login.
        conn
        |> put_resp_cookie(@return_cookie, current_path(conn),
          sign: true,
          max_age: 600,
          same_site: "Lax"
        )
        |> redirect(to: ~p"/login")
    end
  end

  def decide(conn, params) do
    with {:ok, request} <- OAuth.validate_authorization(params, OAuthURLs.resources()),
         %{user: %{} = user} <- conn.assigns[:current_scope] do
      decide(conn, request, user, params["decision"], params["integration_id"])
    else
      {:error, :no_redirect, message} ->
        conn |> put_status(400) |> render(:error, message: message)

      {:error, code, description} ->
        redirect_back(conn, params["redirect_uri"], %{
          "error" => code,
          "error_description" => description,
          "state" => params["state"]
        })

      _signed_out ->
        conn |> put_status(401) |> render(:error, message: "Sign in first.")
    end
  end

  defp decide(conn, request, user, "allow", integration_id) when is_binary(integration_id) do
    case OAuth.create_code(request, user, integration_id) do
      {:ok, code} ->
        redirect_back(conn, request.redirect_uri, %{
          "code" => code,
          "state" => request.state,
          "iss" => OAuthURLs.issuer()
        })

      {:error, :forbidden} ->
        conn
        |> put_status(403)
        |> render(:error, message: "You cannot authorize that integration.")
    end
  end

  defp decide(conn, request, _user, _decision, _integration_id),
    do:
      redirect_back(conn, request.redirect_uri, %{
        "error" => "access_denied",
        "state" => request.state
      })

  defp redirect_back(conn, redirect_uri, query) do
    query = query |> Map.reject(fn {_k, v} -> is_nil(v) end) |> URI.encode_query()
    separator = if String.contains?(redirect_uri, "?"), do: "&", else: "?"
    redirect(conn, external: redirect_uri <> separator <> query)
  end

  defp no_store(conn),
    do:
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("pragma", "no-cache")
end
