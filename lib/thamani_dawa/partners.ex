defmodule ThamaniDawa.Partners do
  @moduledoc "Machine identities and site-scoped Partner API operations."

  import Ecto.Query

  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Partners.{Credential, Integration}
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

  def issue_credential(integration_id) do
    with {:ok, id} <- Ecto.UUID.cast(integration_id),
         %Integration{active: true} <- Repo.get(Integration, id) do
      secret = :crypto.strong_rand_bytes(32)
      credential = Repo.insert!(%Credential{integration_id: id, secret_hash: hash(secret)})
      {:ok, "tdp_" <> credential.id <> "." <> Base.url_encode64(secret, padding: false)}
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

  def authenticate("tdp_" <> token) when byte_size(token) == 80 do
    with [raw_id, encoded] <- String.split(token, ".", parts: 2),
         {:ok, id} <- Ecto.UUID.cast(raw_id),
         {:ok, <<secret::binary-size(32)>>} <- Base.url_decode64(encoded, padding: false),
         %Credential{secret_hash: secret_hash, integration: integration} <- active_credential(id),
         true <- Plug.Crypto.secure_compare(secret_hash, hash(secret)) do
      {:ok, integration}
    else
      _ -> {:error, :unauthorized}
    end
  end

  def authenticate(_token), do: {:error, :unauthorized}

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
    Repo.one(
      from c in Credential,
        join: i in assoc(c, :integration),
        join: o in assoc(i, :organization),
        where: c.id == ^id and is_nil(c.revoked_at) and i.active and o.is_active,
        preload: [integration: {i, organization: o}]
    )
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
