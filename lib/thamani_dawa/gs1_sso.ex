defmodule ThamaniDawa.Gs1Sso do
  @moduledoc """
  "Continue with GS1 Kenya": signs people in with their GS1 Kenya account and
  fetches their company's GS1 API key, so nobody has to paste one.

  OAuth authorization code flow with PKCE. Every call carrying a secret, code
  or token is server to server; none of them reach the browser.
  """

  alias ThamaniDawaWeb.Endpoint

  require Logger

  @scopes "openid email profile organization api_key"
  @pending_salt "gs1 sso pending identity"
  @pending_max_age 60 * 60

  @type identity :: %{
          sub: String.t(),
          email: String.t(),
          email_verified: boolean(),
          name: String.t(),
          given_name: String.t(),
          family_name: String.t(),
          member_id: String.t() | nil,
          company: String.t() | nil,
          sector: String.t() | nil,
          can_manage_api: boolean(),
          api_key: String.t() | nil
        }

  @doc "Whether GS1 sign-in is set up here. The buttons are hidden when it isn't."
  def enabled? do
    config = config()

    config[:enabled] != false and
      Enum.all?([:issuer, :client_id, :client_secret, :redirect_uri], fn key ->
        is_binary(config[key]) and config[key] != ""
      end)
  end

  def authorization_url(state, verifier) do
    config = config()
    challenge = :sha256 |> :crypto.hash(verifier) |> Base.url_encode64(padding: false)

    query =
      URI.encode_query(%{
        "response_type" => "code",
        "client_id" => config[:client_id],
        "redirect_uri" => config[:redirect_uri],
        "scope" => @scopes,
        "state" => state,
        "code_challenge" => challenge,
        "code_challenge_method" => "S256",
        # Always ask for the GS1 password: a GS1 Kenya session in the same
        # browser must not sign anyone into Thamani Dawa.
        "prompt" => "login"
      })

    url("/oauth/authorize") <> "?" <> query
  end

  @doc "Swaps the callback's one-time code for the person's GS1 identity and API key."
  @spec fetch_identity(String.t(), String.t()) :: {:ok, identity()} | {:error, atom()}
  def fetch_identity(code, verifier) do
    with {:ok, token} <- exchange_code(code, verifier),
         {:ok, identity} <- fetch_userinfo(token) do
      fetch_api_key(identity, token)
    end
  end

  defp exchange_code(code, verifier) do
    config = config()

    form = [
      grant_type: "authorization_code",
      code: code,
      redirect_uri: config[:redirect_uri],
      client_id: config[:client_id],
      client_secret: config[:client_secret],
      code_verifier: verifier
    ]

    case Req.post(request(), url: url("/oauth/token"), form: form) do
      {:ok, %{status: 200, body: %{"access_token" => token}}} when is_binary(token) ->
        {:ok, token}

      _ ->
        {:error, :token_exchange_failed}
    end
  end

  defp fetch_userinfo(token) do
    case Req.get(request(), url: url("/oauth/userinfo"), auth: {:bearer, token}) do
      {:ok, %{status: 200, body: %{"sub" => sub, "email" => email} = body}}
      when is_binary(sub) and sub != "" and is_binary(email) and email != "" ->
        organization = body["organization"] || %{}

        Logger.info(
          "GS1 SSO user info received",
          gs1_sub: sub,
          email_verified: body["email_verified"] == true,
          organization_id_present: present?(organization["id"]),
          organization_name_present: present?(organization["name"]),
          can_manage_api: organization["can_manage_api"] == true
        )

        {:ok,
         %{
           sub: sub,
           email: email |> String.trim() |> String.downcase(),
           email_verified: body["email_verified"] == true,
           name: body["name"] || "",
           given_name: body["given_name"] || "",
           family_name: body["family_name"] || "",
           member_id: organization["id"],
           company: organization["name"],
           sector: organization["sector"],
           can_manage_api: organization["can_manage_api"] == true,
           api_key: nil
         }}

      {:ok, %{status: status}} ->
        Logger.warning("GS1 SSO user info request failed", status: status)
        {:error, :userinfo_failed}

      {:error, reason} ->
        Logger.warning("GS1 SSO user info request failed", reason: inspect(reason))
        {:error, :userinfo_failed}
    end
  end

  # A team member without API rights at GS1 can still sign in.
  defp fetch_api_key(%{can_manage_api: false} = identity, _token), do: {:ok, identity}

  defp fetch_api_key(%{member_id: member_id} = identity, token) do
    case Req.post(request(), url: url("/oauth/api-key"), auth: {:bearer, token}) do
      {:ok, %{status: 200, body: %{"api_key" => key, "organization_id" => ^member_id}}}
      when is_binary(key) and key != "" ->
        Logger.info("GS1 SSO API key received", organization_id: member_id)
        {:ok, %{identity | api_key: key}}

      {:ok, %{status: 200, body: body}} ->
        Logger.warning(
          "GS1 SSO API key response did not match the organization",
          expected_organization_id: member_id,
          returned_organization_id: api_key_organization_id(body),
          api_key_present: api_key_present?(body)
        )

        {:ok, identity}

      {:ok, %{status: status}} ->
        Logger.warning("GS1 SSO API key request failed",
          organization_id: member_id,
          status: status
        )

        {:ok, identity}

      {:error, reason} ->
        Logger.warning("GS1 SSO API key request failed",
          organization_id: member_id,
          reason: inspect(reason)
        )

        {:ok, identity}
    end
  end

  defp present?(value), do: is_binary(value) and value != ""

  defp api_key_organization_id(body) when is_map(body), do: body["organization_id"]
  defp api_key_organization_id(_body), do: nil

  defp api_key_present?(body) when is_map(body), do: present?(body["api_key"])
  defp api_key_present?(_body), do: false

  ## Between GS1 Kenya and the end of signup

  @doc """
  Encrypts an identity for the session cookie, which is only signed and would
  otherwise show the browser the API key. Good for an hour.
  """
  def seal(identity), do: Phoenix.Token.encrypt(Endpoint, @pending_salt, identity)

  @doc "The identity sealed in `value`, or nil when there is none or it expired."
  def open(value) when is_binary(value) do
    case Phoenix.Token.decrypt(Endpoint, @pending_salt, value, max_age: @pending_max_age) do
      {:ok, identity} -> identity
      _ -> nil
    end
  end

  def open(_), do: nil

  defp url(path), do: String.trim_trailing(config()[:issuer], "/") <> path

  defp request do
    [receive_timeout: 10_000, retry: false, redirect: false]
    |> Keyword.merge(Keyword.take(config(), [:plug]))
    |> Req.new()
  end

  defp config, do: Application.get_env(:thamani_dawa, __MODULE__, [])
end
