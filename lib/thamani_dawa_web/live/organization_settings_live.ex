defmodule ThamaniDawaWeb.OrganizationSettingsLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Grp
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.OrganizationGs1Prefix
  alias ThamaniDawaWeb.IntegrationKeys
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.Portals
  alias ThamaniDawaWeb.SerialisationBalance

  def mount(_params, _session, socket) do
    org_id = socket.assigns.current_scope.organization_id
    organization = Organizations.get_organization!(org_id)

    portal = resolve_portal(socket.assigns.current_scope)

    current_path =
      case portal do
        :organization -> ~p"/org/settings"
        :manufacturer -> ~p"/manufacturer/settings"
        :distributor -> ~p"/distributor/settings"
      end

    {:ok,
     socket
     |> assign(:page_title, "Organization settings")
     |> assign(:portal, portal)
     |> assign(:current_path, current_path)
     |> assign(:organization, organization)
     |> assign(:gln_check, :idle)
     |> assign(:gln_check_value, nil)
     |> assign(:syncing_prefixes?, false)
     |> SerialisationBalance.assign_defaults()
     |> IntegrationKeys.assign_defaults()
     |> assign(
       :form,
       to_form(Organizations.change_organization_settings(organization), as: :organization)
     )
     |> assign_gs1_prefixes()}
  end

  def handle_params(params, url, socket) do
    socket = assign_portal_from_url(socket, URI.parse(url).path)

    tab =
      case params["tab"] do
        "integrations" -> :integrations
        "billing" -> :billing
        _ -> :general
      end

    socket =
      if tab == :billing and is_nil(socket.assigns[:balance]),
        do: SerialisationBalance.load_async(socket),
        else: socket

    section = if params["section"] == "tnt", do: :tnt, else: :gs1

    {:noreply, socket |> assign(:tab, tab) |> assign(:section, section)}
  end

  attr :balance, :any, required: true
  attr :balance_refreshing?, :boolean, default: false
  attr :balance_refresh_error, :any, default: nil

  defp billing_tab(assigns) do
    assigns =
      assigns
      |> assign(:invoices_url, MemberApi.portal_url("/company/invoices"))
      |> assign(:plan_url, MemberApi.portal_url("/company/api/portal/serialisation_balance"))

    ~H"""
    <div class="td-pad is-account" id="settings-billing">
      <section class="td-card td-billing-card">
        <.td_card_header
          title="Serialisation balance"
          subtitle="Read from GS1 Kenya. Plans and invoices are managed on the GS1 Kenya portal."
        />
        <div class="td-billing-card-body">
          <%= case @balance do %>
            <% nil -> %>
              <div id="billing-loading" class="td-billing-state" role="status">
                <span class="td-billing-state-icon" aria-hidden="true">
                  <.td_icon name="spinner-gap" />
                </span>
                <span>Loading your balance…</span>
              </div>
            <% {:error, reason} -> %>
              <div id="billing-error" class="td-billing-state is-error" role="alert">
                <span class="td-billing-state-icon" aria-hidden="true">
                  <.td_icon name="warning-circle" />
                </span>
                <span>{SerialisationBalance.error_message(reason)}</span>
              </div>
            <% {:ok, balance} -> %>
              <p
                :if={@balance_refresh_error}
                id="billing-refresh-error"
                class="td-note mb-4"
                role="alert"
              >
                {SerialisationBalance.refresh_failure_note(@balance_refresh_error)}
              </p>
              <div class="td-billing-summary" id="billing-balance">
                <div class="td-billing-metric">
                  <span class="td-billing-metric-icon" aria-hidden="true">
                    <.td_icon name="receipt" />
                  </span>
                  <div class="td-kv">
                    <span class="td-kv-label">Current plan</span>
                    <span class="td-kv-value">
                      {SerialisationBalance.plan_label(balance.plan)}
                    </span>
                  </div>
                </div>

                <div class="td-billing-metric">
                  <span class="td-billing-metric-icon" aria-hidden="true">
                    <.td_icon name="pulse" />
                  </span>
                  <div class="td-kv">
                    <span class="td-kv-label">Account status</span>
                    <span class={[
                      "td-billing-status",
                      balance.status == "overdue" && "is-overdue"
                    ]}>
                      <span class="td-billing-status-dot" aria-hidden="true"></span>
                      {SerialisationBalance.status_label(balance.status)}
                    </span>
                  </div>
                </div>

                <div :if={balance.plan == "prepay"} class="td-billing-metric">
                  <span class="td-billing-metric-icon" aria-hidden="true">
                    <.td_icon name="stack" />
                  </span>
                  <div class="td-kv">
                    <span class="td-kv-label">Serials left</span>
                    <span class="td-kv-value is-number">
                      {SerialisationBalance.format(balance.remaining)}
                    </span>
                  </div>
                </div>

                <div class="td-billing-metric">
                  <span class="td-billing-metric-icon" aria-hidden="true">
                    <.td_icon name="barcode" />
                  </span>
                  <div class="td-kv">
                    <span class="td-kv-label">Serials generated</span>
                    <span class="td-kv-value is-number">
                      {SerialisationBalance.format(balance.generated)}
                    </span>
                  </div>
                </div>
              </div>
          <% end %>
          <div class="td-billing-footer">
            <p class="td-billing-portal-note">
              <span class="td-billing-portal-icon" aria-hidden="true">
                <.td_icon name="info" />
              </span>
              Sign in to the GS1 Kenya portal to view invoices or change your plan.
            </p>

            <div class="td-actions">
              <.td_button
                id="billing-refresh"
                label="Refresh"
                glyph="arrows-clockwise"
                phx-click="refresh_balance"
                phx-disable-with="Refreshing…"
                disabled={@balance_refreshing?}
              />
              <.td_button
                :if={@invoices_url}
                id="billing-invoices"
                label="View invoices"
                glyph="arrow-up-right"
                href={@invoices_url}
                target="_blank"
                rel="noopener noreferrer"
              />
              <.td_button
                :if={@plan_url}
                id="billing-plan"
                variant="primary"
                label="Manage balance"
                glyph="arrow-up-right"
                href={@plan_url}
                target="_blank"
                rel="noopener noreferrer"
              />
            </div>
          </div>
        </div>
      </section>
    </div>
    """
  end

  defp assign_portal_from_url(socket, "/distributor/settings" = path),
    do: assign(socket, portal: :distributor, current_path: path)

  defp assign_portal_from_url(socket, "/manufacturer/settings" = path),
    do: assign(socket, portal: :manufacturer, current_path: path)

  defp assign_portal_from_url(socket, _path), do: socket

  defp billing_tab?(portal, _scope) when portal in [:distributor, :manufacturer], do: true

  defp billing_tab?(:organization, scope),
    do: Portals.distributor_organization?(scope) or Portals.manufacturer_organization?(scope)

  defp billing_tab?(_portal, _scope), do: false

  defp resolve_portal(scope) do
    cond do
      Scope.admin?(scope) and is_nil(scope.current_site_id) ->
        :organization

      Scope.manufacturer_access?(scope) and Portals.manufacturer_organization?(scope) ->
        :manufacturer

      true ->
        :distributor
    end
  end

  def handle_event("refresh_balance", _params, socket),
    do: {:noreply, SerialisationBalance.refresh_async(socket)}

  def handle_event("validate", %{"organization" => params} = raw_params, socket) do
    changeset =
      socket.assigns.organization
      |> Organizations.change_organization_settings(params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:form, to_form(changeset, as: :organization))
     |> maybe_check_gln(raw_params, params)}
  end

  def handle_event("save", %{"organization" => params}, socket) do
    case Organizations.update_organization_settings(socket.assigns.organization, params) do
      {:ok, organization} ->
        {:noreply,
         socket
         |> put_flash(:info, "Organization settings saved.")
         |> assign(:organization, organization)
         |> apply_known_verifications(organization)
         |> assign(
           :form,
           to_form(Organizations.change_organization_settings(organization),
             as: :organization
           )
         )}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :organization))}
    end
  end

  def handle_event("set_manufacturer_epcis_mode", %{"mode" => mode}, socket)
      when mode in ["automatic", "manual"] and socket.assigns.portal == :manufacturer do
    case Organizations.update_manufacturer_epcis_mode(socket.assigns.organization, mode) do
      {:ok, organization} ->
        {:noreply,
         socket
         |> assign(:organization, organization)
         |> put_flash(
           :info,
           if(mode == "automatic",
             do: "Track & trace events will now be sent as each step happens.",
             else: "Track & trace events will now be sent when a batch is completed."
           )
         )}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Couldn't change how events are reported.")}
    end
  end

  def handle_event("set_submission_mode", %{"mode" => mode}, socket)
      when mode in ["automatic", "manual"] do
    case Organizations.update_epcis_submission_mode(socket.assigns.organization, mode) do
      {:ok, organization} ->
        {:noreply,
         socket
         |> assign(:organization, organization)
         |> put_flash(
           :info,
           if(mode == "automatic",
             do: "EPCIS events will now be sent to TNT automatically.",
             else: "EPCIS events will now wait as pending until you approve and send them."
           )
         )}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Couldn't update the EPCIS submission mode.")}
    end
  end

  def handle_event("sync_gs1_prefixes", _params, %{assigns: %{syncing_prefixes?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("sync_gs1_prefixes", _params, socket) do
    if LiveAuthorization.can?(socket, :integrations_manage) do
      organization = socket.assigns.organization

      {:noreply,
       socket
       |> assign(:syncing_prefixes?, true)
       |> assign(:prefix_sync_error, nil)
       |> start_async(:sync_prefixes, fn -> Organizations.sync_gs1_prefixes(organization) end)}
    else
      LiveAuthorization.deny(socket)
    end
  end

  def handle_event("set_primary_gs1_prefix", %{"id" => id}, socket) do
    case find_prefix(socket, id) do
      %OrganizationGs1Prefix{} = prefix ->
        {:ok, _updated} = Organizations.set_primary_gs1_prefix(prefix)

        {:noreply,
         socket
         |> put_flash(:info, "Primary GS1 company prefix updated.")
         |> assign_gs1_prefixes()}

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event(event, params, socket),
    do: IntegrationKeys.handle_event(event, params, socket)

  def handle_async(:serialisation_balance, result, socket),
    do: {:noreply, SerialisationBalance.assign_result(socket, result)}

  def handle_async(name, result, socket) when name in [:gs1_key_check, :tnt_key_check],
    do: IntegrationKeys.handle_async(name, result, socket)

  def handle_async(:sync_prefixes, {:ok, {:ok, count}}, socket) do
    {:noreply,
     socket
     |> assign(:syncing_prefixes?, false)
     |> assign_gs1_prefixes()
     |> put_flash(
       :info,
       "Synced #{count} GS1 company #{if count == 1, do: "prefix", else: "prefixes"}."
     )}
  end

  def handle_async(:sync_prefixes, {:ok, {:error, reason}}, socket),
    do: {:noreply, prefix_sync_failed(socket, reason)}

  def handle_async(:sync_prefixes, {:exit, _reason}, socket),
    do: {:noreply, prefix_sync_failed(socket, :unavailable)}

  def handle_async(:gln_lookup, {:ok, {:ok, :verified, licence}}, socket) do
    matched = {:matched, socket.assigns.gln_check_value, licensee_name(licence)}
    {:noreply, assign(socket, :gln_check, matched)}
  end

  def handle_async(:gln_lookup, {:ok, {:ok, :inactive, licence}}, socket) do
    inactive = {:inactive, socket.assigns.gln_check_value, licensee_name(licence)}
    {:noreply, assign(socket, :gln_check, inactive)}
  end

  def handle_async(:gln_lookup, {:ok, {:ok, :not_verified}}, socket) do
    {:noreply, assign(socket, :gln_check, :not_found)}
  end

  def handle_async(:gln_lookup, {:ok, {:error, _reason}}, socket) do
    {:noreply, assign(socket, :gln_check, :unavailable)}
  end

  def handle_async(:gln_lookup, {:exit, _reason}, socket) do
    {:noreply, assign(socket, :gln_check, :unavailable)}
  end

  defp maybe_check_gln(socket, raw_params, params) do
    if Map.get(raw_params, "_target") == ["organization", "gln"] do
      check_gln(socket, params)
    else
      socket
    end
  end

  defp check_gln(socket, params) do
    gln = params |> Map.get("gln", "") |> to_string() |> String.trim()

    cond do
      not Regex.match?(~r/^\d{13}$/, gln) ->
        assign(socket, :gln_check, :idle)

      not gln_check_digit_valid?(gln) ->
        assign(socket, :gln_check, :invalid_check_digit)

      true ->
        socket
        |> assign(:gln_check, :checking)
        |> assign(:gln_check_value, gln)
        |> start_async(:gln_lookup, fn -> Grp.verify_gln(gln) end)
    end
  end

  defp gln_check_digit_valid?(gln) do
    {payload, check} = String.split_at(gln, -1)
    Integer.to_string(ThamaniDawa.GS1.Sscc.mod10_check_digit(payload)) == check
  end

  defp licensee_name(licence) when is_map(licence) do
    Enum.find_value(
      ["licenseeName", "partyName", "organizationName", "companyName", "name"],
      fn key ->
        case Map.get(licence, key) do
          value when is_binary(value) and value != "" -> value
          _ -> nil
        end
      end
    )
  end

  defp licensee_name(_licence), do: nil

  defp apply_known_verifications(socket, organization) do
    apply_known_gln_verification(socket, organization)
  end

  defp apply_known_gln_verification(socket, organization) do
    case socket.assigns.gln_check do
      {:matched, value, _name} when value == organization.gln ->
        {:ok, organization} = Organizations.mark_gln_verified(organization)
        assign(socket, :organization, organization)

      _ ->
        socket
    end
  end

  defp operating_models_label(organization) do
    Enum.map_join(organization.operating_models, ", ", &Phoenix.Naming.humanize/1)
  end

  defp manufacturer_organization?(%{operating_models: models}) when is_list(models),
    do: :manufacturer in models

  defp manufacturer_organization?(_organization), do: false

  defp prefix_sync_failed(socket, reason) do
    socket
    |> assign(:syncing_prefixes?, false)
    |> assign(:prefix_sync_error, prefix_sync_message(reason))
  end

  defp prefix_sync_message(:unconfigured),
    do: "Add your GS1 member API key above, then sync again."

  defp prefix_sync_message(:no_prefixes),
    do: "GS1 returned no company prefixes. Your saved prefixes were not changed."

  defp prefix_sync_message(reason) when reason in [:unauthorized, :forbidden],
    do: "GS1 refused your API key. Check the key above."

  defp prefix_sync_message(_reason),
    do: "We couldn't reach GS1. Your saved prefixes were not changed. Try again."

  defp submission_mode_applies?(:manufacturer, _organization), do: false

  defp submission_mode_applies?(_portal, organization),
    do: Enum.any?(organization.operating_models || [], &(&1 != :manufacturer))

  defp assign_gs1_prefixes(socket) do
    assign(
      socket,
      :organization_gs1_prefixes,
      Organizations.list_gs1_prefixes(socket.assigns.organization.id)
    )
  end

  defp find_prefix(socket, id) do
    Enum.find(socket.assigns.organization_gs1_prefixes, &(to_string(&1.id) == to_string(id)))
  end

  defp prefix_status(%{verification_status: :verified}), do: :verified
  defp prefix_status(%{verification_status: :failed}), do: :not_found
  defp prefix_status(_prefix), do: :pending

  defp gln_status(_organization, :checking), do: :checking
  defp gln_status(_organization, {:matched, _value, _name}), do: :verified
  defp gln_status(_organization, {:inactive, _value, _name}), do: :inactive
  defp gln_status(_organization, :not_found), do: :not_found
  defp gln_status(_organization, :invalid_check_digit), do: :invalid_check_digit
  defp gln_status(_organization, :unavailable), do: :unavailable
  defp gln_status(%{gln: gln}, _check) when gln in [nil, ""], do: :not_set

  defp gln_status(%{gln_verified_at: verified_at}, _check) when not is_nil(verified_at),
    do: :verified

  defp gln_status(_organization, _check), do: :pending

  defp matched_name({:matched, _value, name}), do: name
  defp matched_name({:inactive, _value, name}), do: name
  defp matched_name(_check), do: nil

  defp status_label(:checking), do: "Checking with GS1…"
  defp status_label(:verified), do: "Verified with GS1"
  defp status_label(:inactive), do: "Found, but not active in the registry"
  defp status_label(:not_found), do: "Not found in registry"
  defp status_label(:invalid_check_digit), do: "Invalid check digit"
  defp status_label(:unavailable), do: "Couldn't reach the GS1 registry"
  defp status_label(:not_set), do: "Not set"
  defp status_label(:pending), do: "Pending verification"

  defp status_tone(:verified), do: "success"

  defp status_tone(status)
       when status in [:not_found, :unavailable, :invalid_check_digit, :inactive],
       do: "warning"

  defp status_tone(_status), do: "neutral"

  attr :portal, :atom, required: true
  attr :flash, :map, required: true
  attr :current_scope, :map, required: true
  attr :current_path, :string, required: true
  slot :inner_block, required: true

  defp settings_shell(%{portal: :organization} = assigns) do
    ~H"""
    <Layouts.org_shell flash={@flash} current_scope={@current_scope} current_path={@current_path}>
      {render_slot(@inner_block)}
    </Layouts.org_shell>
    """
  end

  defp settings_shell(%{portal: :manufacturer} = assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
    >
      {render_slot(@inner_block)}
    </Layouts.manufacturer_shell>
    """
  end

  defp settings_shell(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
    >
      {render_slot(@inner_block)}
    </Layouts.distributor_shell>
    """
  end

  def render(assigns) do
    ~H"""
    <.settings_shell
      portal={@portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
    >
      <.td_detail_page
        title="Organization settings"
        subtitle="GS1 prefixes, GLN and how this organization appears to trading partners."
      >
        <:actions>
          <.td_button
            :if={@tab == :general}
            id="save-organization-settings"
            type="submit"
            form="distributor-gs1-settings-form"
            variant="primary"
            label="Save"
          />
        </:actions>
        <:body>
          <nav class="td-tabs" aria-label="Organization settings">
            <.td_tab
              id="settings-tab-general"
              label="General"
              active={@tab == :general}
              patch={@current_path}
            />
            <.td_tab
              id="settings-tab-integrations"
              label="Integrations"
              active={@tab == :integrations}
              patch={@current_path <> "?tab=integrations"}
            />
            <.td_tab
              :if={billing_tab?(@portal, @current_scope)}
              id="settings-tab-billing"
              label="Billing"
              active={@tab == :billing}
              patch={@current_path <> "?tab=billing"}
            />
          </nav>
          <.billing_tab
            :if={@tab == :billing}
            balance={@balance}
            balance_refreshing?={@balance_refreshing?}
            balance_refresh_error={@balance_refresh_error}
          />
          <div class="td-pad is-account">
            <.form
              :if={@tab == :general}
              for={@form}
              id="distributor-gs1-settings-form"
              phx-change="validate"
              phx-submit="save"
              class="td-card"
            >
              <.td_card_header
                title="Identity"
                subtitle="Used on SSCCs, serials and EPCIS events."
              />
              <div class="td-card-body">
                <div class="td-g2">
                  <label class="td-field">
                    <span class="td-field-label">Legal name</span>
                    <span class="td-field-static">{@organization.name}</span>
                  </label>
                  <.td_input field={@form[:license_number]} label="License number (optional)" />
                  <label class="td-field">
                    <span class="td-field-label">Operating model</span>
                    <span class="td-field-static">{operating_models_label(@organization)}</span>
                  </label>
                  <div class="flex min-w-0 flex-col gap-2">
                    <.td_input
                      field={@form[:gln]}
                      label="Organization GLN"
                      placeholder="13-digit Global Location Number"
                      maxlength="13"
                      inputmode="numeric"
                    />
                    <p id="gs1-verification-status" class="td-hint flex-wrap">
                      <.td_badge
                        tone={status_tone(gln_status(@organization, @gln_check))}
                        label={status_label(gln_status(@organization, @gln_check))}
                      />
                      <span :if={matched_name(@gln_check)}>Matches {matched_name(@gln_check)}</span>
                    </p>
                  </div>
                </div>
                <label class="td-cb">
                  <input type="hidden" name={@form[:vat_registered].name} value="false" />
                  <input
                    type="checkbox"
                    id={@form[:vat_registered].id}
                    name={@form[:vat_registered].name}
                    value="true"
                    checked={
                      Phoenix.HTML.Form.normalize_value("checkbox", @form[:vat_registered].value)
                    }
                  /> VAT registered
                </label>
                <div :if={manufacturer_organization?(@organization)}>
                  <label class="td-cb">
                    <input
                      type="hidden"
                      name={@form[:stock_serialization_enabled].name}
                      value="false"
                    />
                    <input
                      type="checkbox"
                      id="organization-stock-serialization-enabled"
                      name={@form[:stock_serialization_enabled].name}
                      value="true"
                      aria-describedby="organization-stock-serialization-hint"
                      checked={
                        Phoenix.HTML.Form.normalize_value(
                          "checkbox",
                          @form[:stock_serialization_enabled].value
                        )
                      }
                    /> Allow manufacturing for stock
                  </label>
                  <p id="organization-stock-serialization-hint" class="td-hint pl-6">
                    Adds a “manufacturing for stock” option when generating serials, for batches without a customer order.
                  </p>
                </div>
              </div>
            </.form>

            <nav
              :if={@tab == :integrations}
              id="integrations-sections"
              class="td-subtabs"
              aria-label="Integrations"
            >
              <.td_tab
                id="integrations-section-gs1"
                label="GS1"
                active={@section == :gs1}
                patch={@current_path <> "?tab=integrations"}
              />
              <.td_tab
                id="integrations-section-tnt"
                label="TNT reporting"
                active={@section == :tnt}
                patch={@current_path <> "?tab=integrations&section=tnt"}
              />
            </nav>

            <IntegrationKeys.gs1_key_card
              :if={@tab == :integrations and @section == :gs1}
              organization={@organization}
              editing_gs1={@editing_gs1}
              gs1_check={@gs1_check}
            />

            <section :if={@tab == :integrations and @section == :gs1} class="td-card">
              <.td_card_header
                title="GS1 company prefixes"
                subtitle="Synced from your GS1 member account. The primary prefix is the one new identifiers are issued under."
              >
                <:actions>
                  <.td_button
                    id="sync-gs1-prefixes"
                    type="button"
                    variant="primary"
                    glyph="arrows-clockwise"
                    label={if @syncing_prefixes?, do: "Syncing", else: "Sync from GS1"}
                    phx-click="sync_gs1_prefixes"
                    disabled={@syncing_prefixes?}
                    aria-busy={to_string(@syncing_prefixes?)}
                  />
                </:actions>
              </.td_card_header>
              <p
                :if={@prefix_sync_error}
                id="gs1-prefix-sync-error"
                class="td-card-body td-note"
                role="alert"
              >
                {@prefix_sync_error}
              </p>
              <table :if={@organization_gs1_prefixes != []} id="gs1-prefixes-list" class="td-rows">
                <thead>
                  <tr>
                    <th>Prefix</th>
                    <th>Status</th>
                    <th><span class="sr-only">Actions</span></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={prefix <- @organization_gs1_prefixes} id={"gs1-prefix-#{prefix.id}"}>
                    <td>
                      <span class="td-mono">{prefix.prefix}</span>
                      <.td_badge :if={prefix.is_primary} tone="neutral" label="Primary" />
                    </td>
                    <td>
                      <.td_badge
                        tone={status_tone(prefix_status(prefix))}
                        label={status_label(prefix_status(prefix))}
                      />
                    </td>
                    <td class="td-row-actions">
                      <.td_button
                        :if={!prefix.is_primary}
                        type="button"
                        variant="secondary"
                        label="Make primary"
                        phx-click="set_primary_gs1_prefix"
                        phx-value-id={prefix.id}
                      />
                    </td>
                  </tr>
                </tbody>
              </table>
              <p :if={@organization_gs1_prefixes == []} class="td-card-body td-note">
                No GS1 company prefixes yet. Sync from GS1 to import them.
              </p>
            </section>

            <IntegrationKeys.tnt_keys_card
              :if={@tab == :integrations and @section == :tnt}
              organization={@organization}
              editing_key_tier={@editing_key_tier}
              tnt_check={@tnt_check}
            />

            <section
              :if={@tab == :integrations and @section == :tnt and @portal == :manufacturer}
              id="manufacturer-epcis-mode-settings"
              class="td-card"
            >
              <.td_card_header
                title="When events are reported"
                subtitle={
                  if @organization.manufacturer_epcis_mode == :automatic,
                    do:
                      "Commissioning, shipper, pallet and shipping events are sent as each step happens.",
                    else: "Events are sent once the batch is completed."
                }
              />
              <div class="td-tnt-controls">
                <.td_segmented>
                  <.td_segment
                    id="settings-manufacturer-epcis-mode-automatic"
                    label="Automatic"
                    active={@organization.manufacturer_epcis_mode == :automatic}
                    phx-click="set_manufacturer_epcis_mode"
                    phx-value-mode="automatic"
                    aria-pressed={to_string(@organization.manufacturer_epcis_mode == :automatic)}
                  />
                  <.td_segment
                    id="settings-manufacturer-epcis-mode-manual"
                    label="Manual"
                    active={@organization.manufacturer_epcis_mode == :manual}
                    phx-click="set_manufacturer_epcis_mode"
                    phx-value-mode="manual"
                    aria-pressed={to_string(@organization.manufacturer_epcis_mode == :manual)}
                  />
                </.td_segmented>
              </div>
            </section>

            <section
              :if={
                @tab == :integrations and @section == :tnt and
                  submission_mode_applies?(@portal, @organization)
              }
              id="epcis-submission-settings"
              class="td-card"
            >
              <.td_card_header
                title="How events are sent"
                subtitle={
                  if @organization.epcis_submission_mode == :automatic,
                    do: "Events go to TNT as soon as they are queued.",
                    else: "Events stay pending until someone approves and sends them."
                }
              />
              <div class="td-tnt-controls">
                <.td_segmented>
                  <.td_segment
                    id="settings-epcis-mode-automatic"
                    label="Automatic"
                    active={@organization.epcis_submission_mode == :automatic}
                    phx-click="set_submission_mode"
                    phx-value-mode="automatic"
                    aria-pressed={to_string(@organization.epcis_submission_mode == :automatic)}
                  />
                  <.td_segment
                    id="settings-epcis-mode-manual"
                    label="Manual"
                    active={@organization.epcis_submission_mode == :manual}
                    phx-click="set_submission_mode"
                    phx-value-mode="manual"
                    aria-pressed={to_string(@organization.epcis_submission_mode == :manual)}
                  />
                </.td_segmented>
              </div>
            </section>
          </div>
        </:body>
      </.td_detail_page>
      <IntegrationKeys.clear_key_modal clearing_key={@clearing_key} />
    </.settings_shell>
    """
  end
end
