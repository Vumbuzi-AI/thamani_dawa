defmodule ThamaniDawaWeb.PartnerApiLive do
  @moduledoc """
  Organization self-service for the Partner API: create integrations, issue
  and revoke keys, and read the API reference. Requires `:integrations_manage`.
  """

  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.TokenUsageComponents, only: [token_usage_card: 1]

  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.{Admin, Integration}
  alias ThamaniDawaWeb.{PartnerApiDocs, TimeFormat, TokenUsageComponents}

  @tabs [
    {"keys", "Integrations and keys"},
    {"start", "Getting started"},
    {"permissions", "Permissions"},
    {"usage", "Usage and billing"}
  ]

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope
    roles = Admin.available_roles(scope)

    {:ok,
     socket
     |> assign(:page_title, "Partner API")
     |> assign(:roles, roles)
     |> assign(:base_url, PartnerApiDocs.base_url())
     |> assign(:tabs, @tabs)
     |> assign(:tab, "keys")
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

  def handle_params(params, _url, socket) do
    tab = if params["tab"] in Enum.map(@tabs, &elem(&1, 0)), do: params["tab"], else: "keys"
    {:noreply, assign(socket, :tab, tab)}
  end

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
        subtitle="Let your ERP, warehouse system or other software talk to Thamani Dawa directly, without anyone retyping data into the portal."
      >
        <:actions>
          <.td_button
            id="open-manual"
            variant="secondary"
            label="Read the guide"
            glyph="book-open"
            navigate={~p"/org/manual" <> "#manual-partner-api"}
          />
          <.td_button
            :if={@roles != []}
            id="new-integration"
            variant="primary"
            label="New integration"
            glyph="plus"
            patch={~p"/org/partner-api/new"}
          />
        </:actions>

        <:tabs>
          <.td_tab
            :for={{tab, label} <- @tabs}
            id={"tab-#{tab}"}
            label={label}
            count={if tab == "keys", do: length(@integrations), else: 0}
            active={@tab == tab}
            patch={~p"/org/partner-api?#{[tab: tab]}"}
          />
          <.td_tab id="tab-docs" label="API reference ↗" href="/docs/reference" />
        </:tabs>

        <div class="td-partner">
          <%= case @tab do %>
            <% "start" -> %>
              {getting_started(assigns)}
            <% "permissions" -> %>
              {permissions(assigns)}
            <% "usage" -> %>
              {usage(assigns)}
            <% _ -> %>
              {keys(assigns)}
          <% end %>
        </div>
      </.td_list_page>

      <.td_modal
        :if={@live_action == :new}
        id="integration-form-modal"
        class="is-tall"
        width={680}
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
            <p class="td-note">
              One integration per connected system. It gets its own keys, sites and permissions,
              so you can switch one system off without touching the others.
            </p>
            <.td_input
              field={@form[:namespace]}
              label="Name"
              hint="A short name for the system you are connecting. Lowercase letters, digits, - and _. For example sap-erp or wms."
              required
            />
            <.td_select
              field={@form[:role]}
              label="Acts as"
              options={Enum.map(@roles, &{role_label(&1), &1})}
            />
            <p class="td-note -mt-2">
              Which side of your business the system works for. This decides which permissions it can have.
            </p>
            <input type="hidden" name="integration[site_ids][]" value="" />
            <fieldset class="td-fieldset">
              <legend class="td-field-label">Sites it may act from</legend>
              <p class="td-note">The system can only see and move stock at the sites you tick.</p>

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
                  /> <span>{site.name} <span class="td-note td-mono">{site.gln}</span></span>
                </label>
              </div>

              <p :for={{msg, _} <- @form[:site_ids].errors} class="td-field-error">{msg}</p>
            </fieldset>
            <input type="hidden" name="integration[grants][]" value="" />
            <fieldset class="td-fieldset">
              <legend class="td-field-label">What it may do</legend>
              <p class="td-note">
                Everything is ticked by default. Untick what the system does not need.
              </p>

              <div :for={{group, grants} <- group_grants(@form_grants)} class="td-partner-grant-group">
                <p class="td-partner-grant-group-title">{group}</p>
                <label :for={grant <- grants} class="td-check td-partner-grant-check">
                  <input
                    type="checkbox"
                    name="integration[grants][]"
                    value={grant}
                    checked={checked?(@form, :grants, grant)}
                  />
                  <span>
                    {grant_title(grant)}
                    <span class="td-sub">{grant_description(grant)}</span>
                  </span>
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
          <div class="td-partner-issued">
            <p class="td-partner-callout is-warning">
              Copy this key now. It is shown only once and cannot be recovered; if lost, generate a new one and revoke this one.
            </p>

            <div class="td-partner-token">
              <code id="issued-token" class="td-mono">{@issued.token}</code>
              <.td_button
                id="copy-issued-token"
                type="button"
                variant="secondary"
                label="Copy"
                phx-hook=".CopyText"
                data-target="issued-token"
              />
            </div>

            <p class="td-note">
              Give it to the developer setting up your system. They send it as
              <code class="td-mono">Authorization: Bearer &lt;key&gt;</code>
              over HTTPS to <code class="td-mono">{@base_url}</code>.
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
                const label = this.el.querySelector("span") || this.el
                const text = label.innerText
                label.innerText = "Copied"
                setTimeout(() => { label.innerText = text }, 1500)
              })
            })
          }
        }
      </script>
    </Layouts.org_shell>
    """
  end

  defp test_mode_bar(assigns) do
    ~H"""
    <section id="partner-test-mode" class={["td-partner-mode", @test_mode && "is-on"]}>
      <div class="td-partner-mode-text">
        <div class="td-partner-mode-title">
          <h2>Test mode</h2>
          <.td_badge
            tone={if @test_mode, do: "info", else: "neutral"}
            label={if @test_mode, do: "On", else: "Off"}
          />
        </div>
        <p>
          <%= if @test_mode do %>
            Every call for your account is a practice call, live keys included. Changes are checked and simulated; nothing is saved, sent to GS1 Kenya or charged.
          <% else %>
            Turn on while your developers are building, so no call can change real data, whichever key it uses. Only your account is affected.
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
    """
  end

  defp keys(assigns) do
    ~H"""
    {test_mode_bar(assigns)}

    <%= if @integrations == [] do %>
      <div class="td-partner-panel">
        <.td_empty
          id="integrations-empty"
          icon="key"
          title="No integrations yet"
          hint="Create one per connected system, for example your ERP. Each gets its own keys and permissions."
        />
        <ol class="td-manual-flow td-partner-flow" aria-label="How to connect a system">
          <li :for={{step, n} <- Enum.with_index(setup_steps(), 1)}>
            <span class="td-manual-flow-num">{n}</span>
            <span class="td-manual-flow-text">{step}</span>
          </li>
        </ol>
      </div>
    <% else %>
      <div id="integrations" class="td-partner-list">
        <article
          :for={integration <- @integrations}
          id={"integration-#{integration.id}"}
          class="td-partner-panel"
        >
          <header class="td-partner-head">
            <div class="td-partner-head-title">
              <h2 class="td-mono">{integration.namespace}</h2>
              <.td_badge tone="neutral" label={role_label(integration.role)} />
              <.td_badge
                tone={if integration.active, do: "success", else: "warning"}
                label={if integration.active, do: "Active", else: "Disabled"}
              />
            </div>
            <div class="td-header-actions">
              <.td_button
                id={"webhooks-#{integration.id}"}
                variant="secondary"
                label="Webhooks"
                glyph="bell"
                navigate={~p"/org/partner-api/#{integration.id}/webhooks"}
              />
              <.td_button
                id={"toggle-#{integration.id}"}
                variant={if integration.active, do: "danger", else: "secondary"}
                label={if integration.active, do: "Disable", else: "Enable"}
                phx-click="toggle_active"
                phx-value-id={integration.id}
              />
            </div>
          </header>

          <dl class="td-partner-facts">
            <div>
              <dt>Sites</dt>
              <dd>
                {integration.site_ids
                |> Enum.map(&Map.get(@site_names, &1, "Site #{&1}"))
                |> Enum.join(", ")}
              </dd>
            </div>
            <div>
              <dt>Permissions</dt>
              <dd>
                {integration.grants |> Enum.map(&grant_title/1) |> Enum.join(", ")}
              </dd>
            </div>
          </dl>

          <div class="td-partner-keys-head">
            <h3>API keys</h3>
            <div class="td-header-actions">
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
            </div>
          </div>

          <div class="td-list-table">
            <table class="td-rows">
              <thead>
                <tr>
                  <th>Key</th>
                  <th>Type</th>
                  <th>Created</th>
                  <th>Last 30 days</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :if={integration.credentials == []}>
                  <td colspan="5" class="td-sub">
                    No active keys. Generate a test key to start building.
                  </td>
                </tr>
                <tr :for={credential <- integration.credentials} id={"credential-#{credential.id}"}>
                  <td class="td-mono">{String.slice(Admin.key_prefix(credential), 0, 20)}…</td>
                  <td>
                    <.td_badge tone={mode_tone(credential.mode)} label={mode_label(credential.mode)} />
                  </td>
                  <td>
                    {TimeFormat.date(credential.inserted_at)}
                    <span class="td-sub">
                      {if credential.last_used_at,
                        do: "Last used #{TimeFormat.date(credential.last_used_at)}",
                        else: "Never used"}
                    </span>
                  </td>
                  <td id={"usage-#{credential.id}"} class="is-wrap">
                    {usage_line(@usage, credential)}
                  </td>
                  <td class="td-row-actions">
                    <.td_button
                      id={"revoke-#{credential.id}"}
                      variant="danger"
                      label="Revoke"
                      phx-click="request_revoke"
                      phx-value-id={credential.id}
                    />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </article>
      </div>
    <% end %>
    """
  end

  defp getting_started(assigns) do
    ~H"""
    <div id="partner-getting-started" class="td-partner-list">
      <section class="td-partner-panel">
        <.td_card_header
          title="What the Partner API is"
          subtitle="A secure way for your own software to read and update Thamani Dawa, the same data your team sees in the portal."
        />
        <div class="td-partner-body">
          <p>
            Use it when you already run an ERP (such as SAP, Odoo or Sage) or a warehouse system and
            want orders, shipments, receipts and stock to flow between it and Thamani Dawa automatically.
            You do not need it to use the portal or the mobile app.
          </p>
          <ol class="td-manual-flow td-partner-flow" aria-label="How to connect a system">
            <li :for={{step, n} <- Enum.with_index(setup_steps(), 1)}>
              <span class="td-manual-flow-num">{n}</span>
              <span class="td-manual-flow-text">{step}</span>
            </li>
          </ol>
        </div>
      </section>

      <section class="td-partner-panel">
        <.td_card_header title="Words you will see on this page" />
        <div class="td-partner-body">
          <dl class="td-manual-terms">
            <div :for={{term, meaning} <- glossary(@base_url)}>
              <dt>{term}</dt>
              <dd>{meaning}</dd>
            </div>
          </dl>
        </div>
      </section>

      <section class="td-partner-panel">
        <.td_card_header title="Test key or live key?" />
        <div class="td-partner-compare">
          <div>
            <.td_badge tone="info" label="Test" />
            <p>
              Starts with <code class="td-mono">td_test_</code>. Reads your real products, sites and
              shipments, but anything it creates or changes is only checked and simulated. Nothing is
              saved, sent to GS1 Kenya or charged. Use it while your system is being built.
            </p>
          </div>
          <div>
            <.td_badge tone="success" label="Live" />
            <p>
              Starts with <code class="td-mono">td_live_</code>. Everything it does is real and uses
              your GS1 tokens. Generate one only when a full test shipment has worked end to end.
            </p>
          </div>
        </div>
      </section>
    </div>
    """
  end

  defp permissions(assigns) do
    assigns = assign(assigns, :all_grants, all_grants(assigns.roles))

    ~H"""
    <div id="partner-permissions" class="td-partner-list">
      <p class="td-partner-intro">
        Each integration only gets the permissions you tick when you create it. Give a system the
        least it needs: a stock-reporting tool only needs to read, not dispatch.
      </p>
      <section :for={{group, grants} <- group_grants(@all_grants)} class="td-partner-panel">
        <.td_card_header title={group} />
        <div class="td-list-table td-partner-grants">
          <table class="td-rows">
            <thead>
              <tr>
                <th>Permission</th>
                <th>What it allows</th>
                <th>Available to</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={grant <- grants} id={"grant-#{String.replace(grant, ":", "-")}"}>
                <td>
                  {grant_title(grant)} <span class="td-mono td-sub">{grant}</span>
                </td>
                <td class="is-wrap">{grant_description(grant)}</td>
                <td>{grant_roles(grant, @roles)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </div>
    """
  end

  defp usage(assigns) do
    ~H"""
    <div id="partner-usage" class="td-partner-list">
      <p class="td-partner-intro">
        Only live keys use GS1 tokens, for example when issuing serials or SSCCs. Test keys are never charged.
        Call counts per key are on Integrations and keys.
      </p>
      <.token_usage_card id="partner-token-usage" token_usage={@token_usage} />
    </div>
    """
  end

  defp setup_steps do
    [
      "Create an integration for the system you are connecting, and choose its sites and permissions.",
      "Copy the test key shown once and give it to your developer, with the API reference.",
      "Your developer builds and tests against your real data. Nothing they do with a test key is saved.",
      "When a full test shipment works, generate a live key and swap it in. Revoke the test key if no longer needed."
    ]
  end

  defp glossary(base_url) do
    [
      {"Integration",
       "One connected system, such as your ERP. It has a name, the sites it may act from, and permissions."},
      {"API key",
       "A secret password your system sends with every request. Shown once. Keep it on a server, never in a browser or email."},
      {"Permissions",
       "What the integration may do, such as read stock or dispatch shipments. See the Permissions tab."},
      {"Test mode",
       "A switch for your whole account that turns every call into a practice call, even with a live key."},
      {"Webhooks",
       "Messages Thamani Dawa sends to your system when something happens, such as a shipment being dispatched."},
      {"JSON", "The text format your system sends and receives. Your developer will know it."},
      {"Base address", "Where your system sends requests: #{base_url}"}
    ]
  end

  defp grant_title(grant), do: grant |> Integration.grant_info() |> elem(1)
  defp grant_description(grant), do: grant |> Integration.grant_info() |> elem(2)

  @group_order ["General", "Orders", "Shipments", "Warehouse", "Production"]

  defp group_grants(grants) do
    grants
    |> Enum.group_by(&elem(Integration.grant_info(&1), 0))
    |> Enum.sort_by(fn {group, _} -> Enum.find_index(@group_order, &(&1 == group)) || 99 end)
  end

  defp all_grants(roles),
    do: roles |> Enum.flat_map(&Integration.allowed_grants/1) |> Enum.uniq()

  defp grant_roles(grant, roles) do
    roles
    |> Enum.filter(&(grant in Integration.allowed_grants(&1)))
    |> Enum.map_join(", ", &role_label/1)
  end
end
