defmodule ThamaniDawaWeb.PlatformUsersLive do
  @moduledoc """
  All users registered on Thamani Dawa, with their usage, for platform
  operators (`Scope.platform_operator?/1`). Each row offers "Log in as".
  """
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.PlatformUsers
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.TimeFormat

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:deleting_user, nil)
     |> assign(:editing_organization, nil)
     |> assign(:editing_sites, [])
     |> assign(:can_edit_type?, Scope.healthcare_type_editor?(socket.assigns.current_scope))
     |> assign(:type_form, to_form(%{}, as: :healthcare_role))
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
  def handle_event("prompt_delete", %{"id" => id}, socket) do
    user = ThamaniDawa.Repo.get!(ThamaniDawa.Accounts.User, id)
    {:noreply, assign(socket, :deleting_user, user)}
  end

  def handle_event("cancel_delete", _params, socket),
    do: {:noreply, assign(socket, :deleting_user, nil)}

  def handle_event("delete_user", _params, socket) do
    case socket.assigns.deleting_user do
      nil ->
        {:noreply, socket}

      user ->
        case ThamaniDawa.Accounts.delete_organization_account(
               socket.assigns.current_scope,
               user.id
             ) do
          {:ok, _user} ->
            {:noreply,
             socket
             |> put_flash(:info, "Organization, all its accounts and related data deleted.")
             |> push_navigate(to: path(socket.assigns.filters))}

          {:error, reason} ->
            {:noreply,
             socket
             |> assign(:deleting_user, nil)
             |> put_flash(:error, ThamaniDawa.Accounts.deletion_error(reason))}
        end
    end
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, push_patch(socket, to: path(%{socket.assigns.filters | search: search}))}
  end

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ["organization_id", "status"] do
    filters = Map.put(socket.assigns.filters, String.to_existing_atom(field), value)
    {:noreply, push_patch(socket, to: path(filters))}
  end

  def handle_event("edit_type", _params, %{assigns: %{can_edit_type?: false}} = socket),
    do: {:noreply, socket}

  def handle_event("edit_type", %{"id" => user_id}, socket) do
    row = Enum.find(socket.assigns.rows, &(to_string(&1.user.id) == user_id))

    if row && row.organization do
      sites =
        row.organization.id
        |> Sites.list_sites()
        |> Enum.filter(&is_nil(&1.contract_manufacturer_id))

      site = List.first(sites)
      role = if site && :manufacturing in site.activities, do: "manufacturer", else: "distributor"

      {:noreply,
       socket
       |> assign(:editing_organization, row.organization)
       |> assign(:editing_sites, sites)
       |> assign(
         :type_form,
         to_form(%{"site_id" => site && site.id, "role" => role}, as: :healthcare_role)
       )}
    else
      {:noreply, put_flash(socket, :error, "This user has no organization to edit.")}
    end
  end

  def handle_event("cancel_edit_type", _params, socket),
    do: {:noreply, assign(socket, :editing_organization, nil)}

  def handle_event("save_type", %{"healthcare_role" => params}, socket) do
    save_type(socket, socket.assigns.editing_organization, params)
  end

  defp save_type(socket, nil, _params), do: {:noreply, socket}

  defp save_type(socket, organization, params) do
    case Organizations.set_healthcare_role(
           socket.assigns.current_scope,
           organization.id,
           params["site_id"],
           params["role"]
         ) do
      {:ok, _updated} ->
        {:noreply,
         socket
         |> put_flash(:info, "Organization and site type updated.")
         |> push_navigate(to: path(socket.assigns.filters))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Choose a valid site and organization type.")}
    end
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
        <div id="platform-users-overview" class="td-stats td-list-stats">
          <.td_stat caption="Registered users" value={number(@overview.total_users)} />
          <.td_stat caption="Active accounts" value={number(@overview.active_users)} />
          <.td_stat caption="Signed in, last 30 days" value={number(@overview.signed_in_recently)} />
          <.td_stat caption="Joined, last 30 days" value={number(@overview.new_users)} />
        </div>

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
                    :if={row.user.id != @current_scope.user.id}
                    id={"delete-user-#{row.user.id}"}
                    variant="danger"
                    label="Delete account"
                    phx-click="prompt_delete"
                    phx-value-id={row.user.id}
                  />

                  <.td_button
                    :if={@can_edit_type? && row.organization}
                    id={"edit-type-#{row.user.id}"}
                    phx-click="edit_type"
                    phx-value-id={row.user.id}
                    label="Edit type"
                  />
                  <.td_button
                    :if={can_log_in_as?(row.user, @current_scope)}
                    id={"log-in-as-#{row.user.id}"}
                    href={~p"/admin/users/#{row.user.id}/impersonate"}
                    method="post"
                    label="View"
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
      <.td_modal
        :if={@editing_organization}
        id="edit-organization-type-modal"
        show
        title="Edit organization and site type"
        subtitle={@editing_organization.name}
        on_cancel={JS.push("cancel_edit_type")}
      >
        <:body>
          <.form
            for={@type_form}
            id="operator-healthcare-role-form"
            phx-submit="save_type"
            class="td-stack"
          >
            <p class="td-note">
              Choose the site to correct. Other sites keep their type. The next GS1 sign-in reapplies the healthcare sector registered with GS1 Kenya.
            </p>
            <.input
              field={@type_form[:site_id]}
              type="select"
              label="Site"
              required
              prompt="Select site"
              options={Enum.map(@editing_sites, &{&1.name, &1.id})}
            />
            <.input
              field={@type_form[:role]}
              type="select"
              label="Type"
              required
              options={[{"Manufacturer", "manufacturer"}, {"Distributor", "distributor"}]}
            />
            <p :if={@editing_sites == []} class="td-note">
              This organization has no owned sites to edit.
            </p>
          </.form>
        </:body>
        <:footer>
          <.td_button id="operator-type-cancel" label="Cancel" phx-click="cancel_edit_type" />
          <.td_button
            id="operator-type-save"
            variant="primary"
            label="Save type"
            type="submit"
            form="operator-healthcare-role-form"
            disabled={@editing_sites == []}
          />
        </:footer>
      </.td_modal>
      <.td_confirm
        :if={@deleting_user}
        id="delete-account-confirm"
        title="Delete this organization and all its accounts permanently?"
        subtitle={@deleting_user.email}
        body="This permanently deletes the entire organization, all its users, products, batches, inventory, shipments and related records. Other users in this organization will also lose access. This cannot be undone."
        confirm="Delete account"
        confirm_click="delete_user"
        confirm_id="confirm-delete-account"
        on_cancel={JS.push("cancel_delete")}
      />
    </Layouts.operator_shell>
    """
  end
end
