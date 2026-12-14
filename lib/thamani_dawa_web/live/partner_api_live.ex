defmodule ThamaniDawaWeb.PartnerApiLive do
  @moduledoc """
  Organization self-service for the Partner API: create integrations, issue
  and revoke keys, and read the API reference. Requires `:integrations_manage`.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Partners.{Admin, Integration, Webhooks}
  alias ThamaniDawaWeb.PartnerApiDocs

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    roles = Admin.available_roles(scope)

    {:ok,
     socket
     |> assign(:page_title, "Partner API")
     |> assign(:roles, roles)
     |> assign(:base_url, "https://thamanidawa.com" <> PartnerApiDocs.base_path())
     |> assign(:sections, PartnerApiDocs.sections(roles))
     |> assign(:issued, nil)
     |> assign(:revoking, nil)
     |> assign(:webhook_secret, nil)
     |> load_integrations()}
  end

  def handle_params(_params, _url, %{assigns: %{live_action: :new}} = socket) do
    role = List.first(socket.assigns.roles)
    {:noreply, put_form(socket, %{"role" => role && Atom.to_string(role)}, true)}
  end

  def handle_params(%{"id" => id}, _url, %{assigns: %{live_action: :webhooks}} = socket) do
    case Admin.get_integration(socket.assigns.current_scope, id) do
      {:ok, integration} ->
        {:noreply,
         socket
         |> assign(:webhook_integration, integration)
         |> assign(:webhook_form, to_form(Webhooks.change_endpoint(), as: :webhook))
         |> load_webhooks()}

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "Integration not found.")
         |> push_patch(to: ~p"/org/partner-api")}
    end
  end

  def handle_params(_params, _url, socket), do: {:noreply, socket}

  def handle_event("save_webhook", %{"webhook" => attrs}, socket) do
    attrs = Map.update(attrs, "event_types", [], &clean_list/1)
    integration = socket.assigns.webhook_integration

    case Admin.create_webhook(socket.assigns.current_scope, integration, attrs) do
      {:ok, _endpoint, secret} ->
        {:noreply,
         socket
         |> assign(:webhook_secret, secret)
         |> assign(:webhook_form, to_form(Webhooks.change_endpoint(), as: :webhook))
         |> load_webhooks()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :webhook_form, to_form(changeset, as: :webhook))}

      {:error, {:validation, _field, message}} ->
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("delete_webhook", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    case Admin.delete_webhook(scope, socket.assigns.webhook_integration, id) do
      {:ok, _} -> {:noreply, socket |> put_flash(:info, "Endpoint removed.") |> load_webhooks()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Endpoint not found.")}
    end
  end

  def handle_event("redeliver", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    case Admin.redeliver_webhook(scope, socket.assigns.webhook_integration, id) do
      {:ok, _} -> {:noreply, socket |> put_flash(:info, "Redelivery queued.") |> load_webhooks()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Delivery not found.")}
    end
  end

  def handle_event("dismiss_webhook_secret", _params, socket),
    do: {:noreply, assign(socket, :webhook_secret, nil)}

  def handle_event("validate", %{"integration" => attrs}, socket) do
    previous_role = socket.assigns.form[:role].value |> to_string()
    {:noreply, put_form(socket, attrs, attrs["role"] != previous_role)}
  end

  def handle_event("save", %{"integration" => attrs}, socket) do
    case Admin.create_integration(socket.assigns.current_scope, normalize(attrs)) do
      {:ok, integration} ->
        {:noreply,
         socket
         |> load_integrations()
         |> issue(integration)
         |> push_patch(to: ~p"/org/partner-api")}

      {:error, changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  def handle_event("issue_key", %{"id" => id}, socket) do
    with {:ok, integration} <- Admin.get_integration(socket.assigns.current_scope, id) do
      {:noreply, socket |> issue(integration) |> load_integrations()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Integration not found.")}
    end
  end

  def handle_event("dismiss_issued", _params, socket),
    do: {:noreply, assign(socket, :issued, nil)}

  def handle_event("request_revoke", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :revoking, id)}

  def handle_event("cancel_revoke", _params, socket),
    do: {:noreply, assign(socket, :revoking, nil)}

  def handle_event("confirm_revoke", %{"id" => id}, socket) do
    socket = assign(socket, :revoking, nil)

    case Admin.revoke_credential(socket.assigns.current_scope, id) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Key revoked.") |> load_integrations()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "That key was already revoked.")}
    end
  end

  def handle_event("toggle_active", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with {:ok, integration} <- Admin.get_integration(scope, id),
         {:ok, updated} <- Admin.set_active(scope, integration, not integration.active) do
      message = if updated.active, do: "Integration enabled.", else: "Integration disabled."
      {:noreply, socket |> put_flash(:info, message) |> load_integrations()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Integration not found.")}
    end
  end

  defp issue(socket, integration) do
    case Admin.issue_credential(socket.assigns.current_scope, integration) do
      {:ok, token} ->
        assign(socket, :issued, %{namespace: integration.namespace, token: token})

      {:error, _} ->
        put_flash(socket, :error, "A key cannot be issued for a disabled integration.")
    end
  end

  defp load_webhooks(socket) do
    integration = socket.assigns.webhook_integration
    {:ok, endpoints} = Admin.list_webhooks(socket.assigns.current_scope, integration)

    socket
    |> assign(:webhook_endpoints, endpoints)
    |> assign(:webhook_deliveries, Webhooks.recent_deliveries(integration, 20))
  end

  defp delivery_tone("delivered"), do: "success"
  defp delivery_tone("failed"), do: "danger"
  defp delivery_tone(_state), do: "neutral"

  defp load_integrations(socket) do
    scope = socket.assigns.current_scope
    integrations = Admin.list_integrations(scope)

    site_names =
      for role <- socket.assigns.roles,
          site <- Admin.eligible_sites(scope, role),
          into: %{},
          do: {site.id, site.name}

    socket
    |> assign(:integrations, integrations)
    |> assign(:site_names, site_names)
  end

  # Picks sites and grants for the selected role; when the role changes, all
  # of its grants are preselected so a new integration works out of the box.
  defp put_form(socket, attrs, role_changed?) do
    role = role_atom(attrs["role"])
    sites = Admin.eligible_sites(socket.assigns.current_scope, role)
    grants = if role, do: Integration.allowed_grants(role), else: []

    attrs =
      if role_changed?,
        do: Map.merge(attrs, %{"grants" => grants, "site_ids" => Enum.map(sites, & &1.id)}),
        else: attrs

    socket
    |> assign(:form_sites, sites)
    |> assign(:form_grants, grants)
    |> assign_form(Admin.change_integration(normalize(attrs)))
  end

  defp assign_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, as: :integration))

  defp normalize(attrs) do
    attrs
    |> Map.update("grants", [], &clean_list/1)
    |> Map.update("site_ids", [], &clean_list/1)
  end

  defp clean_list(values), do: values |> List.wrap() |> Enum.reject(&(&1 in [nil, ""]))

  defp role_atom("distributor"), do: :distributor
  defp role_atom("manufacturer"), do: :manufacturer
  defp role_atom(_), do: nil

  defp checked?(form, field, value) do
    value = to_string(value)
    form[field].value |> List.wrap() |> Enum.any?(&(to_string(&1) == value))
  end

  defp role_label(:distributor), do: "Distributor"
  defp role_label(:manufacturer), do: "Manufacturer"

  defp method_class("GET"), do: "bg-td-info-tint text-td-info ring-td-info-line"
  defp method_class("POST"), do: "bg-td-success-tint text-td-success ring-td-success-line"
  defp method_class("PATCH"), do: "bg-td-warning-tint text-td-warning ring-td-warning-line"
  defp method_class("DELETE"), do: "bg-td-danger-tint text-td-danger ring-td-danger-line"
  defp method_class(_), do: "bg-td-wash text-td-ink-2 ring-td-hairline"

  def render(assigns) do
    ~H"""
    <Layouts.org_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/org/partner-api"}
    >
      <.td_list_page
        title="Partner API"
        subtitle="Connect your ERP or warehouse system to Thamani Dawa. Create an integration, generate a key, then follow the reference."
      >
        <:actions>
          <.td_button
            :if={@live_action != :docs and @roles != []}
            id="new-integration"
            variant="primary"
            label="New integration"
            glyph="plus"
            patch={~p"/org/partner-api/new"}
          />
        </:actions>

        <nav class="td-tabs px-0!" aria-label="Partner API">
          <.td_tab
            id="tab-keys"
            label="Integrations and keys"
            count={length(@integrations)}
            active={@live_action != :docs}
            phx-click={JS.patch(~p"/org/partner-api")}
          />
          <.td_tab
            id="tab-docs"
            label="Documentation"
            active={@live_action == :docs}
            phx-click={JS.patch(~p"/org/partner-api/docs")}
          />
        </nav>

        <%= if @live_action == :docs do %>
          {docs(assigns)}
        <% else %>
          {keys(assigns)}
        <% end %>
      </.td_list_page>

      <.td_modal
        :if={@live_action == :new}
        id="integration-form-modal"
        class="is-tall"
        width={640}
        show
        title="New integration"
        on_cancel={JS.patch(~p"/org/partner-api")}
      >
        <:body>
          <.form
            for={@form}
            id="integration-form"
            phx-change="validate"
            phx-submit="save"
            class="td-modal-form is-spacious"
          >
            <.td_input
              field={@form[:namespace]}
              label="Name"
              hint="Lowercase letters, digits, - and _. For example sap-erp or wms."
              required
            />
            <.td_select
              field={@form[:role]}
              label="Acts as"
              options={Enum.map(@roles, &{role_label(&1), &1})}
            />
            <input type="hidden" name="integration[site_ids][]" value="" />
            <fieldset class="td-fieldset">
              <legend class="td-field-label">Sites it may act from</legend>
              <p :if={@form_sites == []} class="td-note">
                No active site with a GLN supports this role yet. Add one under Sites first.
              </p>
              <div class="td-check-list sm:grid! sm:grid-cols-2">
                <label :for={site <- @form_sites} class="td-check">
                  <input
                    type="checkbox"
                    name="integration[site_ids][]"
                    value={site.id}
                    checked={checked?(@form, :site_ids, site.id)}
                  />
                  <span>{site.name} <span class="td-note font-mono">{site.gln}</span></span>
                </label>
              </div>
              <p :for={{msg, _} <- @form[:site_ids].errors} class="td-field-error">{msg}</p>
            </fieldset>
            <input type="hidden" name="integration[grants][]" value="" />
            <fieldset class="td-fieldset">
              <legend class="td-field-label">Permissions</legend>
              <div class="td-check-list sm:grid! sm:grid-cols-2">
                <label :for={grant <- @form_grants} class="td-check">
                  <input
                    type="checkbox"
                    name="integration[grants][]"
                    value={grant}
                    checked={checked?(@form, :grants, grant)}
                  />
                  <span class="font-mono text-[13px]">{grant}</span>
                </label>
              </div>
              <p :for={{msg, _} <- @form[:grants].errors} class="td-field-error">{msg}</p>
            </fieldset>
          </.form>
        </:body>
        <:footer>
          <.td_button
            type="button"
            variant="secondary"
            label="Cancel"
            phx-click={JS.patch(~p"/org/partner-api")}
          />
          <.td_button
            id="save-integration"
            type="submit"
            variant="primary"
            label="Create and generate key"
            form="integration-form"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@issued}
        id="issued-key-modal"
        width={600}
        show
        title={"New key for #{@issued.namespace}"}
        on_cancel={JS.push("dismiss_issued")}
      >
        <:body>
          <div class="flex flex-col gap-4">
            <p class="rounded-lg bg-td-warning-tint px-4 py-3 text-sm text-td-ink ring-1 ring-td-warning-line">
              Copy this key now. It is shown only once and cannot be recovered; if lost, generate a new one and revoke this one.
            </p>
            <div class="flex items-stretch gap-2">
              <code
                id="issued-token"
                class="flex-1 select-all break-all rounded-lg bg-zinc-950 px-4 py-3 font-mono text-[13px] leading-relaxed text-emerald-300"
              >
                {@issued.token}
              </code>
              <button
                id="copy-issued-token"
                type="button"
                phx-hook=".CopyText"
                data-target="issued-token"
                class="rounded-lg px-3 text-sm font-medium text-td-ink ring-1 ring-td-hairline transition hover:bg-td-hover active:scale-95"
              >
                Copy
              </button>
            </div>
            <p class="td-note">
              Send it as <code class="font-mono">Authorization: Bearer &lt;key&gt;</code> over HTTPS.
            </p>
          </div>
        </:body>
        <:footer>
          <.td_button
            id="done-issued"
            variant="primary"
            label="I've stored it"
            phx-click="dismiss_issued"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@live_action == :webhooks}
        id="webhooks-modal"
        class="is-tall"
        width={720}
        show
        title={"Webhooks for #{@webhook_integration.namespace}"}
        subtitle="We POST signed JSON to these URLs when things happen. Retries run for about 20 hours."
        on_cancel={JS.patch(~p"/org/partner-api")}
      >
        <:body>
          <div class="flex flex-col gap-6">
            <div
              :if={@webhook_secret}
              id="webhook-secret-panel"
              class="flex flex-col gap-2 rounded-lg bg-td-warning-tint p-4 ring-1 ring-td-warning-line"
            >
              <p class="text-sm text-td-ink">
                Signing secret, shown once. Verify the
                <code class="font-mono">Thamani-Signature</code>
                header with it.
              </p>
              <div class="flex items-stretch gap-2">
                <code
                  id="webhook-secret"
                  class="flex-1 select-all break-all rounded-md bg-zinc-950 px-3 py-2 font-mono text-[12px] text-emerald-300"
                >
                  {@webhook_secret}
                </code>
                <button
                  id="copy-webhook-secret"
                  type="button"
                  phx-hook=".CopyText"
                  data-target="webhook-secret"
                  class="rounded-md bg-td-surface px-3 text-sm font-medium text-td-ink ring-1 ring-td-hairline transition hover:bg-td-hover active:scale-95"
                >
                  Copy
                </button>
                <button
                  id="dismiss-webhook-secret"
                  type="button"
                  phx-click="dismiss_webhook_secret"
                  class="px-2 text-sm text-td-ink-2 transition hover:text-td-ink"
                >
                  Done
                </button>
              </div>
            </div>

            <section class="flex flex-col gap-2">
              <h3 class="text-sm font-semibold">Endpoints</h3>
              <p :if={@webhook_endpoints == []} class="td-note">No endpoints yet.</p>
              <div
                :for={endpoint <- @webhook_endpoints}
                id={"endpoint-#{endpoint.id}"}
                class="flex items-start justify-between gap-3 rounded-lg p-3 ring-1 ring-td-hairline"
              >
                <div class="min-w-0">
                  <p class="truncate font-mono text-[13px]">{endpoint.url}</p>
                  <p class="td-note mt-1 font-mono text-[11px]">
                    {Enum.join(endpoint.event_types, " · ")}
                  </p>
                </div>
                <button
                  id={"delete-endpoint-#{endpoint.id}"}
                  type="button"
                  phx-click="delete_webhook"
                  phx-value-id={endpoint.id}
                  data-confirm="Remove this endpoint? Pending deliveries to it are dropped."
                  class="shrink-0 text-[13px] font-medium text-td-danger transition hover:text-td-danger"
                >
                  Remove
                </button>
              </div>
            </section>

            <.form
              for={@webhook_form}
              id="webhook-form"
              phx-submit="save_webhook"
              class="flex flex-col gap-3 rounded-lg bg-td-wash p-4"
            >
              <.td_input
                field={@webhook_form[:url]}
                label="URL"
                placeholder="https://erp.example.com/hooks/thamani"
              />
              <input type="hidden" name="webhook[event_types][]" value="" />
              <fieldset class="td-fieldset">
                <legend class="td-field-label">Events</legend>
                <div class="td-check-list sm:grid! sm:grid-cols-2">
                  <label :for={type <- Webhooks.event_types()} class="td-check">
                    <input type="checkbox" name="webhook[event_types][]" value={type} checked />
                    <span class="font-mono text-[12px]">{type}</span>
                  </label>
                </div>
                <p :for={{msg, _} <- @webhook_form[:event_types].errors} class="td-field-error">
                  {msg}
                </p>
              </fieldset>
              <div>
                <.td_button id="add-webhook" type="submit" variant="primary" label="Add endpoint" />
              </div>
            </.form>

            <section class="flex flex-col gap-2">
              <h3 class="text-sm font-semibold">Recent deliveries</h3>
              <p :if={@webhook_deliveries == []} class="td-note">Nothing sent yet.</p>
              <div :if={@webhook_deliveries != []} class="td-table">
                <table class="td-rows" id="webhook-deliveries">
                  <thead>
                    <tr>
                      <th>Event</th><th>Status</th><th>Attempts</th><th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={delivery <- @webhook_deliveries} id={"delivery-#{delivery["id"]}"}>
                      <td>
                        <span class="font-mono text-[12px]">{delivery["event_type"]}</span>
                        <p class="td-note text-[11px]">{delivery["created_at"]}</p>
                      </td>
                      <td class="is-wrap">
                        <.td_badge tone={delivery_tone(delivery["state"])} label={delivery["state"]} />
                        <p :if={delivery["last_error"]} class="td-note text-[11px]">
                          {delivery["last_error"]}
                        </p>
                      </td>
                      <td>{delivery["attempts"]}</td>
                      <td class="td-row-actions">
                        <button
                          :if={delivery["state"] != "pending"}
                          id={"redeliver-#{delivery["id"]}"}
                          type="button"
                          phx-click="redeliver"
                          phx-value-id={delivery["id"]}
                          class="text-[13px] font-medium text-td-ink-2 transition hover:text-td-ink"
                        >
                          Redeliver
                        </button>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </section>
          </div>
        </:body>
      </.td_modal>

      <.td_confirm
        :if={@revoking}
        id="revoke-key-modal"
        title="Revoke this key?"
        body="Requests using it will fail immediately with 401. Generate a replacement first if a system still uses it."
        confirm="Revoke key"
        confirm_id="confirm-revoke-key"
        confirm_click="confirm_revoke"
        confirm_value_id={@revoking}
        on_cancel={JS.push("cancel_revoke")}
      />

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyText">
        export default {
          mounted() {
            this.el.addEventListener("click", () => {
              const source = document.getElementById(this.el.dataset.target)
              if (!source) return
              navigator.clipboard.writeText(source.innerText.trim()).then(() => {
                const label = this.el.innerText
                this.el.innerText = "Copied"
                setTimeout(() => { this.el.innerText = label }, 1500)
              })
            })
          }
        }
      </script>
    </Layouts.org_shell>
    """
  end

  defp keys(assigns) do
    ~H"""
    <div class="px-4 py-6 sm:px-6 lg:px-8 lg:py-8">
      <%= if @integrations == [] do %>
        <div class="mx-auto max-w-[1480px] overflow-hidden rounded-2xl border border-td-hairline bg-td-raised">
          <.td_empty
            id="integrations-empty"
            icon="key"
            title="No integrations yet"
            hint="Create one per connected system, for example your ERP. Each gets its own keys and permissions."
          />
        </div>
      <% else %>
        <div id="integrations" class="mx-auto flex max-w-[1480px] flex-col gap-5">
          <article
            :for={integration <- @integrations}
            id={"integration-#{integration.id}"}
            class="overflow-hidden rounded-2xl border border-td-hairline bg-td-raised transition duration-200 hover:border-td-selected"
          >
            <header class="flex flex-wrap items-start justify-between gap-4 border-b border-td-hairline px-5 py-5 sm:px-6">
              <div class="flex min-w-0 items-start gap-3.5">
                <span class="flex size-10 shrink-0 items-center justify-center rounded-xl bg-td-accent-tint text-td-accent ring-1 ring-inset ring-td-hairline">
                  <.icon name="hero-command-line" class="size-5" />
                </span>
                <div class="min-w-0">
                  <div class="flex flex-wrap items-center gap-2">
                    <h2 class="truncate font-mono text-base font-semibold text-td-ink">
                      {integration.namespace}
                    </h2>
                    <.td_badge tone="neutral" label={role_label(integration.role)} />
                    <.td_badge
                      tone={if integration.active, do: "success", else: "warning"}
                      label={if integration.active, do: "Active", else: "Disabled"}
                    />
                  </div>
                  <p class="mt-1 text-sm text-td-ink-2">
                    {length(integration.grants)} permissions · {length(integration.site_ids)} {if length(
                                                                                                    integration.site_ids
                                                                                                  ) ==
                                                                                                    1,
                                                                                                  do:
                                                                                                    "site",
                                                                                                  else:
                                                                                                    "sites"}
                  </p>
                </div>
              </div>
            </header>

            <div class="grid gap-6 px-5 py-5 sm:px-6 lg:grid-cols-[minmax(0,0.8fr)_minmax(360px,1.2fr)] lg:gap-10 lg:py-6">
              <section aria-labelledby={"sites-heading-#{integration.id}"}>
                <div class="mb-3 flex items-center gap-2">
                  <.icon name="hero-map-pin" class="size-4 text-td-ink-3" />
                  <h3
                    id={"sites-heading-#{integration.id}"}
                    class="text-xs font-semibold uppercase tracking-[0.12em] text-td-ink-2"
                  >
                    Authorized sites
                  </h3>
                </div>
                <p class="text-sm leading-6 text-td-ink">
                  {integration.site_ids
                  |> Enum.map(&Map.get(@site_names, &1, "Site #{&1}"))
                  |> Enum.join(", ")}
                </p>
              </section>

              <section aria-labelledby={"keys-heading-#{integration.id}"}>
                <div class="mb-3 flex items-center gap-2">
                  <.icon name="hero-key" class="size-4 text-td-ink-3" />
                  <h3
                    id={"keys-heading-#{integration.id}"}
                    class="text-xs font-semibold uppercase tracking-[0.12em] text-td-ink-2"
                  >
                    API keys
                  </h3>
                </div>
                <div class="flex flex-col gap-2">
                  <p
                    :if={integration.credentials == []}
                    class="rounded-xl border border-dashed border-td-hairline bg-td-wash px-4 py-4 text-sm text-td-ink-2"
                  >
                    No active keys. Generate one to connect this integration.
                  </p>
                  <div
                    :for={credential <- integration.credentials}
                    id={"credential-#{credential.id}"}
                    class="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-td-hairline bg-td-wash px-4 py-3"
                  >
                    <div class="min-w-0">
                      <code class="block truncate font-mono text-[13px] font-medium text-td-ink">
                        {String.slice(Admin.key_prefix(credential), 0, 16)}…
                      </code>
                      <p class="mt-1 text-xs text-td-ink-2">
                        Created {Calendar.strftime(credential.inserted_at, "%d %b %Y")}
                      </p>
                    </div>
                    <button
                      id={"revoke-#{credential.id}"}
                      type="button"
                      phx-click="request_revoke"
                      phx-value-id={credential.id}
                      class="rounded-lg px-3 py-1.5 text-xs font-semibold text-td-danger transition hover:bg-td-danger-tint focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-td-danger"
                    >
                      Revoke
                    </button>
                  </div>
                </div>
              </section>
            </div>

            <footer class="flex flex-wrap items-center justify-end gap-2 border-t border-td-hairline bg-td-wash px-5 py-3.5 sm:px-6">
              <.td_button
                id={"webhooks-#{integration.id}"}
                variant="secondary"
                label="Webhooks"
                patch={~p"/org/partner-api/#{integration.id}/webhooks"}
              />
              <.td_button
                :if={integration.active}
                id={"issue-key-#{integration.id}"}
                variant="secondary"
                label="Generate key"
                phx-click="issue_key"
                phx-value-id={integration.id}
              />
              <.td_button
                id={"toggle-#{integration.id}"}
                variant={if integration.active, do: "danger", else: "secondary"}
                label={if integration.active, do: "Disable", else: "Enable"}
                phx-click="toggle_active"
                phx-value-id={integration.id}
              />
            </footer>
          </article>
        </div>
      <% end %>
    </div>
    """
  end

  defp docs(assigns) do
    ~H"""
    <div id="partner-api-docs" class="px-4 py-6 sm:px-6 lg:px-8 lg:py-8">
      <div class="mx-auto grid max-w-[1480px] gap-8 lg:grid-cols-[240px_minmax(0,1fr)] xl:gap-10">
        <aside class="hidden lg:block" aria-label="Documentation navigation">
          <nav class="sticky top-6 rounded-xl border border-td-hairline bg-td-raised p-3 text-sm">
            <p class="px-3 pb-2 pt-1 text-[11px] font-semibold uppercase tracking-[0.14em] text-td-ink-3">
              On this page
            </p>
            <a
              href="#quickstart"
              class="flex items-center gap-2 rounded-lg bg-td-accent-tint px-3 py-2 font-medium text-td-accent transition hover:bg-td-hover"
            >
              <.icon name="hero-rocket-launch" class="size-4" /> Quickstart
            </a>
            <a
              :for={section <- @sections}
              href={"#" <> section.id}
              class="mt-0.5 block rounded-lg px-3 py-2 leading-snug text-td-ink-2 transition hover:bg-td-hover hover:text-td-ink"
            >
              {section.title}
            </a>
            <a
              href="#errors"
              class="mt-0.5 block rounded-lg px-3 py-2 text-td-ink-2 transition hover:bg-td-hover hover:text-td-ink"
            >
              Errors
            </a>
          </nav>
        </aside>

        <div class="flex min-w-0 flex-col gap-12">
          <section
            id="quickstart"
            class="overflow-hidden rounded-2xl border border-td-hairline bg-td-raised"
          >
            <div class="border-b border-td-hairline bg-td-accent-tint px-5 py-5 sm:px-7">
              <div class="flex items-center gap-3">
                <span class="flex size-10 items-center justify-center rounded-xl bg-td-accent text-td-on-accent">
                  <.icon name="hero-rocket-launch" class="size-5" />
                </span>
                <div>
                  <h2 class="text-xl font-semibold tracking-tight text-td-ink">Quickstart</h2>
                  <p class="mt-0.5 text-sm text-td-ink-2">
                    Make your first authenticated request in three steps.
                  </p>
                </div>
              </div>
            </div>
            <div class="flex flex-col gap-5 p-5 sm:p-7">
              <div class="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-td-hairline bg-td-wash px-4 py-3 text-sm">
                <span class="text-td-ink-2">Shareable documentation for developers who do not have portal access.</span>
                <a href={~p"/developers"} class="font-semibold text-td-accent underline">Open public documentation</a>
              </div>
              <ol class="grid gap-3 text-sm text-td-ink md:grid-cols-3">
                <li>
                  <span class="mb-2 flex size-6 items-center justify-center rounded-full bg-td-accent-tint text-xs font-semibold text-td-accent">1</span>
                  Create an integration under
                  <.link patch={~p"/org/partner-api"} class="font-medium underline">Integrations and keys</.link>
                  and copy its key.
                </li>
                <li>
                  <span class="mb-2 flex size-6 items-center justify-center rounded-full bg-td-accent-tint text-xs font-semibold text-td-accent">2</span>
                  Send every request over HTTPS with the key as a bearer token.
                </li>
                <li>
                  <span class="mb-2 flex size-6 items-center justify-center rounded-full bg-td-accent-tint text-xs font-semibold text-td-accent">3</span>
                  Send an <code class="font-mono">Idempotency-Key</code>
                  header on every POST, and reuse it when retrying the same request.
                </li>
              </ol>
              <div class="flex flex-wrap items-center gap-2 rounded-xl border border-td-hairline bg-td-wash px-3 py-2.5">
                <span class="text-xs font-semibold uppercase tracking-wide text-td-ink-2">Base URL</span>
                <code
                  id="base-url"
                  class="min-w-0 flex-1 break-all font-mono text-[13px] font-medium text-td-ink"
                >{@base_url}</code>
                <button
                  id="copy-base-url"
                  type="button"
                  phx-hook=".CopyText"
                  data-target="base-url"
                  class="rounded-md px-2 py-1 text-[13px] font-semibold text-td-accent transition hover:bg-td-accent-tint"
                >
                  Copy
                </button>
              </div>
              <pre class="overflow-x-auto whitespace-pre-wrap break-words rounded-xl bg-zinc-950 p-4 font-mono text-[13px] leading-6 text-zinc-100 shadow-inner">{"curl #{@base_url}/me \\\n  -H \"Authorization: Bearer $TD_API_KEY\""}</pre>
              <p class="rounded-xl bg-td-info-tint px-4 py-3 text-sm leading-6 text-td-ink ring-1 ring-inset ring-td-info-line">
                Identifiers (GTIN, GLN, serial, SSCC) are always strings, so keep leading zeros. Times are ISO 8601 with an offset.
                Lists are paged: pass <code class="font-mono">next_cursor</code>
                back as <code class="font-mono">?cursor=</code>.
                Slow operations return <code class="font-mono">202</code>
                and a <code class="font-mono">Location</code>
                to poll.
              </p>
            </div>
          </section>

          <section :for={section <- @sections} id={section.id} class="flex scroll-mt-6 flex-col gap-4">
            <div class="border-b border-td-hairline pb-4">
              <h2 class="text-xl font-semibold tracking-tight text-td-ink">{section.title}</h2>
              <p class="mt-1 max-w-3xl text-sm leading-6 text-td-ink-2">{section.intro}</p>
            </div>

            <article
              :for={endpoint <- section.endpoints}
              id={PartnerApiDocs.anchor(endpoint)}
              class="overflow-hidden rounded-xl border border-td-hairline bg-td-raised transition duration-200 hover:border-td-selected"
            >
              <div class="flex flex-wrap items-center gap-2 border-b border-td-hairline bg-td-wash px-4 py-3.5 sm:px-5">
                <span class={[
                  "inline-flex min-w-14 justify-center rounded-md px-2 py-1 font-mono text-[11px] font-bold tracking-wide ring-1 ring-inset",
                  method_class(endpoint.method)
                ]}>
                  {endpoint.method}
                </span>
                <code class="break-all font-mono text-[14px] font-semibold text-td-ink">{endpoint.path}</code>
                <span class="ml-auto flex flex-wrap justify-end gap-1.5">
                  <span
                    :if={endpoint.grant}
                    class="rounded-full bg-td-surface px-2.5 py-1 font-mono text-[10px] text-td-ink-2 ring-1 ring-inset ring-td-hairline"
                  >
                    {endpoint.grant}
                  </span>
                  <span
                    :if={endpoint.roles == [:manufacturer] or endpoint.roles == [:distributor]}
                    class="rounded-full bg-td-info-tint px-2.5 py-1 text-[10px] font-medium text-td-info ring-1 ring-inset ring-td-info-line"
                  >
                    {endpoint.roles |> hd() |> role_label()} only
                  </span>
                </span>
              </div>
              <div class="flex flex-col gap-4 p-4 sm:p-5">
                <p class="max-w-4xl text-sm leading-6 text-td-ink">{endpoint.summary}</p>
                <div
                  :if={endpoint.request || endpoint.response}
                  class={["grid gap-3", endpoint.request && endpoint.response && "xl:grid-cols-2"]}
                >
                  <div :if={endpoint.request} class="min-w-0">
                    <p class="mb-1.5 text-[11px] font-semibold uppercase tracking-[0.12em] text-td-ink-2">
                      Request body
                    </p>
                    <pre class="overflow-x-auto whitespace-pre-wrap break-words rounded-xl bg-zinc-950 p-4 font-mono text-[12px] leading-5 text-zinc-100 shadow-inner">{endpoint.request}</pre>
                  </div>
                  <div :if={endpoint.response} class="min-w-0">
                    <p class="mb-1.5 text-[11px] font-semibold uppercase tracking-[0.12em] text-td-ink-2">
                      Response
                    </p>
                    <pre class="overflow-x-auto whitespace-pre-wrap break-words rounded-xl bg-zinc-950 p-4 font-mono text-[12px] leading-5 text-zinc-100 shadow-inner">{endpoint.response}</pre>
                  </div>
                </div>
              </div>
            </article>
          </section>

          <section id="webhook-guide" class="td-card flex flex-col gap-4 p-6">
            <h2 class="text-lg font-semibold">Receiving webhooks</h2>
            <ul class="flex list-disc flex-col gap-1 pl-5 text-sm text-td-ink">
              <li>Reply with any 2xx within 10 seconds; do slow work after replying.</li>
              <li>
                Anything else is retried with backoff for about 20 hours, then marked failed. You can redeliver it.
              </li>
              <li>
                Delivery is at least once: deduplicate on the envelope <code class="font-mono">id</code>.
              </li>
              <li>
                Order is not guaranteed: use <code class="font-mono">created_at</code>
                and re-read the resource when it matters.
              </li>
            </ul>
            <div class="grid gap-3 xl:grid-cols-2">
              <pre class="overflow-x-auto whitespace-pre-wrap break-words rounded-xl bg-zinc-950 p-4 font-mono text-[12px] leading-5 text-zinc-100">{PartnerApiDocs.webhook_example()}</pre>
              <pre class="overflow-x-auto whitespace-pre-wrap break-words rounded-xl bg-zinc-950 p-4 font-mono text-[12px] leading-5 text-zinc-100">{PartnerApiDocs.verify_example()}</pre>
            </div>
          </section>

          <section id="errors" class="flex flex-col gap-4">
            <div>
              <h2 class="text-lg font-semibold">Errors</h2>
              <p class="td-note">
                Every error has the same shape; quote request_id when contacting support.
              </p>
            </div>
            <pre class="overflow-x-auto whitespace-pre-wrap break-words rounded-xl bg-zinc-950 p-4 font-mono text-[12px] leading-5 text-zinc-100">{~s({"error": {"code": "validation_failed", "message": "The request failed validation.",\n  "request_id": "F1x…", "details": {"fields": {"lines.0.gtin": "Use a valid GTIN."}}}})}</pre>
            <div class="td-card">
              <div class="td-table">
                <table class="td-rows">
                  <thead>
                    <tr>
                      <th>HTTP</th><th>Code</th><th>Meaning</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={{status, code, meaning} <- PartnerApiDocs.errors()}>
                      <td class="font-mono">{status}</td>
                      <td class="font-mono text-[12px]">{code}</td>
                      <td class="td-note">{meaning}</td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>
          </section>
        </div>
      </div>
    </div>
    """
  end
end
