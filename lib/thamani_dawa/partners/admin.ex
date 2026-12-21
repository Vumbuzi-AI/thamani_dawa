defmodule ThamaniDawa.Partners.Admin do
  @moduledoc """
  Portal-side management of Partner API integrations and their credentials.

  Every function takes the acting user's `Scope` and only touches integrations
  of that scope's organization. Each change is written to the audit log.
  The audit log keys records by integer id, so entries are recorded against
  the organization with the integration/credential UUIDs in the state maps.
  """

  import Ecto.Query

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.{Authorization, Partners, Repo}
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Partners.{Credential, Integration, Webhooks}
  alias ThamaniDawa.Sites.Site

  @table "partner_integrations"

  @doc "Integrations of the organization, newest first, with their live credentials."
  def list_integrations(%Scope{organization_id: org_id}) do
    live_credentials =
      from c in Credential, where: is_nil(c.revoked_at), order_by: [desc: c.inserted_at]

    Repo.all(
      from i in Integration,
        where: i.organization_id == ^org_id,
        order_by: [desc: i.inserted_at],
        preload: [credentials: ^live_credentials]
    )
  end

  def get_integration(%Scope{organization_id: org_id}, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Integration{} = integration <-
           Repo.get_by(Integration, id: uuid, organization_id: org_id) do
      {:ok, integration}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "Partner roles this organization may integrate as."
  def available_roles(%Scope{organization_id: org_id}) do
    case Repo.get(Organization, org_id) do
      %Organization{operating_models: models} -> Enum.filter(Integration.roles(), &(&1 in models))
      nil -> []
    end
  end

  @doc "Active sites with a GLN that can act for `role`."
  def eligible_sites(%Scope{organization_id: org_id}, role)
      when role in [:distributor, :manufacturer] do
    activity = if role == :distributor, do: "distribution", else: "manufacturing"

    Repo.all(
      from s in Site,
        where: s.organization_id == ^org_id and s.is_active and not is_nil(s.gln),
        where: fragment("? = ANY(?)", ^activity, s.activities),
        order_by: [asc: s.name]
    )
  end

  def eligible_sites(_scope, _role), do: []

  def change_integration(attrs \\ %{}),
    do: Integration.changeset(%Integration{}, attrs)

  def create_integration(%Scope{} = scope, attrs) do
    case Partners.create_integration(scope.organization_id, attrs) do
      {:ok, integration} ->
        audit(scope, "partner_integration_created", nil, snapshot(integration))
        {:ok, integration}

      {:error, :invalid_grant_scope} ->
        changeset =
          attrs
          |> change_integration()
          |> Ecto.Changeset.add_error(:site_ids, "must be active sites that support this role")

        {:error, %{changeset | action: :insert}}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  def set_active(%Scope{} = scope, %Integration{} = integration, active?)
      when is_boolean(active?) do
    with {:ok, integration} <- own(scope, integration) do
      updated = integration |> Ecto.Changeset.change(active: active?) |> Repo.update!()
      audit(scope, "partner_integration_updated", snapshot(integration), snapshot(updated))
      {:ok, updated}
    end
  end

  @doc "True when the scope's organization has Partner API test mode on."
  def test_mode?(%Scope{organization_id: org_id}), do: Partners.test_mode?(org_id)

  @doc """
  Turns Partner API test mode on or off for the scope's organization. While
  it is on, every call runs as a test call and live keys cannot be issued.
  """
  def set_test_mode(%Scope{organization_id: org_id} = scope, on?) when is_boolean(on?) do
    case Repo.get(Organization, org_id) do
      %Organization{} = organization ->
        updated = organization |> Ecto.Changeset.change(partner_test_mode: on?) |> Repo.update!()

        Authorization.audit_action(
          scope,
          "partner_test_mode_updated",
          "organizations",
          org_id,
          %{partner_test_mode: organization.partner_test_mode},
          %{partner_test_mode: on?}
        )

        {:ok, updated}

      nil ->
        {:error, :not_found}
    end
  end

  @doc "Issues a key. The returned token is shown once; only its hash is stored."
  def issue_credential(scope, integration, mode \\ :live)

  def issue_credential(%Scope{} = scope, %Integration{} = integration, mode) do
    with :ok <- live_allowed(scope, mode),
         {:ok, integration} <- own(scope, integration),
         {:ok, token} <- Partners.issue_credential(integration.id, mode) do
      audit(scope, "partner_credential_issued", nil, %{
        integration_id: integration.id,
        credential_id: credential_id(token),
        mode: mode
      })

      {:ok, token}
    end
  end

  def revoke_credential(%Scope{} = scope, credential_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(credential_id),
         %Credential{revoked_at: nil} = credential <-
           Repo.one(
             from c in Credential,
               join: i in assoc(c, :integration),
               where: c.id == ^uuid and i.organization_id == ^scope.organization_id
           ),
         {:ok, revoked} <- Partners.revoke_credential(credential.id) do
      audit(scope, "partner_credential_revoked", nil, %{
        integration_id: credential.integration_id,
        credential_id: credential.id
      })

      {:ok, revoked}
    else
      _ -> {:error, :not_found}
    end
  end

  ## Webhooks

  def list_webhooks(%Scope{} = scope, %Integration{} = integration) do
    with {:ok, integration} <- own(scope, integration),
         do: {:ok, Webhooks.list_endpoints(integration)}
  end

  @doc "Creates an endpoint; returns its signing secret, shown once."
  def create_webhook(%Scope{} = scope, %Integration{} = integration, attrs) do
    with {:ok, integration} <- own(scope, integration),
         {:ok, endpoint, secret} <- Webhooks.create_endpoint(integration, attrs) do
      audit(scope, "partner_webhook_created", nil, webhook_snapshot(endpoint))
      {:ok, endpoint, secret}
    end
  end

  def delete_webhook(%Scope{} = scope, %Integration{} = integration, endpoint_id) do
    with {:ok, integration} <- own(scope, integration),
         {:ok, endpoint} <- Webhooks.delete_endpoint(integration, endpoint_id) do
      audit(scope, "partner_webhook_deleted", webhook_snapshot(endpoint), nil)
      {:ok, endpoint}
    end
  end

  def get_webhook(%Scope{} = scope, %Integration{} = integration, endpoint_id) do
    with {:ok, integration} <- own(scope, integration),
         do: Webhooks.fetch_endpoint(integration, endpoint_id)
  end

  def update_webhook(%Scope{} = scope, %Integration{} = integration, endpoint_id, attrs) do
    with {:ok, integration} <- own(scope, integration),
         {:ok, endpoint} <- Webhooks.fetch_endpoint(integration, endpoint_id),
         {:ok, updated} <- Webhooks.update_endpoint(endpoint, attrs) do
      audit(
        scope,
        "partner_webhook_updated",
        webhook_snapshot(endpoint),
        webhook_snapshot(updated)
      )

      {:ok, updated}
    end
  end

  @doc "Pauses or resumes an endpoint. A paused endpoint gets no new deliveries."
  def set_webhook_active(%Scope{} = scope, %Integration{} = integration, endpoint_id, active?)
      when is_boolean(active?) do
    with {:ok, integration} <- own(scope, integration),
         {:ok, endpoint} <- Webhooks.fetch_endpoint(integration, endpoint_id),
         {:ok, updated} <- Webhooks.set_endpoint_active(endpoint, active?) do
      audit(
        scope,
        "partner_webhook_updated",
        webhook_snapshot(endpoint),
        webhook_snapshot(updated)
      )

      {:ok, updated}
    end
  end

  @doc "Replaces the signing secret; the old one keeps working for `overlap_hours`."
  def rotate_webhook_secret(%Scope{} = scope, %Integration{} = integration, endpoint_id, hours) do
    with {:ok, integration} <- own(scope, integration),
         {:ok, endpoint} <- Webhooks.fetch_endpoint(integration, endpoint_id),
         {:ok, updated, secret} <- Webhooks.rotate_secret(endpoint, hours) do
      audit(scope, "partner_webhook_secret_rotated", nil, webhook_snapshot(updated))
      {:ok, updated, secret}
    end
  end

  def test_webhook(%Scope{} = scope, %Integration{} = integration, endpoint_id) do
    with {:ok, integration} <- own(scope, integration),
         {:ok, endpoint} <- Webhooks.fetch_endpoint(integration, endpoint_id),
         do: Webhooks.send_test(endpoint)
  end

  def redeliver_webhook(%Scope{} = scope, %Integration{} = integration, delivery_id) do
    with {:ok, integration} <- own(scope, integration),
         do: Webhooks.redeliver(integration, delivery_id)
  end

  defp webhook_snapshot(endpoint) do
    %{
      endpoint_id: endpoint.id,
      integration_id: endpoint.integration_id,
      url: endpoint.url,
      event_types: endpoint.event_types,
      active: endpoint.active
    }
  end

  @doc "The public part of a token, safe to display: `td_live_<credential id>` or `td_test_<credential id>`."
  def key_prefix(%Credential{id: id, mode: mode}), do: Credential.prefix(mode) <> id

  defp credential_id("td_live_" <> rest), do: rest |> String.split(".") |> hd()
  defp credential_id("td_test_" <> rest), do: rest |> String.split(".") |> hd()

  defp live_allowed(scope, :live), do: if(test_mode?(scope), do: {:error, :test_mode}, else: :ok)
  defp live_allowed(_scope, _mode), do: :ok

  defp own(%Scope{organization_id: org_id}, %Integration{organization_id: org_id} = i),
    do: {:ok, i}

  defp own(_scope, _integration), do: {:error, :not_found}

  defp snapshot(integration) do
    %{
      integration_id: integration.id,
      namespace: integration.namespace,
      role: integration.role,
      site_ids: integration.site_ids,
      grants: integration.grants,
      active: integration.active
    }
  end

  defp audit(scope, action, previous, new),
    do: Authorization.audit_action(scope, action, @table, scope.organization_id, previous, new)
end
