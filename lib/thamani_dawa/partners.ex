defmodule ThamaniDawa.Partners do
  @moduledoc "Machine identities and site-scoped Partner API operations."

  import Ecto.Query

  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Partners.{ApiRequest, Credential, Integration}
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  def create_integration(organization_id, attrs) do
    changeset = Integration.changeset(%Integration{organization_id: organization_id}, attrs)

    with {:ok, integration} <- Ecto.Changeset.apply_action(changeset, :insert),
         true <- eligible_sites?(integration) do
      Repo.insert(changeset)
    else
      false -> {:error, :invalid_grant_scope}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Turns the API MCP's write tools on or off for an integration. Off by default.
  """
  def set_mcp_writes(integration_id, enabled?) when is_boolean(enabled?) do
    with {:ok, id} <- Ecto.UUID.cast(integration_id),
         %Integration{} = integration <- Repo.get(Integration, id) do
      integration
      |> Ecto.Changeset.change(mcp_writes_enabled: enabled?)
      |> Repo.update()
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Issues a key for an integration. `mode` is `:live` (acts for real) or
  `:test` (writes are validated, simulated and rolled back). Returns the
  full token once: `td_live_<id>.<secret>` or `td_test_<id>.<secret>`.
  """
  def issue_credential(integration_id, mode \\ :live) when mode in [:live, :test] do
    with {:ok, id} <- Ecto.UUID.cast(integration_id),
         %Integration{active: true} <- Repo.get(Integration, id) do
      secret = :crypto.strong_rand_bytes(32)

      credential =
        Repo.insert!(%Credential{integration_id: id, mode: mode, secret_hash: hash(secret)})

      {:ok,
       Credential.prefix(mode) <>
         credential.id <> "." <> Base.url_encode64(secret, padding: false)}
    else
      _ -> {:error, :not_found}
    end
  end

  def revoke_credential(credential_id) do
    with {:ok, id} <- Ecto.UUID.cast(credential_id),
         %Credential{} = credential <- Repo.get(Credential, id) do
      credential
      |> Ecto.Changeset.change(revoked_at: DateTime.utc_now(:second))
      |> Repo.update()
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "True for a token that looks like a partner key (live, test or legacy)."
  def partner_key?(token) when is_binary(token),
    do: String.starts_with?(token, ["td_live_", "td_test_", "tdp_"])

  def partner_key?(_token), do: false

  def authenticate("td_live_" <> token), do: authenticate_key(token, :live)
  def authenticate("td_test_" <> token), do: authenticate_key(token, :test)
  # Keys issued before live/test keys existed are live.
  def authenticate("tdp_" <> token), do: authenticate_key(token, :live)
  def authenticate(_token), do: {:error, :unauthorized}

  defp authenticate_key(token, mode) when byte_size(token) == 80 do
    with [raw_id, encoded] <- String.split(token, ".", parts: 2),
         {:ok, id} <- Ecto.UUID.cast(raw_id),
         {:ok, <<secret::binary-size(32)>>} <- Base.url_decode64(encoded, padding: false),
         %Credential{mode: ^mode, secret_hash: secret_hash, integration: integration} <-
           active_credential(id),
         true <- Plug.Crypto.secure_compare(secret_hash, hash(secret)) do
      {:ok,
       %{integration | credential_id: id, mode: effective_mode(integration.organization, mode)}}
    else
      _ -> {:error, :unauthorized}
    end
  end

  defp authenticate_key(_token, _mode), do: {:error, :unauthorized}

  @doc """
  The mode a call runs in. While the organization has Partner API test mode
  on, every call is a test call, live keys and OAuth tokens included.
  """
  def effective_mode(%Organization{partner_test_mode: true}, _mode), do: :test
  def effective_mode(_organization, mode), do: mode

  @doc "True when the organization has Partner API test mode on."
  def test_mode?(organization_id) do
    Repo.exists?(from o in Organization, where: o.id == ^organization_id and o.partner_test_mode)
  end

  @doc """
  Logs one authenticated call against the key that made it and stamps the
  key's last use. Never raises: logging must not fail a request.
  """
  def log_request(%Integration{credential_id: nil}, _method, _path, _status), do: :ok

  def log_request(%Integration{} = integration, method, path, status) do
    now = DateTime.utc_now(:second)

    Repo.insert_all(ApiRequest, [
      %{
        credential_id: integration.credential_id,
        integration_id: integration.id,
        mode: integration.mode,
        method: method,
        path: String.slice(path, 0, 255),
        status: status,
        inserted_at: now
      }
    ])

    Repo.update_all(from(c in Credential, where: c.id == ^integration.credential_id),
      set: [last_used_at: now]
    )

    :ok
  rescue
    _ -> :ok
  end

  @doc """
  Calls per key since `since`: `%{credential_id => %{total:, writes:, errors:}}`.
  """
  def usage_by_credential(credential_ids, %DateTime{} = since) when is_list(credential_ids) do
    from(r in ApiRequest,
      where: r.credential_id in ^credential_ids and r.inserted_at >= ^since,
      group_by: r.credential_id,
      select:
        {r.credential_id,
         %{
           total: count(r.id),
           writes: filter(count(r.id), r.method not in ["GET", "HEAD"]),
           errors: filter(count(r.id), r.status >= 400)
         }}
    )
    |> Repo.all()
    |> Map.new()
  end

  def scope(query, %Integration{} = integration) do
    sites = scoped_sites(integration)

    from resource in query,
      where: resource.integration_id == ^integration.id,
      where: resource.site_id in subquery(from(site in sites, select: site.id))
  end

  def fetch_site(%Integration{} = integration, gln) when is_binary(gln) do
    case Repo.get_by(scoped_sites(integration), gln: gln) do
      nil -> {:error, :not_found}
      site -> {:ok, site}
    end
  end

  def fetch_site(%Integration{}, _gln), do: {:error, :not_found}

  @doc "Active sites this integration may act from, ordered by name."
  def list_sites(%Integration{} = integration) do
    Repo.all(from site in scoped_sites(integration), order_by: [asc: site.name, asc: site.id])
  end

  defp active_credential(id) do
    from(c in Credential,
      join: i in assoc(c, :integration),
      join: o in assoc(i, :organization),
      where: c.id == ^id and is_nil(c.revoked_at) and i.active and o.is_active,
      preload: [integration: {i, organization: o}]
    )
    |> Repo.one()
    |> ensure_role()
  end

  defp ensure_role(%Credential{integration: %{organization: organization, role: role}} = c) do
    if role in organization.operating_models, do: c
  end

  defp ensure_role(nil), do: nil

  defp eligible_sites?(integration) do
    case Repo.get(Organization, integration.organization_id) do
      %Organization{is_active: true, operating_models: roles} ->
        integration.role in roles and
          Repo.aggregate(scoped_sites(integration), :count) ==
            length(Enum.uniq(integration.site_ids))

      _ ->
        false
    end
  end

  defp scoped_sites(integration) do
    activity = if integration.role == :distributor, do: "distribution", else: "manufacturing"

    from site in Site,
      where: site.organization_id == ^integration.organization_id,
      where: site.id in ^integration.site_ids and site.is_active and not is_nil(site.gln),
      where: fragment("? = ANY(?)", ^activity, site.activities)
  end

  defp hash(secret), do: :crypto.hash(:sha256, secret)

  def write_allowance(integration_id) do
    now = System.system_time(:second)
    window = div(now, 60)
    limit = Application.fetch_env!(:thamani_dawa, :partner_write_limit)

    used =
      Repo.one(
        from i in Integration,
          where: i.id == ^integration_id and i.write_window == ^window,
          select: i.write_count
      ) || 0

    {limit, max(limit - used, 0), 60 - rem(now, 60)}
  end

  def stamps(record) do
    %{
      "created_at" => iso8601(record.inserted_at),
      "updated_at" => iso8601(record.updated_at)
    }
  end

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = time), do: DateTime.to_iso8601(time)

  defp iso8601(%NaiveDateTime{} = time),
    do: time |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_iso8601()

  def list_page(schema, %Integration{} = integration, params, render) do
    alias ThamaniDawa.Partners.Cursor

    with {:ok, limit} <- Cursor.limit(params["limit"]),
         {:ok, after_key} <- Cursor.decode_key(params["cursor"]) do
      query =
        from r in scope(schema, integration),
          order_by: [desc: r.inserted_at, desc: r.id],
          limit: ^(limit + 1)

      query =
        case after_key do
          nil ->
            query

          {time, id} ->
            where(
              query,
              [r],
              r.inserted_at < ^time or (r.inserted_at == ^time and r.id < type(^id, :binary_id))
            )
        end

      rows = Repo.all(query)
      page = Enum.take(rows, limit)

      next =
        if length(rows) > limit,
          do: Cursor.encode_key(List.last(page).inserted_at, List.last(page).id)

      {:ok, %{data: Enum.map(page, render), next_cursor: next}}
    end
  end
end
