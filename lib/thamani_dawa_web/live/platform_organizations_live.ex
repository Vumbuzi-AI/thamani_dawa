defmodule ThamaniDawaWeb.PlatformOrganizationsLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Organizations
  alias ThamaniDawa.PlatformMonitoring
  alias ThamaniDawa.Sites

  def mount(_params, _session, socket) do
    summaries = PlatformMonitoring.list_organization_summaries()

    {:ok,
     socket
     |> assign(:search, "")
     |> assign(:summaries, summaries)
     |> assign(:filtered, summaries)
     |> assign(:selected, nil)
     |> assign(:sites, [])
     |> assign(:role_form, to_form(%{}, as: :healthcare_role))}
  end

  def handle_params(%{"id" => id}, _uri, socket) do
    selected =
      Enum.find(socket.assigns.summaries, fn summary ->
        to_string(summary.organization.id) == id
      end)

    sites = if selected, do: Sites.list_sites(selected.organization.id), else: []
    {:noreply, socket |> assign(:selected, selected) |> assign(:sites, sites)}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, :selected, nil)}
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply,
     socket
     |> assign(:search, search)
     |> assign(:filtered, filter_by_search(socket.assigns.summaries, search))}
  end

  def handle_event("set_healthcare_role", %{"healthcare_role" => params}, socket) do
    case socket.assigns.selected do
      nil ->
        {:noreply, put_flash(socket, :error, "Choose an organization first.")}

      selected ->
        case Organizations.set_healthcare_role(
               socket.assigns.current_scope,
               selected.organization.id,
               params["site_id"],
               params["role"]
             ) do
          {:ok, _organization} ->
            {:noreply,
             socket
             |> put_flash(:info, "Organization and site type updated.")
             |> push_navigate(to: ~p"/platform/organizations/#{selected.organization.id}")}

          {:error, _reason} ->
            {:noreply,
             put_flash(socket, :error, "The organization and site could not be updated.")}
        end
    end
  end

  defp filter_by_search(summaries, ""), do: summaries

  defp filter_by_search(summaries, search) do
    search = String.downcase(String.trim(search))

    Enum.filter(summaries, fn summary ->
      String.contains?(String.downcase(summary.organization.name), search)
    end)
  end

  defp operating_models(%{operating_models: models}) when is_list(models),
    do: Enum.map_join(models, " · ", &Phoenix.Naming.humanize/1)

  defp operating_models(_organization), do: "—"

  defp status(%{is_active: true}), do: :active
  defp status(%{is_active: false}), do: :inactive

  defp last_activity(nil), do: "No audited activity"
  defp last_activity(timestamp), do: ThamaniDawaWeb.TimeFormat.datetime(timestamp)

  def render(assigns) do
    ~H"""
    <Layouts.platform_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path="/platform/organizations"
      crumb={
        if @live_action == :show && @selected, do: @selected.organization.name, else: "Organizations"
      }
    >
      <.td_list_page
        title="Organizations"
        subtitle="Businesses registered on the platform, with their sites, users, and recent activity."
      >
        <:filters>
          <.td_table_search
            id="platform-org-table-search"
            value={@search}
            placeholder="Search organization name"
          />
        </:filters>
        <.table
          id="platform-organizations"
          rows={@filtered}
          row_click={
            fn summary -> JS.navigate(~p"/platform/organizations/#{summary.organization.id}") end
          }
        >
          <:col :let={summary} label="Organization">{summary.organization.name}</:col>
          <:col :let={summary} label="Activities">
            {operating_models(summary.organization)}
          </:col>
          <:col :let={summary} label="Sites">{number(summary.sites_count)}</:col>
          <:col :let={summary} label="Users">{number(summary.users_count)}</:col>
          <:col :let={summary} label="Last activity">
            {last_activity(summary.last_activity_at)}
          </:col>
          <:col :let={summary} label="Status">
            <.status_badge status={status(summary.organization)} />
          </:col>
          <:empty_state>
            <.blank_state
              icon="hero-building-office-2"
              title={
                if @search != "",
                  do: "No organizations match your search",
                  else: "No organizations yet"
              }
            >
              {if @search != "",
                do: "Try a different search term.",
                else: "Organizations will appear here once they register on the platform."}
            </.blank_state>
          </:empty_state>
        </.table>
        <div
          :if={@live_action == :show && @selected}
          id="platform-organization-detail"
          class="td-card"
          style="margin-top:16px;padding:16px"
        >
          <.td_page_header
            title={@selected.organization.name}
            subtitle="Organization record and healthcare classification."
          />
          <dl class="td-kv-grid is-pad is-3">
            <div class="td-kv">
              <dt class="td-kv-label">Activities</dt>
              <dd class="td-kv-value">{operating_models(@selected.organization)}</dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">Sites</dt>
              <dd class="td-kv-value">{number(@selected.sites_count)}</dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">Users</dt>
              <dd class="td-kv-value">{number(@selected.users_count)}</dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">Last activity</dt>
              <dd class="td-kv-value">{last_activity(@selected.last_activity_at)}</dd>
            </div>
            <div class="td-kv">
              <dt class="td-kv-label">Status</dt>
              <dd class="td-kv-value"><.status_badge status={status(@selected.organization)} /></dd>
            </div>
          </dl>
          <.form
            for={@role_form}
            id="platform-healthcare-role-form"
            phx-submit="set_healthcare_role"
            class="td-stack"
          >
            <.td_card_header title="Healthcare classification" />
            <p class="td-note">
              Superadmin correction for this organization and the selected site. The next GS1 sign-in reapplies the sector registered with GS1 Kenya. Contract manufacturer sites keep their manufacturing type.
            </p>
            <.input
              field={@role_form[:site_id]}
              type="select"
              label="Site"
              required
              prompt="Select site"
              options={
                for site <- @sites, is_nil(site.contract_manufacturer_id), do: {site.name, site.id}
              }
            />
            <.input
              field={@role_form[:role]}
              type="select"
              label="Organization and site type"
              required
              prompt="Select type"
              options={[{"Manufacturer", "manufacturer"}, {"Distributor", "distributor"}]}
            />
            <.td_button
              id="platform-healthcare-role-save"
              type="submit"
              variant="primary"
              label="Save type"
            />
          </.form>
        </div>
        <div :if={@live_action == :show && is_nil(@selected)} class="td-empty-state">
          <p class="td-empty-state-title">Organization not found</p>
          <.td_button label="Back to organizations" navigate={~p"/platform/organizations"} />
        </div>
      </.td_list_page>
    </Layouts.platform_shell>
    """
  end
end
