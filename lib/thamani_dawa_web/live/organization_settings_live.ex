defmodule ThamaniDawaWeb.OrganizationSettingsLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Billing.TokenPricing
  alias ThamaniDawa.ContractManufacturers
  alias ThamaniDawa.Grp
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.ContractManufacturer
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Organizations.OrganizationGs1Prefix
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.IntegrationKeys
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.Portals
  alias ThamaniDawaWeb.SerialisationBalance

  @top_usage_rows 5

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
     |> assign(billing_cycle: nil, cycle_issued: nil, usage: [], token_usage: nil)
     |> IntegrationKeys.assign_defaults()
     |> assign(
       :form,
       to_form(Organizations.change_organization_settings(organization), as: :organization)
     )
     |> assign_gs1_prefixes()
     |> assign(:contract_saving?, false)
     |> assign(:contract_error, nil)
     |> assign(:contract_adding?, false)
     |> assign(:contract_refreshing?, false)
     |> assign(:contract_directory, nil)
     |> assign(:contract_directory_source, nil)
     |> assign(:contract_directory_complete?, false)
     |> assign(:contract_directory_loading?, false)
     |> assign(:contract_gln_count, 0)
     |> assign(:contract_rename_form, nil)
     |> assign(:contract_confirm_remove, nil)
     |> assign(
       :contract_form,
       to_form(ContractManufacturer.registration_changeset(%ContractManufacturer{}, %{}))
     )
     |> stream_configure(:contract_glns, dom_id: &("contract-gln-" <> &1["gln"]))
     |> stream(:contract_glns, [])
     |> stream_configure(:contract_manufacturers, dom_id: &"contract-manufacturer-#{&1.id}")
     |> stream(:contract_manufacturers, ContractManufacturers.list(org_id))}
  end

  def handle_params(params, url, socket) do
    socket = assign_portal_from_url(socket, URI.parse(url).path)

    tab =
      case params["tab"] do
        "integrations" -> :integrations
        "billing" -> :billing
        "contract-manufacturers" -> :contract_manufacturers
        _ -> :general
      end

    socket =
      if tab == :billing and is_nil(socket.assigns[:balance]),
        do: SerialisationBalance.load_async(socket),
        else: socket

    socket =
      if tab == :billing and is_nil(socket.assigns[:token_usage]),
        do: load_token_usage(socket),
        else: socket

    section = if params["section"] == "tnt", do: :tnt, else: :gs1

    socket =
      if tab == :contract_manufacturers and socket.assigns[:tab] != :contract_manufacturers,
        do: refresh_contract_manufacturers(socket),
        else: socket

    {:noreply, socket |> assign(:tab, tab) |> assign(:section, section)}
  end

  # Entering the tab reloads the list and re-checks every GCP with GS1 in
  # the background, so names and statuses are current without a page reload.
  defp refresh_contract_manufacturers(socket) do
    organization_id = socket.assigns.organization.id

    socket =
      stream(socket, :contract_manufacturers, ContractManufacturers.list(organization_id),
        reset: true
      )

    if connected?(socket) and contract_manufacturers_enabled?(socket) and
         LiveAuthorization.can?(socket, :integrations_manage) do
      actor = Repo.get_audit_actor()

      socket
      |> assign(:contract_refreshing?, true)
      |> start_async(:refresh_contract_manufacturers, fn ->
        Repo.with_audit_actor(actor, fn -> ContractManufacturers.reverify_all(organization_id) end)
      end)
    else
      socket
    end
  end

  attr :balance, :any, required: true
  attr :balance_refreshing?, :boolean, default: false
  attr :balance_refresh_error, :any, default: nil
  attr :billing_cycle, :any, default: nil
  attr :cycle_issued, :integer, default: nil
  attr :usage, :list, default: []
  attr :token_usage, :any, default: nil
  attr :organization, :map, required: true

  defp billing_tab(assigns) do
    assigns =
      assigns
      |> assign(:invoices_url, MemberApi.portal_url("/company/invoices"))
      |> assign(:plan_url, MemberApi.portal_url("/company/healthcare"))
      |> assign(:risk, SerialisationBalance.generation_risk(assigns.balance))
      |> assign(:top_usage, Enum.take(assigns.usage, @top_usage_rows))
      |> assign(:more_usage, Enum.drop(assigns.usage, @top_usage_rows))

    ~H"""
    <div class="td-pad is-account" id="settings-billing">
      <section class="td-card td-billing-card">
        <.td_card_header
          title="Serialisation balance"
          subtitle="Read from GS1 Kenya with your member API key."
        >
          <:actions>
            <span
              :if={SerialisationBalance.updated_label(@balance, DateTime.utc_now())}
              id="billing-updated"
              class="td-billing-updated"
            >
              {SerialisationBalance.updated_label(@balance, DateTime.utc_now())}
            </span>
            <.td_button
              id="billing-refresh"
              label="Refresh"
              glyph="arrows-clockwise"
              phx-click="refresh_balance"
              phx-disable-with="Refreshing…"
              disabled={@balance_refreshing?}
            />
          </:actions>
        </.td_card_header>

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
              class="td-note td-billing-inset"
              role="alert"
            >
              {SerialisationBalance.refresh_failure_note(@balance_refresh_error)}
            </p>

            <div
              :if={@risk}
              id="billing-alert"
              class={["td-notice td-billing-alert", @risk == :blocked && "is-danger"]}
              role={if(@risk == :blocked, do: "alert", else: "status")}
            >
              <div>
                <p class="td-notice-title">{billing_alert_title(balance)}</p>
                <p class="td-note">{billing_alert_body(balance)}</p>
              </div>
              <.td_button
                :if={@plan_url}
                id="billing-alert-action"
                variant={if(@risk == :blocked, do: "danger", else: "secondary")}
                label={billing_alert_action(balance)}
                glyph="arrow-up-right"
                href={@plan_url}
                target="_blank"
                rel="noopener noreferrer"
              />
            </div>

            <div class="td-billing-tiles" id="billing-balance">
              <div class="td-billing-tile" id="billing-plan-tile">
                <span class="td-kv-label">Plan</span>
                <span class="td-billing-value">{billing_plan_short(balance.plan)}</span>
                <.td_badge
                  tone={billing_status_tone(@balance)}
                  label={billing_status_badge(@balance)}
                />
              </div>

              <div class="td-billing-tile" id="billing-generated">
                <span class="td-kv-label">
                  Serials generated
                  <.td_tooltip label="Everything GS1 Kenya bills on your member API key, including serials other systems generate with the same key.">
                    <.td_icon name="info" class="td-billing-info" />
                  </.td_tooltip>
                </span>
                <span class="td-billing-value">{SerialisationBalance.format(balance.generated)}</span>
                <span :if={@cycle_issued} id="billing-split" class="td-billing-sub">
                  {SerialisationBalance.format(@cycle_issued)} via Thamani Dawa · {SerialisationBalance.format(
                    max(balance.generated - @cycle_issued, 0)
                  )} elsewhere
                </span>
                <span :if={balance.plan == "prepay"} class="td-billing-sub">From this purchase</span>
              </div>

              <div :if={balance.plan == "prepay"} class="td-billing-tile" id="billing-remaining">
                <span class="td-kv-label">Serials left</span>
                <span class="td-billing-value">{SerialisationBalance.format(balance.remaining)}</span>
                <span
                  :if={meter_percent(balance.quantity_limit, used_of_prepay(balance))}
                  class={["td-meter", meter_tone(@risk)]}
                  aria-hidden="true"
                >
                  <i style={"width: #{meter_percent(balance.quantity_limit, used_of_prepay(balance))}%"}></i>
                </span>
                <span :if={balance.quantity_limit} class="td-billing-sub">
                  of {SerialisationBalance.format(balance.quantity_limit)} purchased
                </span>
              </div>

              <div :if={balance.plan != "prepay"} class="td-billing-tile" id="billing-buffer">
                <span class="td-kv-label">
                  Buffer
                  <.td_tooltip label="How many serials you can generate before GS1 Kenya requires payment. Generation stops when it runs out or a payment is overdue.">
                    <.td_icon name="info" class="td-billing-info" />
                  </.td_tooltip>
                </span>
                <span class="td-billing-value">{SerialisationBalance.format(balance.buffer_used)}</span>
                <span
                  :if={meter_percent(balance.buffer_limit, balance.buffer_used)}
                  class={["td-meter", meter_tone(@risk)]}
                  aria-hidden="true"
                >
                  <i style={"width: #{meter_percent(balance.buffer_limit, balance.buffer_used)}%"}></i>
                </span>
                <span class="td-billing-sub">
                  of {SerialisationBalance.format(balance.buffer_limit)}{used_suffix(
                    balance.buffer_limit,
                    balance.buffer_used
                  )}
                </span>
              </div>

              <div :if={balance.plan == "flex"} class="td-billing-tile" id="billing-cycle">
                <%= cond do %>
                  <% @billing_cycle -> %>
                    <span class="td-kv-label">Billing cycle</span>
                    <span class="td-billing-value">
                      {billing_date(elem(@billing_cycle, 0))} – {billing_date(elem(@billing_cycle, 1))}
                    </span>
                    <span class="td-billing-sub">{resets_in(elem(@billing_cycle, 1))}</span>
                  <% balance.next_billing_date -> %>
                    <span class="td-kv-label">Next billing</span>
                    <span class="td-billing-value">{billing_date(balance.next_billing_date)}</span>
                    <span class="td-billing-sub">Date passed · cycle not rolled over</span>
                  <% true -> %>
                    <span class="td-kv-label">Billing cycle</span>
                    <span class="td-billing-value">—</span>
                    <span class="td-billing-sub">Not reported by GS1 Kenya</span>
                <% end %>
              </div>
            </div>

            <section :if={@cycle_issued} class="td-billing-usage" id="billing-usage">
              <div class="td-billing-usage-head">
                <div>
                  <p class="td-billing-usage-title">Issued in Thamani Dawa this cycle</p>
                  <p class="td-note">Top products since {billing_date(elem(@billing_cycle, 0))}.</p>
                </div>
                <.link navigate={~p"/manufacturer/inventory"} class="td-link td-billing-usage-all">
                  View all batches in Inventory →
                </.link>
              </div>
              <p :if={@usage == []} id="billing-usage-empty" class="td-note">
                Nothing issued here this cycle.
              </p>
              <table :if={@usage != []} class="td-rows">
                <thead>
                  <tr>
                    <th>Product</th>
                    <th class="is-num">Batches</th>
                    <th class="is-num">Serials</th>
                    <th class="is-num">SSCCs</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={row <- @top_usage} id={"billing-usage-#{row.product_id}"}>
                    <td>
                      <.link navigate={~p"/manufacturer/products/#{row.gtin}/serials"} class="td-link">
                        {row.name}
                      </.link>
                      <span class="td-mono">{row.gtin}</span>
                    </td>
                    <td class="is-num">{SerialisationBalance.format(row.batches)}</td>
                    <td class="is-num">{SerialisationBalance.format(row.serials)}</td>
                    <td class="is-num">{SerialisationBalance.format(row.ssccs)}</td>
                  </tr>
                </tbody>
              </table>
              <p :if={@more_usage != []} id="billing-usage-more" class="td-note td-billing-usage-more">
                + {number(length(@more_usage))} more {if length(@more_usage) == 1,
                  do: "product",
                  else: "products"} · {SerialisationBalance.format(
                  Enum.reduce(@more_usage, 0, &(&1.serials + &2))
                )} serials
              </p>
            </section>
        <% end %>

        <div class="td-billing-footer">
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
            :if={@plan_url && @risk != :blocked}
            id="billing-plan"
            variant="primary"
            label="Manage balance"
            glyph="arrow-up-right"
            href={@plan_url}
            target="_blank"
            rel="noopener noreferrer"
          />
        </div>
      </section>

      <.token_allocation_card balance={@balance} />

      <.token_usage_card token_usage={@token_usage} />

      <.token_services_card organization={@organization} />
    </div>
    """
  end

  attr :balance, :any, required: true

  # What the GS1 prepay credit is for: its split between serialisation and
  # Track & Trace and what each part has left and buys. The split is chosen on
  # GS1 Kenya (when paying, or on its Billing page); this card only shows it.
  defp token_allocation_card(assigns) do
    by_service =
      case assigns.balance do
        {:ok, %{tokens: %{"by_service" => by_service}}} when is_map(by_service) -> by_service
        _ -> nil
      end

    current = (by_service && get_in(by_service, ["track_and_trace", "percent"])) || 0

    assigns =
      assigns
      |> assign(:by_service, by_service)
      |> assign(:percent, current)
      |> assign(:flex_services, flex_services(assigns.balance))
      |> assign(:manage_url, ThamaniDawaWeb.SerialisationBalance.manage_url())

    ~H"""
    <section :if={@flex_services} class="td-card td-billing-card" id="billing-token-services">
      <.td_card_header
        title="What your tokens are for"
        subtitle="You're on GS1 Kenya Flex: billed for what you use. The services you use are chosen on GS1 Kenya."
      />
      <div class="td-pad flex flex-wrap items-center justify-between gap-3">
        <span class="td-billing-value">
          {if @flex_services == "both",
            do: "Serialisation + Track & Trace",
            else: "Serialisation only"}
        </span>
        <.td_button
          id="token-services-manage"
          href={@manage_url}
          target="_blank"
          rel="noopener"
          glyph="arrow-square-out"
          label="Change on GS1 Kenya"
        />
        <p :if={@flex_services != "both"} class="td-note w-full">
          Track &amp; Trace reports are not billed to GS1 Kenya tokens until you add Track &amp; Trace there.
        </p>
      </div>
    </section>

    <section :if={@by_service} class="td-card td-billing-card" id="billing-token-allocation">
      <.td_card_header
        title="What your tokens are for"
        subtitle="Your GS1 Kenya credit is split between generating serials and reporting to Track & Trace. Each is spent only on its own service. To change the split, go to GS1 Kenya."
      />
      <div class="td-pad flex flex-col gap-td-4">
        <div class="td-fgrid is-2">
          <div
            :for={
              {service, label} <- [
                {"serialisation", "Serialisation"},
                {"track_and_trace", "Track & Trace"}
              ]
            }
            id={"billing-allocation-#{service}"}
            class="td-kv"
          >
            <% part = @by_service[service] || %{} %>
            <span class="td-kv-label">{label} · {part["percent"] || 0}%</span>
            <span class="td-billing-value">{token_kes(part["left"])} left</span>
            <span class="td-billing-sub">
              <%= if service == "serialisation" do %>
                About {number(get_in(part, ["units_left", "manufacturer"]) || 0)} serials at a manufacturer site, or {number(
                  get_in(part, ["units_left", "distributor"]) || 0
                )} labels at a distributor site
              <% else %>
                About {number(get_in(part, ["units_left", "manufacturer"]) || 0)} units traced at a manufacturer site, or {number(
                  get_in(part, ["units_left", "distributor"]) || 0
                )} shipped at a distributor site
              <% end %>
            </span>
          </div>
        </div>

        <div class="flex flex-wrap items-center justify-between gap-3">
          <p class="td-note">
            Your split is Track &amp; Trace {@percent}%, serialisation {100 - @percent}%. You choose it on GS1 Kenya when you pay, and can change it on its Billing page.
          </p>
          <.td_button
            id="token-allocation-manage"
            href={@manage_url}
            target="_blank"
            rel="noopener"
            glyph="arrow-square-out"
            label="Change on GS1 Kenya"
          />
        </div>
      </div>
    </section>
    """
  end

  # How the GS1 tokens were used this year, as GS1 Kenya recorded them: by
  # service, by kind of site and by site.
  defp load_token_usage(socket) do
    if connected?(socket) do
      organization_id = socket.assigns.current_scope.organization_id

      socket
      |> assign(:token_usage, :loading)
      |> start_async(:token_usage, fn ->
        MemberApi.token_usage(
          api_token: Organizations.gs1_api_key(organization_id),
          receive_timeout: 10_000,
          retry: false
        )
      end)
    else
      socket
    end
  end

  attr :token_usage, :any, required: true

  defp token_usage_card(assigns) do
    usage =
      case assigns.token_usage do
        {:ok, %{usage: usage}} when is_map(usage) -> usage
        _ -> nil
      end

    assigns =
      assigns
      |> assign(:usage, usage)
      |> assign(:sites, Enum.take((usage && usage["by_site"]) || [], 10))

    ~H"""
    <section class="td-card td-billing-card" id="billing-token-usage">
      <.td_card_header
        title="Token usage this year"
        subtitle="What your GS1 tokens paid for, by service and by site. KES, excluding VAT."
      />
      <div :if={is_nil(@usage)} class="td-pad">
        <p :if={@token_usage in [nil, :loading]} class="td-note">Loading token usage…</p>
        <p :if={match?({:error, _}, @token_usage)} class="td-note" id="billing-token-usage-error">
          Token usage could not be loaded from GS1 Kenya. Check your GS1 API key in Integrations.
        </p>
      </div>
      <div :if={@usage && token_units(@usage) == 0} class="td-pad">
        <p class="td-note">No tokens used yet this year.</p>
      </div>
      <div :if={@usage && token_units(@usage) > 0} class="td-pad">
        <div class="td-fgrid is-2">
          <div
            :for={
              {role, label} <- [
                {"manufacturer", "Manufacturer sites"},
                {"distributor", "Distributor sites"}
              ]
            }
            id={"billing-token-usage-#{role}"}
            class="td-kv"
          >
            <span class="td-kv-label">{label}</span>
            <span class="td-billing-value">
              {token_kes(get_in(@usage, ["by_site_role", role, "amount_kes"]))}
            </span>
            <span class="td-billing-sub">
              Serialisation {number(role_service(@usage, role, "serialisation", "units"))} units · Track &amp; Trace {number(
                role_service(@usage, role, "track_and_trace", "units")
              )} units
            </span>
          </div>
        </div>
      </div>
      <div :if={@sites != []} class="td-list-table">
        <table class="td-rows" id="billing-token-usage-sites">
          <thead>
            <tr>
              <th style="width: 40%">Site</th>
              <th style="width: 1%">Type</th>
              <th class="is-num">Serialisation</th>
              <th class="is-num">Track &amp; Trace</th>
              <th class="is-num">Tokens</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={site <- @sites}>
              <td>
                {site["site_name"] || "Unnamed site"}
                <span :if={site["site_gln"]} class="td-sub td-mono">{site["site_gln"]}</span>
              </td>
              <td>{String.capitalize(to_string(site["site_role"]))}</td>
              <td class="is-num">{number(site["serialisation_units"] || 0)}</td>
              <td class="is-num">{number(site["track_and_trace_units"] || 0)}</td>
              <td class="is-num">{token_kes(site["amount_kes"])}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <div :if={@sites != []} class="td-pad">
        <p class="td-note">
          Sites using the most tokens first. Track &amp; Trace is charged once per unit, when PPB first accepts it.
        </p>
      </div>
    </section>
    """
  end

  defp flex_services({:ok, %{tokens: %{"services" => services}}}) when is_binary(services),
    do: services

  defp flex_services(_balance), do: nil

  defp token_units(usage), do: usage["units"] || 0

  defp role_service(usage, role, service, key) do
    Enum.find_value(usage["by_role_and_service"] || [], 0, fn row ->
      if row["site_role"] == role and row["service"] == service, do: row[key]
    end)
  end

  # GS1 reports amounts as floats, to four decimals.
  defp token_kes(n) when is_number(n),
    do: n |> Kernel.*(1.0) |> Float.round(2) |> Decimal.from_float() |> kes()

  defp token_kes(_n), do: kes(nil)

  attr :organization, :map, required: true

  defp token_services_card(assigns) do
    service = TokenPricing.service(assigns.organization)

    assigns =
      assigns
      |> assign(:service, service)
      |> assign(
        :services_form,
        to_form(
          Map.new(TokenPricing.services(), fn key ->
            {Atom.to_string(key), key in assigns.organization.token_services}
          end),
          as: :token_services
        )
      )

    ~H"""
    <section class="td-card" id="token-services">
      <.td_card_header
        title="Token services"
        subtitle="Choose what your Thamani Dawa tokens pay for. If GS1 Kenya serialises for you, leave Serialisation off: GS1 bills it from your GS1 balance."
      />
      <div class="td-card-body">
        <.form for={@services_form} id="token-services-form" phx-change="set_token_services">
          <div class="flex flex-wrap gap-td-6">
            <.td_checkbox
              field={@services_form[:serialisation]}
              id="token-services-serialisation"
              label="Serialisation"
            />
            <.td_checkbox
              field={@services_form[:track_and_trace]}
              id="token-services-track-and-trace"
              label="Track & Trace"
            />
          </div>
          <p :if={@service == :serialisation} id="token-services-tnt-off" class="td-note">
            Track & Trace is off: nothing is sent to TNT, and events wait here until you turn it
            back on.
          </p>
        </.form>
      </div>
    </section>
    """
  end

  defp billing_plan_short("prepay"), do: "Prepay"
  defp billing_plan_short("flex"), do: "Flex"
  defp billing_plan_short(_plan), do: "No plan"

  defp billing_status_tone({:ok, %{status: status}}) when status in ["overdue", "exhausted"],
    do: "danger"

  defp billing_status_tone({:ok, %{status: "active"}} = balance) do
    if SerialisationBalance.running_low?(balance), do: "warning", else: "success"
  end

  defp billing_status_tone(_balance), do: "neutral"

  defp billing_status_badge({:ok, %{status: "overdue"}}), do: "Overdue"
  defp billing_status_badge({:ok, %{status: "exhausted"}}), do: "Exhausted"

  defp billing_status_badge({:ok, %{status: "active"}} = balance) do
    if SerialisationBalance.running_low?(balance), do: "Running low", else: "Active"
  end

  defp billing_status_badge(_balance), do: "No active plan"

  defp billing_alert_title(%{status: "overdue"}), do: "Payment overdue"
  defp billing_alert_title(%{status: "exhausted"}), do: "Serial allowance exhausted"
  defp billing_alert_title(%{plan: "prepay"}), do: "Serials running low"
  defp billing_alert_title(_balance), do: "Buffer running low"

  defp billing_alert_body(%{status: status} = balance) when status in ["overdue", "exhausted"] do
    base = "Serial and SSCC generation may fail until it is settled."

    case balance do
      %{plan: "flex", next_billing_date: %Date{} = date} ->
        if Date.compare(date, Date.utc_today()) == :gt,
          do: base,
          else:
            "#{base} GS1's billing date (#{billing_date(date)}) has passed, so the cycle has not rolled over."

      _ ->
        base
    end
  end

  defp billing_alert_body(%{plan: "prepay"} = balance),
    do:
      "#{SerialisationBalance.format(balance.remaining)} of #{SerialisationBalance.format(balance.quantity_limit)} left. Generation stops when it runs out."

  defp billing_alert_body(balance),
    do:
      "#{SerialisationBalance.format(balance.available)} of #{SerialisationBalance.format(balance.buffer_limit)} left. Generation stops when it runs out."

  defp billing_alert_action(%{status: status}) when status in ["overdue", "exhausted"],
    do: "Pay on GS1 Kenya"

  defp billing_alert_action(%{plan: "prepay"}), do: "Top up on GS1 Kenya"
  defp billing_alert_action(_balance), do: "Settle on GS1 Kenya"

  defp used_of_prepay(%{quantity_limit: limit, remaining: remaining})
       when is_integer(limit) and is_integer(remaining),
       do: max(limit - remaining, 0)

  defp used_of_prepay(_balance), do: nil

  defp meter_percent(limit, used)
       when is_integer(limit) and limit > 0 and is_integer(used),
       do: min(Float.round(used * 100 / limit, 1), 100)

  defp meter_percent(_limit, _used), do: nil

  defp meter_tone(:blocked), do: "is-danger"
  defp meter_tone(:low), do: "is-warning"
  defp meter_tone(_risk), do: nil

  defp used_suffix(limit, used) do
    case meter_percent(limit, used) do
      nil -> ""
      percent -> " · #{round(percent)}% used"
    end
  end

  defp billing_date(date), do: Calendar.strftime(date, "%-d %b")

  defp resets_in(last_day) do
    days = Date.diff(last_day, Date.utc_today()) + 1
    "Resets in #{days} #{if days == 1, do: "day", else: "days"}"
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

  def handle_event(
        "add_contract_manufacturer",
        _params,
        %{assigns: %{contract_saving?: true}} = socket
      ),
      do: {:noreply, socket}

  def handle_event("add_contract_manufacturer", %{"contract_manufacturer" => attrs}, socket) do
    with_contract_access(socket, fn ->
      organization_id = socket.assigns.organization.id
      actor = Repo.get_audit_actor()

      {:noreply,
       socket
       |> assign(contract_saving?: true, contract_error: nil)
       |> assign(
         :contract_form,
         to_form(ContractManufacturer.registration_changeset(%ContractManufacturer{}, attrs))
       )
       |> start_async(:register_contract_manufacturer, fn ->
         Repo.with_audit_actor(actor, fn ->
           ContractManufacturers.register(organization_id, attrs)
         end)
       end)}
    end)
  end

  def handle_event("open_add_contract_manufacturer", _params, socket) do
    with_contract_access(socket, fn ->
      {:noreply,
       assign(socket,
         contract_adding?: true,
         contract_error: nil,
         contract_form:
           to_form(ContractManufacturer.registration_changeset(%ContractManufacturer{}, %{}))
       )}
    end)
  end

  def handle_event("close_add_contract_manufacturer", _params, socket),
    do: {:noreply, assign(socket, contract_adding?: false, contract_error: nil)}

  def handle_event("reverify_contract_manufacturer", %{"id" => id}, socket) do
    with_contract_manufacturer(socket, id, fn manufacturer ->
      actor = Repo.get_audit_actor()

      {:noreply,
       start_async(socket, :reverify_contract_manufacturer, fn ->
         Repo.with_audit_actor(actor, fn -> ContractManufacturers.reverify(manufacturer) end)
       end)}
    end)
  end

  def handle_event("edit_contract_manufacturer", %{"id" => id}, socket) do
    with_contract_manufacturer(socket, id, fn manufacturer ->
      {:noreply,
       assign(
         socket,
         :contract_rename_form,
         to_form(ContractManufacturer.rename_changeset(manufacturer, %{}),
           as: :contract_manufacturer,
           id: "contract-rename"
         )
       )}
    end)
  end

  def handle_event("cancel_contract_rename", _params, socket),
    do: {:noreply, assign(socket, :contract_rename_form, nil)}

  def handle_event("rename_contract_manufacturer", %{"contract_manufacturer" => attrs}, socket) do
    id = socket.assigns.contract_rename_form && socket.assigns.contract_rename_form.data.id

    with_contract_manufacturer(socket, id, fn manufacturer ->
      case ContractManufacturers.rename(manufacturer, attrs) do
        {:ok, manufacturer} ->
          {:noreply,
           socket
           |> assign(:contract_rename_form, nil)
           |> stream_insert(:contract_manufacturers, manufacturer)
           |> put_flash(:info, "Contract manufacturer renamed.")}

        {:error, changeset} ->
          {:noreply,
           assign(
             socket,
             :contract_rename_form,
             to_form(changeset, as: :contract_manufacturer, id: "contract-rename")
           )}
      end
    end)
  end

  def handle_event("confirm_remove_contract_manufacturer", %{"id" => id}, socket) do
    with_contract_manufacturer(socket, id, fn manufacturer ->
      {:noreply, assign(socket, :contract_confirm_remove, manufacturer)}
    end)
  end

  def handle_event("cancel_remove_contract_manufacturer", _params, socket),
    do: {:noreply, assign(socket, :contract_confirm_remove, nil)}

  def handle_event("remove_contract_manufacturer", %{"id" => id}, socket) do
    with_contract_manufacturer(socket, id, fn manufacturer ->
      socket = assign(socket, :contract_confirm_remove, nil)

      case ContractManufacturers.delete(manufacturer) do
        {:ok, _} ->
          {:noreply,
           socket
           |> stream_delete(:contract_manufacturers, manufacturer)
           |> assign(
             :contract_directory,
             if(
               socket.assigns.contract_directory &&
                 socket.assigns.contract_directory.id == manufacturer.id,
               do: nil,
               else: socket.assigns.contract_directory
             )
           )
           |> put_flash(:info, "Contract manufacturer removed.")}

        {:error, :has_sites} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             "#{manufacturer.name} still has sites. Remove or reassign those sites first."
           )}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, "Couldn't remove the contract manufacturer.")}
      end
    end)
  end

  def handle_event("lookup_contract_glns", %{"id" => id}, socket) do
    with_contract_manufacturer(socket, id, fn manufacturer ->
      {:noreply, load_contract_directory(socket, manufacturer)}
    end)
  end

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

  def handle_event("set_token_services", %{"token_services" => params}, socket) do
    services = for key <- TokenPricing.services(), params[Atom.to_string(key)] == "true", do: key

    if services == [] do
      {:noreply, put_flash(socket, :error, "Keep at least one service selected.")}
    else
      case Organizations.update_token_services(socket.assigns.organization, services) do
        {:ok, organization} ->
          {:noreply,
           socket
           |> assign(:organization, organization)
           |> put_flash(:info, "Token services updated.")}

        {:error, _changeset} ->
          {:noreply, put_flash(socket, :error, "Couldn't update token services.")}
      end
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

  def handle_async(:token_usage, {:ok, result}, socket),
    do: {:noreply, assign(socket, :token_usage, result)}

  def handle_async(:token_usage, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :token_usage, {:error, :unavailable})}

  def handle_async(:serialisation_balance, result, socket) do
    socket = SerialisationBalance.assign_result(socket, result)
    cycle = SerialisationBalance.cycle(socket.assigns.balance, Date.utc_today())
    {:noreply, assign_cycle_usage(socket, cycle)}
  end

  def handle_async(name, result, socket) when name in [:gs1_key_check, :tnt_key_check],
    do: IntegrationKeys.handle_async(name, result, socket)

  def handle_async(:register_contract_manufacturer, {:ok, {:ok, manufacturer}}, socket) do
    {:noreply,
     socket
     |> assign(
       contract_saving?: false,
       contract_adding?: false,
       contract_error: nil,
       contract_form:
         to_form(ContractManufacturer.registration_changeset(%ContractManufacturer{}, %{}))
     )
     |> stream_insert(:contract_manufacturers, manufacturer)
     |> put_flash(
       :info,
       "Contract manufacturer added."
     )}
  end

  def handle_async(
        :register_contract_manufacturer,
        {:ok, {:error, %Ecto.Changeset{} = changeset}},
        socket
      ),
      do: {:noreply, assign(socket, contract_saving?: false, contract_form: to_form(changeset))}

  def handle_async(:register_contract_manufacturer, {:ok, {:error, reason}}, socket),
    do:
      {:noreply,
       assign(socket, contract_saving?: false, contract_error: contract_register_message(reason))}

  def handle_async(:register_contract_manufacturer, _result, socket),
    do:
      {:noreply,
       assign(socket,
         contract_saving?: false,
         contract_error: contract_register_message(:provider_error)
       )}

  def handle_async(:refresh_contract_manufacturers, {:ok, manufacturers}, socket),
    do:
      {:noreply,
       socket
       |> assign(:contract_refreshing?, false)
       |> stream(:contract_manufacturers, manufacturers, reset: true)}

  def handle_async(:refresh_contract_manufacturers, _result, socket),
    do: {:noreply, assign(socket, :contract_refreshing?, false)}

  def handle_async(:reverify_contract_manufacturer, {:ok, {:ok, manufacturer}}, socket) do
    message =
      case manufacturer.verification_status do
        :verified -> {:info, "#{manufacturer.name} is still active with GS1."}
        :inactive -> {:error, "#{manufacturer.name}'s GLN is no longer active with GS1."}
        :not_found -> {:error, "#{manufacturer.name}'s GLN was not found in the GS1 registry."}
      end

    {:noreply,
     socket
     |> stream_insert(:contract_manufacturers, manufacturer)
     |> put_flash(elem(message, 0), elem(message, 1))}
  end

  def handle_async(:reverify_contract_manufacturer, _result, socket),
    do:
      {:noreply,
       put_flash(socket, :error, "GS1 could not be reached. The status was not changed.")}

  def handle_async(:contract_glns, {:ok, {:ok, %{"glns" => rows} = directory}}, socket),
    do:
      {:noreply,
       socket
       |> assign(
         contract_directory_loading?: false,
         contract_gln_count: length(rows),
         contract_directory_source: directory["source"],
         contract_directory_complete?: directory["glns_complete"]
       )
       |> stream(:contract_glns, rows, reset: true)}

  def handle_async(:contract_glns, _result, socket),
    do:
      {:noreply,
       assign(socket,
         contract_directory_loading?: false,
         contract_error:
           "GLNs could not be loaded. Check your GS1 connection and directory access, or enter a known GLN when creating the site."
       )}

  def handle_async(:sync_prefixes, {:ok, {:ok, count}}, socket) do
    {:noreply,
     socket
     |> assign(:syncing_prefixes?, false)
     |> assign_gs1_prefixes()
     |> put_flash(
       :info,
       "Synced #{number(count)} GS1 company #{if count == 1, do: "prefix", else: "prefixes"}."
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

  defp load_contract_directory(socket, manufacturer) do
    organization_id = socket.assigns.organization.id

    socket
    |> assign(
      contract_directory: manufacturer,
      contract_directory_loading?: true,
      contract_directory_source: nil,
      contract_directory_complete?: false,
      contract_error: nil,
      contract_gln_count: 0
    )
    |> stream(:contract_glns, [], reset: true)
    |> start_async(:contract_glns, fn ->
      ContractManufacturers.fetch_directory(organization_id, manufacturer.id)
    end)
  end

  defp with_contract_access(socket, fun) do
    if contract_manufacturers_enabled?(socket) and
         LiveAuthorization.can?(socket, :integrations_manage),
       do: fun.(),
       else: LiveAuthorization.deny(socket)
  end

  defp with_contract_manufacturer(socket, id, fun) do
    with_contract_access(socket, fn ->
      case ContractManufacturers.get(socket.assigns.organization.id, id) do
        nil -> {:noreply, put_flash(socket, :error, "Contract manufacturer not found.")}
        manufacturer -> fun.(manufacturer)
      end
    end)
  end

  # Distributors only receive stock; contract manufacturing is a brand-owner concern.
  defp contract_manufacturers_enabled?(socket), do: socket.assigns.portal != :distributor

  defp contract_register_message(:inactive),
    do: "That GLN is registered with GS1 but is not active. Ask the manufacturer to renew it."

  defp contract_register_message(:not_found),
    do: "That GLN was not found in the GS1 registry. Check the number and try again."

  defp contract_register_message(:unauthorized),
    do: "GS1 refused the API token. Check your GS1 connection in Integrations."

  defp contract_register_message(:forbidden),
    do: "Ask GS1 Kenya to approve the company prefix lookup API (lookup_gcp) for your account."

  defp contract_register_message(:registry_unauthorized),
    do:
      "GS1 Kenya's registry credentials were refused. Contact GS1 Kenya to restore verification."

  defp contract_register_message(:unconfigured),
    do: "Connect your GS1 account in Integrations before adding a contract manufacturer."

  defp contract_register_message(:multiple_owners),
    do:
      "GS1 Kenya has this prefix registered to more than one company, so it can't be verified. Contact GS1 Kenya to correct the record."

  defp contract_register_message(:missing_company_name),
    do: "GS1 verified the GLN but returned no company name. Contact GS1 Kenya to update it."

  defp contract_register_message(_reason),
    do: "GS1 could not be reached to check the GLN. Try again in a moment."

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
              :if={Authorization.can?(@current_scope, :org_team_view)}
              id="settings-tab-web-team"
              label="Web team"
              navigate={~p"/org/team"}
            />
            <.td_tab
              :if={
                Scope.admin?(@current_scope) and
                  Authorization.can?(@current_scope, :org_roles_manage)
              }
              id="settings-tab-roles"
              label="Roles & permissions"
              navigate={~p"/org/roles"}
            />
            <.td_tab
              :if={
                @portal != :distributor and
                  Authorization.can?(@current_scope, :integrations_manage)
              }
              id="settings-tab-contract-manufacturers"
              label="Contract manufacturers"
              active={@tab == :contract_manufacturers}
              patch={@current_path <> "?tab=contract-manufacturers"}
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
            billing_cycle={@billing_cycle}
            cycle_issued={@cycle_issued}
            usage={@usage}
            token_usage={@token_usage}
            organization={@organization}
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
                <div :if={Organization.distributor?(@organization)}>
                  <label class="td-cb">
                    <input
                      type="hidden"
                      name={@form[:auto_approve_distributor_shipments].name}
                      value="false"
                    />
                    <input
                      type="checkbox"
                      id="organization-auto-approve-distributor-shipments"
                      name={@form[:auto_approve_distributor_shipments].name}
                      value="true"
                      aria-describedby="organization-auto-approve-distributor-shipments-hint"
                      checked={
                        Phoenix.HTML.Form.normalize_value(
                          "checkbox",
                          @form[:auto_approve_distributor_shipments].value
                        )
                      }
                    /> Automatically approve mobile shipments
                  </label>
                  <p
                    id="organization-auto-approve-distributor-shipments-hint"
                    class="td-hint pl-6"
                  >
                    After a mobile packer submits a shipment, approve it immediately and issue its SSCC labels. Leave this off to require an administrator’s approval.
                  </p>
                </div>
              </div>
            </.form>

            <div
              :if={
                @tab == :contract_manufacturers and @portal != :distributor and
                  Authorization.can?(@current_scope, :integrations_manage)
              }
              id="contract-manufacturers-settings"
              class="td-contract-mfg"
            >
              <section class="td-card">
                <.td_card_header
                  title="Contract manufacturers"
                  subtitle="Companies that make your products. Your products and GS1 connection stay with this account."
                >
                  <:actions>
                    <.td_button
                      id="open-add-contract-manufacturer"
                      variant="primary"
                      glyph="plus"
                      phx-click="open_add_contract_manufacturer"
                    >Add manufacturer</.td_button>
                  </:actions>
                </.td_card_header>
                <p
                  :if={@contract_refreshing?}
                  id="contract-manufacturers-refreshing"
                  role="status"
                  class="td-note td-card-body"
                >
                  Checking with GS1…
                </p>
                <div class="td-list-table">
                  <table class="td-rows" id="contract-manufacturers-table">
                    <thead>
                      <tr>
                        <th>Manufacturer</th>
                        <th>GLN</th>
                        <th><span class="sr-only">Actions</span></th>
                      </tr>
                    </thead>
                    <tbody id="contract-manufacturers" phx-update="stream">
                      <tr id="contract-manufacturers-empty" class="hidden only:table-row">
                        <td colspan="3" class="td-sub">
                          No contract manufacturers yet. Use Add manufacturer to register one by its GLN.
                        </td>
                      </tr>
                      <tr
                        :for={{id, manufacturer} <- @streams.contract_manufacturers}
                        id={id}
                        class={[
                          @contract_directory && @contract_directory.id == manufacturer.id &&
                            "is-selected"
                        ]}
                      >
                        <td>{manufacturer.name}</td>
                        <td class="td-mono">{manufacturer.gln || manufacturer.gcp}</td>
                        <td class="td-row-actions">
                          <.td_button
                            :if={is_nil(manufacturer.gln)}
                            id={"contract-glns-#{manufacturer.id}"}
                            variant="secondary"
                            phx-click="lookup_contract_glns"
                            phx-value-id={manufacturer.id}
                          >View GLNs</.td_button>
                          <.td_button
                            id={"contract-add-site-#{manufacturer.id}"}
                            variant="secondary"
                            navigate={~p"/org/sites/new?contract_manufacturer_id=#{manufacturer.id}"}
                          >Add site</.td_button>
                          <.td_button
                            id={"contract-rename-#{manufacturer.id}"}
                            variant="secondary"
                            phx-click="edit_contract_manufacturer"
                            phx-value-id={manufacturer.id}
                          >Rename</.td_button>
                          <.td_button
                            id={"contract-remove-#{manufacturer.id}"}
                            variant="danger"
                            phx-click="confirm_remove_contract_manufacturer"
                            phx-value-id={manufacturer.id}
                          >Remove</.td_button>
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>
                <div class="td-card-body">
                  <p class="td-note">
                    Adding a site creates the manufacturer's premises at their verified GLN. Invite the manufacturer's staff through Web team and assign them to their site.
                  </p>
                </div>
              </section>

              <section :if={@contract_directory} id="contract-manufacturer-directory" class="td-card">
                <.td_card_header
                  title={"GLNs for #{@contract_directory.name}"}
                  subtitle="Pick a location to create it as a manufacturing site."
                />
                <div class="td-card-body">
                  <p :if={@contract_directory_source} id="contract-gln-source" class="td-note">
                    Source: {if @contract_directory_source == "local",
                      do: "GS1 Kenya registry",
                      else: "Verified by GS1"}.
                    <span :if={@contract_directory_complete?}>
                      All locally registered GLNs for this GCP are shown.
                    </span>
                    <span :if={!@contract_directory_complete?}>
                      This may only include the licensee GLN. Add a known missing GLN when creating a site.
                    </span>
                  </p>
                  <p :if={@contract_directory_loading?} role="status" class="td-note">
                    Loading GLNs…
                  </p>
                  <p :if={!@contract_directory_loading? and @contract_gln_count == 0} class="td-note">
                    No matching GLNs were returned.
                  </p>
                </div>
                <div class="td-list-table">
                  <table class="td-rows" id="contract-glns-table">
                    <thead>
                      <tr>
                        <th>Location</th><th>GLN</th><th>Address</th><th>
                          <span class="sr-only">Actions</span>
                        </th>
                      </tr>
                    </thead>
                    <tbody id="contract-manufacturer-glns" phx-update="stream">
                      <tr :for={{id, row} <- @streams.contract_glns} id={id}>
                        <td>{row["description"] || row["company_name"] || row["company"]}</td>
                        <td class="td-mono">{row["gln"]}</td>
                        <td class="is-wrap">{ThamaniDawa.GS1.GlnLocation.address(row)}</td>
                        <td class="td-row-actions">
                          <.td_button
                            variant="secondary"
                            navigate={
                              ~p"/org/sites/new?contract_manufacturer_id=#{@contract_directory.id}&gln=#{row["gln"]}"
                            }
                          >Add site</.td_button>
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </section>
              <.td_modal
                :if={@contract_adding?}
                id="contract-add"
                show
                title="Add contract manufacturer"
                subtitle="Enter their GLN. We verify it with GS1 and use the registered company name."
                on_cancel={JS.push("close_add_contract_manufacturer")}
              >
                <:body>
                  <.form
                    for={@contract_form}
                    id="contract-manufacturer-form"
                    phx-submit="add_contract_manufacturer"
                  >
                    <.input
                      field={@contract_form[:gln]}
                      label="Manufacturer GLN"
                      placeholder="13-digit GLN issued by GS1"
                      inputmode="numeric"
                      maxlength="13"
                      autocomplete="off"
                      phx-mounted={JS.focus()}
                      required
                    />
                  </.form>
                  <p
                    :if={@contract_error}
                    id="contract-manufacturer-error"
                    class="td-note"
                    role="alert"
                  >
                    {@contract_error}
                  </p>
                </:body>
                <:footer>
                  <.td_button
                    type="button"
                    variant="secondary"
                    label="Cancel"
                    phx-click={JS.exec("data-cancel", to: "#contract-add")}
                  />
                  <.td_button
                    id="add-contract-manufacturer"
                    type="submit"
                    form="contract-manufacturer-form"
                    variant="primary"
                    disabled={@contract_saving?}
                  >
                    {if @contract_saving?, do: "Checking with GS1…", else: "Add manufacturer"}
                  </.td_button>
                </:footer>
              </.td_modal>

              <.td_overlay_form
                :if={@contract_rename_form}
                id="contract-rename"
                title="Rename contract manufacturer"
                on_cancel={JS.push("cancel_contract_rename")}
              >
                <.form
                  for={@contract_rename_form}
                  id="contract-rename-form"
                  phx-submit="rename_contract_manufacturer"
                >
                  <.input field={@contract_rename_form[:name]} label="Manufacturer name" required />
                </.form>
              </.td_overlay_form>

              <.td_confirm
                :if={@contract_confirm_remove}
                id="contract-remove-confirm"
                title={"Remove #{@contract_confirm_remove.name}?"}
                body="Their sites must be removed or reassigned first. Batches and shipments already recorded are not affected."
                confirm="Remove"
                confirm_id="contract-remove-confirmed"
                confirm_value_id={@contract_confirm_remove.id}
                confirm_click="remove_contract_manufacturer"
                on_cancel={JS.push("cancel_remove_contract_manufacturer")}
              />
            </div>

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

  defp assign_cycle_usage(%{assigns: %{portal: :manufacturer}} = socket, {first, _last} = cycle) do
    usage =
      Manufacturing.issuance_by_product_since(socket.assigns.current_scope.organization_id, first)

    assign(socket,
      billing_cycle: cycle,
      usage: usage,
      cycle_issued: Enum.reduce(usage, 0, &(&1.serials + &2))
    )
  end

  defp assign_cycle_usage(socket, cycle),
    do: assign(socket, billing_cycle: cycle, cycle_issued: nil, usage: [])
end
