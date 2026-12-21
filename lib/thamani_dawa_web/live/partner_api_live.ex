defmodule ThamaniDawaWeb.PartnerApiLive do
  @moduledoc """
  Organization self-service for the Partner API: create integrations, issue
  and revoke keys, and read the API reference. Requires `:integrations_manage`.
  """

  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.TokenUsageComponents, only: [token_usage_card: 1]

  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.{Admin, Integration}
  alias ThamaniDawaWeb.{PartnerApiDocs, TokenUsageComponents}

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    roles = Admin.available_roles(scope)

    {:ok,
     socket
     |> assign(:page_title, "Partner API")
     |> assign(:roles, roles)
     |> assign(:base_url, PartnerApiDocs.base_url())
     |> assign(:issued, nil)
     |> assign(:revoking, nil)
     |> assign(:token_usage, nil)
     |> assign(:test_mode, Admin.test_mode?(scope))
     |> load_integrations()
     |> load_token_usage()}
  end

  def handle_params(_params, _url, %{assigns: %{live_action: :new}} = socket) do
    role = List.first(socket.assigns.roles)
    {:noreply, put_form(socket, %{"role" => role && Atom.to_string(role)}, true)}
  end

  # The reference lives in the shared docs site (search, one page per endpoint).
  def handle_params(_params, _url, %{assigns: %{live_action: :docs}} = socket),
    do: {:noreply, redirect(socket, to: "/docs/reference")}

  def handle_params(_params, _url, socket), do: {:noreply, socket}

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
         |> issue(integration, :test)
         |> push_patch(to: ~p"/org/partner-api")}

      {:error, changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  def handle_event("issue_key", %{"id" => id} = params, socket) do
    mode = if params["mode"] == "live", do: :live, else: :test

    with {:ok, integration} <- Admin.get_integration(socket.assigns.current_scope, id) do
      {:noreply, socket |> issue(integration, mode) |> load_integrations()}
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

  def handle_event("toggle_test_mode", _params, socket) do
    on? = not socket.assigns.test_mode

    case Admin.set_test_mode(socket.assigns.current_scope, on?) do
      {:ok, _organization} ->
        message =
          if on?,
            do: "Test mode is on. Every Partner API call is now a test call.",
            else: "Test mode is off. Live keys act for real again."

        {:noreply, socket |> assign(:test_mode, on?) |> put_flash(:info, message)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not change test mode.")}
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

  defp issue(socket, integration, mode) do
    case Admin.issue_credential(socket.assigns.current_scope, integration, mode) do
      {:ok, token} ->
        assign(socket, :issued, %{namespace: integration.namespace, token: token, mode: mode})

      {:error, :test_mode} ->
        put_flash(socket, :error, "Turn off test mode to generate a live key.")

      {:error, _} ->
        put_flash(socket, :error, "A key cannot be issued for a disabled integration.")
    end
  end

  defp load_integrations(socket) do
    scope = socket.assigns.current_scope
    integrations = Admin.list_integrations(scope)

    site_names =
      for role <- socket.assigns.roles,
          site <- Admin.eligible_sites(scope, role),
          into: %{},
          do: {site.id, site.name}

    credential_ids = for i <- integrations, c <- i.credentials, do: c.id
    since = DateTime.add(DateTime.utc_now(:second), -30, :day)

    socket
    |> assign(:integrations, integrations)
    |> assign(:site_names, site_names)
    |> assign(:usage, Partners.usage_by_credential(credential_ids, since))
  end

  defp load_token_usage(socket) do
    if connected?(socket) do
      organization_id = socket.assigns.current_scope.organization_id

      socket
      |> assign(:token_usage, :loading)
      |> start_async(:token_usage, fn -> TokenUsageComponents.fetch(organization_id) end)
    else
      socket
    end
  end

  def handle_async(:token_usage, {:ok, result}, socket),
    do: {:noreply, assign(socket, :token_usage, result)}

  def handle_async(:token_usage, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :token_usage, {:error, :unavailable})}

  defp mode_label(:test), do: "Test"
  defp mode_label(_live), do: "Live"

  defp mode_tone(:test), do: "info"
  defp mode_tone(_live), do: "success"

  defp usage_line(usage, credential) do
    case Map.get(usage, credential.id) do
      nil ->
        "No calls in the last 30 days"

      %{total: total, writes: writes, errors: errors} ->
        "#{number(total)} #{if total == 1, do: "call", else: "calls"} in 30 days · #{number(writes)} #{if writes == 1, do: "change", else: "changes"} · #{number(errors)} failed"
    end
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
            :if={@roles != []}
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
            active
            phx-click={JS.patch(~p"/org/partner-api")}
          />
          <.td_tab
            id="tab-docs"
            label="Documentation"
            href="/docs/reference"
          />
        </nav>

        {keys(assigns)}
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
            /> <input type="hidden" name="integration[site_ids][]" value="" />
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
                  /> <span>{site.name} <span class="td-note font-mono">{site.gln}</span></span>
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
                  /> <span class="font-mono text-[13px]">{grant}</span>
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
            label="Create and generate test key"
            form="integration-form"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@issued}
        id="issued-key-modal"
        width={600}
        show
        title={"New #{String.downcase(mode_label(@issued.mode))} key for #{@issued.namespace}"}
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
              Send it as <code class="font-mono">Authorization: Bearer &lt;key&gt;</code>
              over HTTPS to <code class="font-mono">{@base_url}</code>.
            </p>

            <p :if={@issued.mode == :test} class="td-note" id="issued-test-note">
              This is a test key. It reads your real data, but anything it creates or changes is only
              checked and simulated: nothing is saved, sent to GS1 Kenya or charged.
            </p>

            <p :if={@issued.mode == :live} class="td-note" id="issued-live-note">
              This is a live key. Everything it does is real and uses your GS1 tokens.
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
      <section
        id="partner-test-mode"
        class="mx-auto mb-5 flex max-w-[1480px] flex-wrap items-center justify-between gap-4 rounded-2xl border border-td-hairline bg-td-raised px-5 py-4 sm:px-6"
      >
        <div class="min-w-0">
          <div class="flex flex-wrap items-center gap-2">
            <h2 class="text-base font-medium text-td-ink">Test mode</h2>
            <.td_badge
              tone={if @test_mode, do: "info", else: "neutral"}
              label={if @test_mode, do: "On", else: "Off"}
            />
          </div>
          <p class="mt-1 text-sm text-td-ink-2">
            <%= if @test_mode do %>
              Every call for your account is a test call, live keys included. Changes are checked and simulated, nothing is saved, sent to GS1 Kenya or charged.
            <% else %>
              Turn on to make every call for your account a test call, whichever key it uses. Only your account is affected.
            <% end %>
          </p>
        </div>
        <.td_button
          id="toggle-test-mode"
          variant="secondary"
          label={if @test_mode, do: "Turn off test mode", else: "Turn on test mode"}
          phx-click="toggle_test_mode"
        />
      </section>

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
                    {number(length(integration.grants))} permissions · {number(
                      length(integration.site_ids)
                    )} {if length(integration.site_ids) ==
                             1,
                           do: "site",
                           else: "sites"}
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
                      <div class="flex items-center gap-2">
                        <.td_badge
                          tone={mode_tone(credential.mode)}
                          label={mode_label(credential.mode)}
                        />
                        <code class="block truncate font-mono text-[13px] font-medium text-td-ink">
                          {String.slice(Admin.key_prefix(credential), 0, 20)}…
                        </code>
                      </div>

                      <p class="mt-1 text-xs text-td-ink-2">
                        Created {Calendar.strftime(credential.inserted_at, "%d %b %Y")} · {if credential.last_used_at,
                          do:
                            "last used #{Calendar.strftime(credential.last_used_at, "%d %b %Y %H:%M")}",
                          else: "never used"}
                      </p>

                      <p id={"usage-#{credential.id}"} class="mt-0.5 text-xs text-td-ink-2">
                        {usage_line(@usage, credential)}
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
                navigate={~p"/org/partner-api/#{integration.id}/webhooks"}
              />
              <.td_button
                :if={integration.active}
                id={"issue-test-key-#{integration.id}"}
                variant="secondary"
                label="Generate test key"
                phx-click="issue_key"
                phx-value-id={integration.id}
                phx-value-mode="test"
              />
              <.td_button
                :if={integration.active and not @test_mode}
                id={"issue-live-key-#{integration.id}"}
                variant="primary"
                label="Generate live key"
                phx-click="issue_key"
                phx-value-id={integration.id}
                phx-value-mode="live"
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

      <div class="mx-auto mt-5 max-w-[1480px]">
        <.token_usage_card id="partner-token-usage" token_usage={@token_usage} />
        <p class="td-note mt-2">
          Only live keys use GS1 tokens. Test keys are never charged.
        </p>
      </div>
    </div>
    """
  end
end
