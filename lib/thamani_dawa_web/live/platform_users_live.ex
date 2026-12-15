defmodule ThamaniDawaWeb.PlatformUsersLive do
  @moduledoc """
  All users registered on Thamani Dawa, with their usage, for platform
  operators (`Scope.platform_operator?/1`). Each row offers "Log in as".
  """
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.PlatformUsers
  alias ThamaniDawaWeb.TimeFormat

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "All users")
     |> assign(:overview, PlatformUsers.overview())
     |> assign(:organizations, PlatformUsers.list_organizations())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filters = %{
      search: params["search"] || "",
      organization_id: params["organization_id"] || "",
      status: params["status"] || ""
    }

    page =
      PlatformUsers.list_users(
        search: filters.search,
        organization_id: filters.organization_id,
        status: filters.status,
        page: parse_page(params["page"])
      )

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:page_info, Map.delete(page, :entries))
     |> assign(:rows, page.entries)}
  end

  @impl true
  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, push_patch(socket, to: path(%{socket.assigns.filters | search: search}))}
  end

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ["organization_id", "status"] do
    filters = Map.put(socket.assigns.filters, String.to_existing_atom(field), value)
    {:noreply, push_patch(socket, to: path(filters))}
  end

  defp path(filters) do
    query = filters |> Enum.reject(fn {_k, v} -> v in [nil, ""] end) |> Map.new()
    ~p"/admin/users?#{query}"
  end

  defp parse_page(nil), do: 1

  defp parse_page(page) do
    case Integer.parse(page) do
      {n, ""} when n > 0 -> n
      _ -> 1
    end
  end

  defp roles(user), do: Enum.map_join(user.roles, ", ", &Phoenix.Naming.humanize/1)

  defp can_log_in_as?(user, current_scope) do
    user.is_active and user.id != current_scope.user.id and :superadmin not in user.roles
  end

  defp last_seen(nil), do: "Never"
  defp last_seen(at), do: TimeFormat.date(at)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.operator_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path="/admin/users"
      crumb="All users"
    >
      <.td_list_page
        title="All users"
        subtitle={"Everyone registered on Thamani Dawa. Usage covers the last #{PlatformUsers.usage_window_days()} days."}
      >
        <dl id="platform-users-overview" class="td-kv-grid is-pad is-3 td-card">
          <div class="td-kv">
            <dt class="td-kv-label">Registered users</dt>
            <dd class="td-kv-value">{number(@overview.total_users)}</dd>
          </div>
          <div class="td-kv">
            <dt class="td-kv-label">Active accounts</dt>
            <dd class="td-kv-value">{number(@overview.active_users)}</dd>
          </div>
          <div class="td-kv">
            <dt class="td-kv-label">Signed in, last 30 days</dt>
            <dd class="td-kv-value">{number(@overview.signed_in_recently)}</dd>
          </div>
          <div class="td-kv">
            <dt class="td-kv-label">Joined, last 30 days</dt>
            <dd class="td-kv-value">{number(@overview.new_users)}</dd>
          </div>
        </dl>

        <:filters>
          <.td_table_search
            id="platform-users-search"
            class="is-full"
            value={@filters.search}
            placeholder="Search name, email or organization"
          />
          <div class="td-filter-row">
            <.td_filter_menu
              id="platform-users"
              field="organization_id"
              label="Organization"
              searchable
              value={@filters.organization_id}
              options={[
                {"", "Any"} | Enum.map(@organizations, fn {id, name} -> {to_string(id), name} end)
              ]}
            />
            <.td_filter_menu
              id="platform-users"
              field="status"
              label="Status"
              value={@filters.status}
              options={[{"", "Any"}, {"active", "Active"}, {"inactive", "Inactive"}]}
            />
            <span class="td-sub">{number(@page_info.total_entries)} users</span>
          </div>
        </:filters>

        <div class="td-list-table">
          <table id="platform-users" class="td-rows">
            <thead>
              <tr>
                <th>User</th>
                <th>Organization</th>
                <th>Roles</th>
                <th>Logins</th>
                <th>Actions</th>
                <th>Last seen</th>
                <th>Joined</th>
                <th>Status</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @rows} id={"platform-user-#{row.user.id}"}>
                <td>
                  {row.user.name || "—"} <span class="td-sub">{row.user.email}</span>
                </td>
                <td>{(row.organization && row.organization.name) || "—"}</td>
                <td>{roles(row.user)}</td>
                <td class="is-num">{number(row.logins)}</td>
                <td class="is-num">{number(row.actions)}</td>
                <td class="td-sub">{last_seen(row.last_seen_at)}</td>
                <td class="td-sub">{TimeFormat.date(row.user.inserted_at)}</td>
                <td>
                  <.td_badge
                    tone={if(row.user.is_active, do: "success", else: "neutral")}
                    label={if(row.user.is_active, do: "Active", else: "Inactive")}
                  />
                </td>
                <td class="td-row-actions">
                  <.td_button
                    :if={can_log_in_as?(row.user, @current_scope)}
                    id={"log-in-as-#{row.user.id}"}
                    href={~p"/admin/users/#{row.user.id}/impersonate"}
                    method="post"
                    label="Log in as"
                    glyph="sign-in"
                  />
                </td>
              </tr>
              <tr :if={@rows == []}>
                <td colspan="9" class="td-sub">No users match these filters.</td>
              </tr>
            </tbody>
          </table>
        </div>

        <.pagination page={@page_info} path={path(@filters)} patch noun="users" />
      </.td_list_page>
    </Layouts.operator_shell>
    """
  end
end
