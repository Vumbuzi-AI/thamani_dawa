defmodule ThamaniDawa.OAuth do
  @moduledoc """
  OAuth 2.1 for the API MCP server: public clients registered dynamically
  (RFC 7591) or named by a Client ID Metadata Document URL
  (`ThamaniDawa.OAuth.MetadataDocument`), the authorization code grant with PKCE (S256 only), short-lived
  access tokens bound to one resource (the MCP URL), and rotating refresh tokens
  with reuse detection.

  A token acts as one partner integration, chosen on the consent page by a signed-in admin of its organization (any
  member in a sandbox). Its grants are the integration's grants at
  consent, intersected with the integration's current grants on every use, so
  narrowing an integration narrows its tokens. Codes and tokens are random and
  stored only as SHA-256 hashes.
  """

  import Ecto.Query

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Environment
  alias ThamaniDawa.OAuth.{AuthorizationCode, Client, MetadataDocument, Token}
  alias ThamaniDawa.Partners.Integration
  alias ThamaniDawa.Repo

  @defaults [code_ttl: 60, access_ttl: 600, refresh_ttl: 30 * 24 * 3600]
  @max_redirect_uris 10
  @max_uri 2_000

  def setting(key),
    do:
      Keyword.fetch!(
        Keyword.merge(@defaults, Application.get_env(:thamani_dawa, __MODULE__, [])),
        key
      )

  # --- registration (RFC 7591) -------------------------------------------------

  @doc """
  Registers a public client. Redirect URIs must be https, or http on a loopback
  host for CLIs and desktop apps. Returns the RFC 7591 response body.
  """
  def register_client(params) when is_map(params) do
    with :ok <- check_client_metadata(params) do
      client =
        Repo.insert!(%Client{
          client_id: "tdc_" <> random(18),
          client_name: params["client_name"],
          redirect_uris: params["redirect_uris"]
        })

      {:ok,
       Map.reject(
         %{
           "client_id" => client.client_id,
           "client_id_issued_at" => DateTime.to_unix(client.inserted_at),
           "client_name" => client.client_name,
           "redirect_uris" => client.redirect_uris,
           "grant_types" => ["authorization_code", "refresh_token"],
           "response_types" => ["code"],
           "token_endpoint_auth_method" => "none"
         },
         fn {_k, v} -> is_nil(v) end
       )}
    end
  end

  def register_client(_params),
    do: {:error, "invalid_client_metadata", "Send a JSON object."}

  defp check_client_metadata(params) do
    with :ok <- check_redirect_uris(params["redirect_uris"]),
         :ok <-
           check(
             is_nil(params["client_name"]) or
               (is_binary(params["client_name"]) and byte_size(params["client_name"]) <= 200),
             "invalid_client_metadata",
             "client_name must be a string of at most 200 bytes."
           ) do
      grant_types = params["grant_types"] || []

      check(
        is_list(grant_types) and
          Enum.all?(grant_types, &(&1 in ["authorization_code", "refresh_token"])),
        "invalid_client_metadata",
        "Only authorization_code and refresh_token are supported."
      )
    end
  end

  defp check_redirect_uris(uris)
       when is_list(uris) and uris != [] and length(uris) <= @max_redirect_uris,
       do:
         check(
           Enum.all?(uris, &valid_redirect_uri?/1),
           "invalid_redirect_uri",
           "Each redirect URI must be https, or http on localhost, 127.0.0.1 or [::1], with no fragment."
         )

  defp check_redirect_uris(_uris),
    do:
      {:error, "invalid_redirect_uri", "redirect_uris must list 1 to #{@max_redirect_uris} URIs."}

  @doc false
  def valid_redirect_uri?(uri) when is_binary(uri) and byte_size(uri) <= @max_uri do
    case URI.parse(uri) do
      %URI{fragment: nil, scheme: "https", host: host} when is_binary(host) and host != "" -> true
      %URI{fragment: nil, scheme: "http", host: host} -> host in ["localhost", "127.0.0.1", "::1"]
      _ -> false
    end
  end

  def valid_redirect_uri?(_uri), do: false

  def get_client(client_id) when is_binary(client_id),
    do: Repo.get_by(Client, client_id: client_id)

  def get_client(_client_id), do: nil

  # --- authorization -----------------------------------------------------------

  @doc """
  Validates an authorization request. Errors that make the redirect unsafe
  (unknown client, unregistered redirect URI) are `{:error, :no_redirect,
  message}` and must be shown to the user, never redirected.
  """
  def validate_authorization(params, [default_resource | _] = resources) do
    with {:ok, client} <- authorization_client(params["client_id"]),
         true <-
           params["redirect_uri"] in client.redirect_uris ||
             {:error, :no_redirect, "redirect_uri is not registered for this client."},
         :ok <-
           check(
             params["response_type"] == "code",
             "unsupported_response_type",
             "response_type must be code."
           ),
         :ok <-
           check(
             is_binary(params["code_challenge"]) and
               Regex.match?(~r/\A[A-Za-z0-9_-]{43}\z/, params["code_challenge"]),
             "invalid_request",
             "code_challenge is required (S256, base64url of 32 bytes)."
           ),
         :ok <-
           check(
             params["code_challenge_method"] == "S256",
             "invalid_request",
             "code_challenge_method must be S256."
           ),
         :ok <-
           check(
             params["resource"] in [nil | resources],
             "invalid_target",
             "resource must be one of: #{Enum.join(resources, ", ")}."
           ) do
      {:ok,
       %{
         client: client,
         redirect_uri: params["redirect_uri"],
         code_challenge: params["code_challenge"],
         state: params["state"],
         resource: params["resource"] || default_resource
       }}
    end
  end

  # A registered client, or a Client ID Metadata Document URL. A document is
  # fetched when the stored copy is missing or older than MetadataDocument.ttl/0,
  # and a failed fetch is an error even if a stale copy exists (fail closed).
  defp authorization_client(client_id) do
    if MetadataDocument.url?(client_id) do
      case get_client(client_id) do
        %Client{} = client ->
          if fresh_document?(client), do: {:ok, client}, else: fetch_document_client(client_id)

        nil ->
          fetch_document_client(client_id)
      end
    else
      case get_client(client_id) do
        %Client{} = client -> {:ok, client}
        nil -> {:error, :no_redirect, "Unknown client_id."}
      end
    end
  end

  defp fresh_document?(%Client{updated_at: updated_at}),
    do: DateTime.diff(DateTime.utc_now(), updated_at) < MetadataDocument.ttl()

  defp fetch_document_client(url) do
    case MetadataDocument.fetch(url) do
      {:ok, %{client_name: name, redirect_uris: uris}} ->
        now = DateTime.utc_now(:second)

        client =
          Repo.insert!(
            %Client{
              client_id: url,
              client_name: name,
              redirect_uris: uris,
              inserted_at: now,
              updated_at: now
            },
            on_conflict: [set: [client_name: name, redirect_uris: uris, updated_at: now]],
            conflict_target: :client_id,
            returning: true
          )

        {:ok, client}

      {:error, reason} ->
        {:error, :no_redirect, reason}
    end
  end

  defp check(true, _code, _message), do: :ok
  defp check(_false, code, message), do: {:error, code, message}

  @doc """
  The integrations this user may authorize: active ones in their organization.
  In production only organization admins may approve an agent; in a sandbox any
  member may.
  """
  def consentable_integrations(%User{} = user) do
    if may_consent?(user) do
      Repo.all(
        from i in Integration,
          where: i.organization_id == ^user.organization_id and i.active == true,
          order_by: [i.role, i.namespace]
      )
    else
      []
    end
  end

  @doc "True when this user may approve an agent here: an admin, or anyone in a sandbox."
  def may_consent?(%User{} = user), do: :admin in user.roles or Environment.sandbox?()

  @doc "Records consent and returns a one-time code for the client's redirect."
  def create_code(request, %User{} = user, integration_id) do
    case Enum.find(consentable_integrations(user), &(&1.id == integration_id)) do
      nil ->
        {:error, :forbidden}

      integration ->
        code = random(32)

        Repo.insert!(%AuthorizationCode{
          code_hash: hash(code),
          client_id: request.client.id,
          user_id: user.id,
          integration_id: integration.id,
          redirect_uri: request.redirect_uri,
          code_challenge: request.code_challenge,
          resource: request.resource,
          grants: integration.grants,
          expires_at: in_seconds(setting(:code_ttl))
        })

        {:ok, code}
    end
  end

  # --- token endpoint ----------------------------------------------------------

  @doc """
  Runs the token endpoint for `authorization_code` and `refresh_token`.
  Returns the token response body, or `{:error, oauth_error, description}`.
  """
  def token(%{"grant_type" => "authorization_code"} = params, resources) do
    now = DateTime.utc_now(:second)

    with %Client{} = client <-
           get_client(params["client_id"]) || {:error, "invalid_client", "Unknown client_id."},
         %AuthorizationCode{} = code <-
           find_code(params["code"]) || invalid_grant("Unknown code."),
         :ok <- not_reused(code),
         :ok <-
           if(code.client_id == client.id,
             do: :ok,
             else: invalid_grant("The code belongs to another client.")
           ),
         :ok <-
           if(DateTime.compare(code.expires_at, now) == :gt,
             do: :ok,
             else: invalid_grant("The code has expired.")
           ),
         :ok <-
           if(params["redirect_uri"] == code.redirect_uri,
             do: :ok,
             else: invalid_grant("redirect_uri does not match the authorization request.")
           ),
         :ok <- verify_pkce(params["code_verifier"], code.code_challenge),
         :ok <- check_resource(params["resource"], code.resource, resources) do
      family = Ecto.UUID.generate()

      case Repo.update_all(
             from(c in AuthorizationCode, where: c.id == ^code.id and is_nil(c.used_at)),
             set: [used_at: now, family_id: family]
           ) do
        {1, _} -> {:ok, issue_pair(code, family)}
        {0, _} -> invalid_grant("The code was already used.")
      end
    else
      {:error, _code, _message} = error -> error
      _other -> invalid_grant("Invalid code.")
    end
  end

  def token(%{"grant_type" => "refresh_token"} = params, resources) do
    now = DateTime.utc_now(:second)

    with %Client{} = client <-
           get_client(params["client_id"]) || {:error, "invalid_client", "Unknown client_id."},
         %Token{kind: :refresh} = token <-
           find_token(params["refresh_token"]) || invalid_grant("Unknown refresh token."),
         :ok <-
           if(token.client_id == client.id,
             do: :ok,
             else: invalid_grant("The token belongs to another client.")
           ),
         :ok <- fresh_refresh(token, now),
         :ok <- check_resource(params["resource"], token.resource, resources) do
      # Rotation: the old refresh token is spent. If two requests race, only one wins.
      case Repo.update_all(
             from(t in Token, where: t.id == ^token.id and is_nil(t.used_at)),
             set: [used_at: now]
           ) do
        {1, _} -> {:ok, issue_pair(token, token.family_id)}
        {0, _} -> reuse_detected(token)
      end
    else
      {:error, _code, _message} = error -> error
      _other -> invalid_grant("Not a refresh token.")
    end
  end

  def token(%{"grant_type" => _}, _resource),
    do: {:error, "unsupported_grant_type", "Use authorization_code or refresh_token."}

  def token(_params, _resource), do: {:error, "invalid_request", "grant_type is required."}

  # A code is single-use. Presenting it again revokes what it issued (RFC 9700 4.10).
  defp not_reused(%AuthorizationCode{used_at: nil}), do: :ok

  defp not_reused(%AuthorizationCode{family_id: family}) do
    revoke_family(family)
    invalid_grant("The code was already used.")
  end

  defp fresh_refresh(%Token{revoked_at: revoked}, _now) when not is_nil(revoked),
    do: invalid_grant("The refresh token was revoked.")

  defp fresh_refresh(%Token{used_at: used} = token, _now) when not is_nil(used),
    do: reuse_detected(token)

  defp fresh_refresh(token, now) do
    if DateTime.compare(token.expires_at, now) == :gt,
      do: :ok,
      else: invalid_grant("The refresh token has expired.")
  end

  # A rotated refresh token came back: someone holds a copy. Revoke the family.
  defp reuse_detected(token) do
    revoke_family(token.family_id)

    invalid_grant(
      "The refresh token was already used. All tokens from this authorization are revoked."
    )
  end

  defp revoke_family(nil), do: :ok

  defp revoke_family(family) do
    Repo.update_all(
      from(t in Token, where: t.family_id == ^family and is_nil(t.revoked_at)),
      set: [revoked_at: DateTime.utc_now(:second)]
    )

    :ok
  end

  defp verify_pkce(verifier, challenge)
       when is_binary(verifier) and byte_size(verifier) in 43..128 do
    computed = Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)

    if Plug.Crypto.secure_compare(computed, challenge),
      do: :ok,
      else: invalid_grant("code_verifier does not match the code_challenge.")
  end

  defp verify_pkce(_verifier, _challenge),
    do: {:error, "invalid_request", "code_verifier is required (43 to 128 characters)."}

  defp check_resource(requested, bound, resources) do
    cond do
      bound not in resources ->
        {:error, "invalid_target", "This grant is for #{bound}, not this server."}

      requested in [nil, bound] ->
        :ok

      true ->
        {:error, "invalid_target", "resource must be #{bound}."}
    end
  end

  defp invalid_grant(message), do: {:error, "invalid_grant", message}

  defp issue_pair(source, family) do
    access = random(32)
    refresh = random(32)

    common = %{
      family_id: family,
      client_id: source.client_id,
      user_id: source.user_id,
      integration_id: source.integration_id,
      resource: source.resource,
      grants: source.grants
    }

    Repo.insert!(
      struct(
        Token,
        Map.merge(common, %{
          kind: :access,
          token_hash: hash(access),
          expires_at: in_seconds(setting(:access_ttl))
        })
      )
    )

    Repo.insert!(
      struct(
        Token,
        Map.merge(common, %{
          kind: :refresh,
          token_hash: hash(refresh),
          expires_at: in_seconds(setting(:refresh_ttl))
        })
      )
    )

    %{
      "access_token" => "tda_" <> access,
      "token_type" => "Bearer",
      "expires_in" => setting(:access_ttl),
      "refresh_token" => "tdr_" <> refresh,
      "scope" => "mcp"
    }
  end

  # --- resource server -----------------------------------------------------------

  @doc """
  Checks an access token for `resource` (the MCP URL it must be bound to).
  Returns the integration it acts as, with grants narrowed to those consented.
  """
  def verify_access_token(token, resource) when is_binary(token) and is_binary(resource) do
    now = DateTime.utc_now(:second)

    with %Token{kind: :access, revoked_at: nil} = t <- find_token(token),
         true <- DateTime.compare(t.expires_at, now) == :gt,
         true <- t.resource == resource,
         %Integration{active: true} = integration <- Repo.get(Integration, t.integration_id),
         %User{} = user <- Repo.get(User, t.user_id),
         true <- :admin in user.roles and user.organization_id == integration.organization_id do
      mode =
        if ThamaniDawa.Partners.test_mode?(integration.organization_id), do: :test, else: :live

      {:ok,
       %{integration | grants: Enum.filter(integration.grants, &(&1 in t.grants)), mode: mode}}
    else
      _ -> {:error, :invalid_token}
    end
  end

  def verify_access_token(_token, _resource), do: {:error, :invalid_token}

  # --- helpers ------------------------------------------------------------------

  defp find_code(code) when is_binary(code) and byte_size(code) < 200,
    do: Repo.get_by(AuthorizationCode, code_hash: hash(code))

  defp find_code(_code), do: nil

  defp find_token("tda_" <> secret), do: find_hash(secret)
  defp find_token("tdr_" <> secret), do: find_hash(secret)
  defp find_token(_token), do: nil

  defp find_hash(secret) when byte_size(secret) < 200,
    do: Repo.get_by(Token, token_hash: hash(secret))

  defp find_hash(_secret), do: nil

  defp random(bytes), do: Base.url_encode64(:crypto.strong_rand_bytes(bytes), padding: false)
  defp hash(value), do: :crypto.hash(:sha256, value)
  defp in_seconds(seconds), do: DateTime.add(DateTime.utc_now(:second), seconds)
end
