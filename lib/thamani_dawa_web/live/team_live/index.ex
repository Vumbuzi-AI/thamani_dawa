defmodule ThamaniDawaWeb.TeamLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Authorization.{Catalog, OrgRole}
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawaWeb.DistributorPagination

  @default_filters %{role: "", site_id: "", status: ""}

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    {:ok,
     socket
     |> assign(:deleting_user, nil)
     |> assign(:org_roles, Authorization.list_roles(organization_id))
     |> assign(:selected_org_role_ids, [])
     |> assign(:search, "")
     |> assign(:filters, @default_filters)
     |> assign(:editing_user, nil)
     |> assign(:confirming_user, nil)
     |> assign(:selected_roles, [])
     |> assign(:page, 1)
     |> assign(:page_info, %{page_number: 1, total_pages: 1, total_entries: 0})
     |> assign_lists()}
  end

  def handle_params(%{"return_to" => "onboarding"}, _url, socket) do
    {:noreply, push_navigate(socket, to: ~p"/onboarding")}
  end

  def handle_params(params, _url, socket) do
    page = String.to_integer(Map.get(params, "page", "1"))
    search = Map.get(params, "search", "")

    socket =
      socket
      |> assign(:page, page)
      |> assign(:search, search)
      |> assign_lists()

    {form, user, checked_site_ids, selected_roles, selected_org_role_ids} =
      case socket.assigns.live_action do
        :new ->
          {to_form(User.invite_changeset(%User{}, %{}), as: :user), nil, [], [], []}

        :edit ->
          user_id = String.to_integer(params["id"])
          organization_id = socket.assigns.current_scope.organization_id
          user = Accounts.get_user!(organization_id, user_id)

          {to_form(User.edit_changeset(user, %{}), as: :user), user,
           Enum.map(user.sites, & &1.id), Enum.map(user.roles, &to_string/1),
           Enum.map(Authorization.assigned_role_ids(user), &to_string/1)}

        _ ->
          {nil, nil, [], [], []}
      end

    {:noreply,
     socket
     |> assign(:form, form)
     |> assign(:editing_user, user)
     |> assign(:checked_site_ids, checked_site_ids)
     |> assign(:selected_roles, selected_roles)
     |> assign(:selected_org_role_ids, selected_org_role_ids)
     |> assign(:back_path, back_path(params))}
  end

  def handle_event("save", %{"user" => attrs}, socket) do
    %{organization_id: organization_id, user: admin} = socket.assigns.current_scope
    invite_user(socket, organization_id, admin, attrs, org_role_ids_from(attrs))
  end

  def handle_event("save_edit", %{"user" => attrs}, socket) do
    %{organization_id: organization_id} = socket.assigns.current_scope
    user_id = socket.assigns.editing_user.id

    org_role_ids = org_role_ids_from(attrs)

    case Accounts.update_user(organization_id, user_id, attrs) do
      {:ok, user} ->
        case Authorization.assign_roles(socket.assigns.current_scope, user, org_role_ids) do
          {:ok, _user} ->
            {:noreply,
             socket
             |> put_flash(:info, "#{user.name} updated successfully.")
             |> assign_lists()
             |> push_patch(to: ~p"/org/team")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, role_error(reason))}
        end

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :user))}
    end
  end

  def handle_event("form_change", %{"user" => attrs}, socket) do
    selected_roles = attrs |> Map.get("roles", []) |> Enum.reject(&(&1 == ""))
    selected_org_role_ids = org_role_ids_from(attrs)

    checked_site_ids =
      attrs
      |> Map.get("site_ids", [])
      |> List.wrap()
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&String.to_integer/1)

    {:noreply,
     socket
     |> assign(:selected_roles, selected_roles)
     |> assign(:selected_org_role_ids, selected_org_role_ids)
     |> assign(:checked_site_ids, checked_site_ids)}
  end

  def handle_event("prompt_delete", %{"id" => id}, socket) do
    user = Accounts.get_user!(socket.assigns.current_scope.organization_id, String.to_integer(id))
    {:noreply, assign(socket, :deleting_user, user)}
  end

  def handle_event("cancel_delete", _params, socket),
    do: {:noreply, assign(socket, :deleting_user, nil)}

  def handle_event("delete_user", _params, socket) do
    case socket.assigns.deleting_user do
      nil ->
        {:noreply, socket}

      user ->
        case ThamaniDawa.Accounts.delete_user(socket.assigns.current_scope, user.id) do
          {:ok, _user} ->
            {:noreply,
             socket |> put_flash(:info, "Account deleted.") |> push_navigate(to: ~p"/org/team")}

          {:error, reason} ->
            {:noreply,
             socket
             |> assign(:deleting_user, nil)
             |> put_flash(:error, ThamaniDawa.Accounts.deletion_error(reason))}
        end
    end
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, socket |> assign(search: search, page: 1) |> assign_lists()}
  end

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ["role", "site_id", "status"] do
    key = String.to_existing_atom(field)

    {:noreply,
     socket |> assign(:filters, %{socket.assigns.filters | key => value}) |> assign_lists()}
  end

  def handle_event("clear_filters", _params, socket) do
    {:noreply, socket |> assign(:filters, @default_filters) |> assign_lists()}
  end

  def handle_event("toggle_active", %{"id" => id}, socket) do
    %{organization_id: organization_id, user: admin} = socket.assigns.current_scope
    user = Accounts.get_user!(organization_id, String.to_integer(id))
    active? = not user.is_active

    case Accounts.set_user_active(organization_id, admin.id, user.id, active?) do
      {:ok, updated_user} ->
        action = if updated_user.is_active, do: "reactivated", else: "deactivated"

        socket =
          socket
          |> assign(:confirming_user, nil)
          |> put_flash(:info, "#{updated_user.name} #{action}.")
          |> assign_lists()

        socket = after_toggle_active(socket, updated_user)

        {:noreply, socket}

      {:error, :cannot_deactivate_self} ->
        {:noreply, put_flash(socket, :error, "You cannot deactivate your own account.")}

      {:error, :last_active_admin} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Assign another active admin before deactivating this account."
         )}

      {:error, :unauthorized} ->
        {:noreply, put_flash(socket, :error, "You are not allowed to change account access.")}
    end
  end

  def handle_event("prompt_deactivate", %{"id" => id}, socket) do
    user = Accounts.get_user!(socket.assigns.current_scope.organization_id, String.to_integer(id))
    {:noreply, assign(socket, :confirming_user, user)}
  end

  def handle_event("cancel_deactivate", _params, socket) do
    {:noreply, assign(socket, :confirming_user, nil)}
  end

  defp after_toggle_active(socket, updated_user) do
    if socket.assigns.live_action == :edit do
      if updated_user.is_active do
        assign(socket, :editing_user, updated_user)
      else
        push_patch(socket, to: ~p"/org/team")
      end
    else
      socket
    end
  end

  defp invite_user(socket, organization_id, admin, attrs, org_role_ids) do
    case Accounts.invite_user(organization_id, admin.id, attrs) do
      {:ok, user, encoded_token} ->
        Accounts.deliver_user_invite(
          user,
          socket.assigns.organization.name,
          admin.name,
          encoded_token,
          fn token ->
            url(~p"/invites/#{token}")
          end
        )

        case Authorization.assign_roles(socket.assigns.current_scope, user, org_role_ids) do
          {:ok, _user} -> {:noreply, finish_invite(socket, user)}
          {:error, reason} -> {:noreply, put_flash(socket, :error, role_error(reason))}
        end

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :user))}
    end
  end

  defp finish_invite(socket, user) do
    socket
    |> put_flash(:info, "Invite sent to #{user.email}.")
    |> assign_lists()
    |> return_after_invite()
  end

  defp back_path(%{"return_to" => "dashboard"}), do: ~p"/org/dashboard"
  defp back_path(_params), do: ~p"/org/team"

  defp return_after_invite(socket) do
    if socket.assigns.back_path == ~p"/org/dashboard" do
      push_navigate(socket, to: socket.assigns.back_path)
    else
      assign(socket, :live_action, :index)
    end
  end

  defp assign_lists(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    page = socket.assigns.page
    sites = Sites.list_sites(organization_id)

    filtered =
      organization_id
      |> Accounts.list_users()
      |> Enum.sort_by(& &1.id)
      |> filter_by_search(socket.assigns.search)
      |> filter_by_role(socket.assigns.filters.role)
      |> filter_by_site(socket.assigns.filters.site_id)
      |> filter_by_status(socket.assigns.filters.status)

    page_result = DistributorPagination.page(filtered, page, 8)

    socket
    |> assign(:users, page_result.entries)
    |> assign(:sites, sites)
    |> assign(:page_info, page_result)
    |> assign_new(:organization, fn -> Organizations.get_organization!(organization_id) end)
  end

  defp filter_by_search(users, ""), do: users

  defp filter_by_search(users, search) do
    search = String.downcase(String.trim(search))

    Enum.filter(users, fn user ->
      [user.name, user.email]
      |> Enum.filter(& &1)
      |> Enum.any?(&String.contains?(String.downcase(&1), search))
    end)
  end

  defp filter_by_role(users, ""), do: users

  defp filter_by_role(users, role) do
    role = String.to_existing_atom(role)
    Enum.filter(users, &(role in &1.roles))
  end

  defp filter_by_site(users, ""), do: users

  defp filter_by_site(users, site_id) do
    Enum.filter(users, fn user -> Enum.any?(user.sites, &(to_string(&1.id) == site_id)) end)
  end

  defp filter_by_status(users, ""), do: users
  defp filter_by_status(users, "invited"), do: Enum.filter(users, &(status(&1) == :invited))
  defp filter_by_status(users, "active"), do: Enum.filter(users, &(status(&1) == :active))
  defp filter_by_status(users, "inactive"), do: Enum.filter(users, &(status(&1) == :inactive))

  defp org_role_ids_from(attrs) do
    attrs
    |> Map.get("org_role_ids", [])
    |> List.wrap()
    |> Enum.reject(&(&1 in [nil, ""]))
  end

  defp role_error(:cannot_edit_self), do: "You cannot edit your own roles."

  defp role_error(:cannot_grant_unheld_capability),
    do: "You cannot grant a permission you do not hold."

  defp role_error(:last_roles_manager),
    do: "The organization must keep at least one role manager."

  defp role_error(:invalid_role), do: "Select a valid role."
  defp role_error(reason), do: "The role assignment could not be saved (#{inspect(reason)})."

  defp active_filter_count(filters) do
    Enum.count([filters.role != "", filters.site_id != "", filters.status != ""], & &1)
  end

  defp sites_summary([]), do: "—"
  defp sites_summary(sites), do: Enum.map_join(sites, ", ", & &1.name)

  defp compatible_sites(_sites, roles) when roles in [[], nil], do: []
  defp compatible_sites(_sites, ["admin"]), do: []

  defp compatible_sites(sites, roles) do
    clinical_roles = Enum.reject(roles, &(&1 == "admin"))

    if clinical_roles == [] do
      []
    else
      Enum.filter(sites, fn site ->
        Enum.any?(clinical_roles, &site_matches_role?(site, &1))
      end)
    end
  end

  defp site_matches_role?(site, "pharmacist"), do: Site.pharmacy?(site)
  defp site_matches_role?(site, "lab_technician"), do: Site.lab?(site)
  defp site_matches_role?(site, "distributor"), do: Site.distribution?(site)
  defp site_matches_role?(_site, _role), do: true

  defp role_copy(role) when not is_binary(role), do: role_copy(to_string(role))
  defp role_copy("pharmacist"), do: "Dispense and sell at pharmacy sites."
  defp role_copy("lab_technician"), do: "Run orders at lab sites."
  defp role_copy("admin"), do: "Every site in the organization."
  defp role_copy("distributor"), do: "Receive, pack, and ship at warehouse sites."
  defp role_copy("manufacturer"), do: "Commission, pack, and ship from manufacturing sites."
  defp role_copy(_role), do: nil

  attr :org_roles, :list, required: true
  attr :selected_org_role_ids, :list, required: true

  defp org_role_selector(assigns) do
    assigns =
      assign(
        assigns,
        :access_summary,
        access_summary(assigns.org_roles, assigns.selected_org_role_ids)
      )

    ~H"""
    <div class="td-pick-section">
      <div class="td-pick-head">
        <b>Access roles</b>
        <span>
          {if @selected_org_role_ids == [],
            do: "What they can do",
            else: "#{length(@selected_org_role_ids)} selected"}
        </span>
      </div>
      <input type="hidden" name="user[org_role_ids][]" value="" />
      <div id="org-role-grid" class="td-role-grid is-compact">
        <label
          :for={role <- @org_roles}
          title={role.name}
          class={["td-role-card", to_string(role.id) in @selected_org_role_ids && "is-selected"]}
        >
          <input
            type="checkbox"
            name="user[org_role_ids][]"
            value={role.id}
            checked={to_string(role.id) in @selected_org_role_ids}
            class="size-4 shrink-0 rounded accent-[var(--color-td-accent)] cursor-pointer"
          />
          <span>
            <b>{role.name}</b>
            <span>
              {number(length(role.capabilities || []))} permissions · {number(role.member_count)} {if role.member_count ==
                                                                                                        1,
                                                                                                      do:
                                                                                                        "member",
                                                                                                      else:
                                                                                                        "members"}
            </span>
          </span>
        </label>
      </div>

      <div :if={@access_summary != []} id="access-summary" class="td-pick-summary">
        <p>They will be able to</p>
        <div>
          <.td_badge :for={label <- @access_summary} tone="neutral" label={label} />
        </div>
      </div>
    </div>
    """
  end

  defp access_summary(roles, selected_ids) do
    roles
    |> Enum.filter(fn role -> to_string(role.id) in selected_ids end)
    |> Enum.flat_map(&OrgRole.capability_atoms/1)
    |> Enum.uniq()
    |> Enum.map(fn key -> key |> Catalog.get() |> Map.get(:label) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.sort()
  end

  attr :selected_roles, :list, required: true
  attr :errors, :list, default: []
  attr :organization, :map, required: true

  defp role_checkboxes(assigns) do
    ~H"""
    <div class="td-pick-section">
      <div class="td-pick-head"><b>Roles</b> <span>Where they work</span></div>
      <input type="hidden" name="user[roles][]" value="" />
      <div id="role-grid" class="td-role-grid is-roles">
        <label
          :for={role <- User.assignable_roles(@organization.operating_models)}
          class={["td-role-card", to_string(role) in @selected_roles && "is-selected"]}
        >
          <input
            type="checkbox"
            name="user[roles][]"
            value={role}
            checked={to_string(role) in @selected_roles}
            class="size-4 shrink-0 rounded accent-[var(--color-td-accent)] cursor-pointer"
          />
          <span>
            <b>{Phoenix.Naming.humanize(role)}</b> <span>{role_copy(role)}</span>
          </span>
        </label>
      </div>

      <p :for={error <- @errors} class="mt-2 text-xs text-red-700">{translate_error(error)}</p>
    </div>
    """
  end

  attr :sites, :list, required: true
  attr :all_sites, :list, default: []
  attr :checked_site_ids, :list, required: true
  attr :selected_roles, :list, default: []
  attr :errors, :list, default: []

  defp site_checkboxes(assigns) do
    assigns = assign_new(assigns, :selected_roles, fn -> [] end)

    ~H"""
    <div id="user-site-checkboxes" class="td-pick-section">
      <div class="td-pick-head">
        <b>Sites</b>
        <span :if={@selected_roles != [] and @selected_roles != ["admin"]}>
          {length(@checked_site_ids)} of {length(@sites)} selected
        </span>
        <span :if={@selected_roles == ["admin"]}>Admins cover every site</span>
      </div>
      <select name="user[site_ids][]" class="hidden" multiple>
        <option value="">None</option>

        <option
          :for={site <- if @all_sites != [], do: @all_sites, else: @sites}
          value={to_string(site.id)}
        >
          {site.name}
        </option>
      </select>

      <div :if={@selected_roles == []} class="td-pick-note">
        <.icon name="hero-lock-closed" class="size-4 shrink-0" />
        <span>Pick a role above to see the sites it can work at.</span>
      </div>

      <div :if={@selected_roles != [] and @selected_roles != ["admin"]}>
        <div :if={@sites == []} class="td-pick-note">
          <.icon name="hero-building-office-2" class="size-4 shrink-0" />
          <span>No sites match this role yet.</span>
        </div>

        <div :if={length(@sites) > 1} class="td-pick-search">
          <.icon name="hero-magnifying-glass" class="td-pick-search-icon" />
          <input
            type="text"
            id="site-search"
            placeholder="Search sites"
            oninput="
              const q = this.value.toLowerCase();
              document.querySelectorAll('#site-checkbox-list label').forEach(lbl => {
                lbl.style.display = lbl.querySelector('b').textContent.toLowerCase().includes(q) ? '' : 'none';
              });
            "
            autocomplete="off"
          />
        </div>

        <div
          :if={@sites != []}
          id={if length(@sites) > 1, do: "site-checkbox-list", else: "site-single"}
          class="td-role-grid is-compact"
        >
          <label
            :for={site <- @sites}
            title={site.name}
            class={[
              "td-role-card",
              (match?([_], @sites) or site.id in @checked_site_ids) && "is-selected"
            ]}
          >
            <input
              type="checkbox"
              id={"user_site_ids_#{site.id}"}
              name="user[site_ids][]"
              value={site.id}
              checked={match?([_], @sites) or site.id in @checked_site_ids}
              class="size-4 shrink-0 rounded accent-[var(--color-td-accent)] cursor-pointer"
            />
            <span><b>{site.name}</b></span>
          </label>
        </div>
      </div>

      <p :for={error <- @errors} class="mt-2 text-xs text-red-700">{translate_error(error)}</p>
    </div>
    """
  end

  defp status(%User{is_active: false}), do: :inactive
  defp status(%User{hashed_password: nil, gs1_sso_sub: nil}), do: :invited
  defp status(%User{}), do: :active

  def render(assigns) do
    ~H"""
    <Layouts.org_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/org/team"}
    >
      <.td_list_page title="Team" subtitle="Search, filter, and manage your team.">
        <:actions>
          <.td_button variant="primary" label="Invite staff" glyph="plus" patch={~p"/org/team/new"} />
        </:actions>

        <:filters>
          <.td_table_search
            id="team-table-search"
            value={@search}
            placeholder="Search name or email"
          />
          <.td_filter_menu
            id="team"
            field="role"
            label="Role"
            value={@filters.role}
            options={[
              {"", "Any"}
              | Enum.map(User.assignable_roles(), &{to_string(&1), Phoenix.Naming.humanize(&1)})
            ]}
          />
          <.td_filter_menu
            id="team"
            field="site_id"
            label="Site"
            value={to_string(@filters.site_id)}
            options={[{"", "Any"} | Enum.map(@sites, &{to_string(&1.id), &1.name})]}
          />
          <.td_filter_menu
            id="team"
            field="status"
            label="Status"
            value={@filters.status}
            options={[
              {"", "Any"},
              {"active", "Active"},
              {"invited", "Invited"},
              {"inactive", "Inactive"}
            ]}
          />
        </:filters>

        <.td_overlay_form
          :if={@live_action == :new}
          id="invite"
          title="Invite a staff member"
          submit="Send invite"
          on_cancel={
            if @back_path in [~p"/org/dashboard", ~p"/onboarding"],
              do: JS.navigate(@back_path),
              else: JS.patch(@back_path)
          }
        >
          <form id="invite-form" phx-submit="save" phx-change="form_change">
            <.input field={@form[:name]} label="Name" required />
            <.input field={@form[:email]} type="email" label="Email" required />
            <.role_checkboxes
              selected_roles={@selected_roles}
              errors={@form[:roles].errors}
              organization={@organization}
            />
            <.org_role_selector
              org_roles={@org_roles}
              selected_org_role_ids={@selected_org_role_ids}
            />
            <.site_checkboxes
              :if={@selected_roles != ["admin"]}
              sites={compatible_sites(@sites, @selected_roles)}
              all_sites={@sites}
              checked_site_ids={@checked_site_ids}
              selected_roles={@selected_roles}
            />
            <div
              :if={"admin" in @selected_roles}
              class="flex items-center gap-2.5 text-xs text-thamani-pewter bg-thamani-stone/40 border border-thamani-stone rounded-xl p-3 mt-3"
            >
              <.icon name="hero-information-circle" class="size-4 shrink-0 text-thamani-forest" />
              <span>Admins automatically have organization-wide access across all sites.</span>
            </div>
          </form>
        </.td_overlay_form>

        <.td_modal
          :if={@live_action == :edit}
          id="edit-modal"
          show
          title="Edit team member"
          subtitle="Change roles and site access."
          on_cancel={JS.patch(~p"/org/team")}
        >
          <:body>
            <form id="edit-form" phx-submit="save_edit" phx-change="form_change">
              <div class="td-member-hd">
                <.td_orb seed={@editing_user.email} size={32} />
                <div>
                  <span class="td-am-name">{@editing_user.name}</span>
                  <span class="td-am-role">{@editing_user.email}</span>
                </div>
                <.status_badge status={status(@editing_user)} class="td-status" />
              </div>

              <.role_checkboxes
                selected_roles={@selected_roles}
                errors={@form[:roles].errors}
                organization={@organization}
              />
              <.org_role_selector
                org_roles={@org_roles}
                selected_org_role_ids={@selected_org_role_ids}
              />
              <.site_checkboxes
                :if={@selected_roles != ["admin"]}
                sites={compatible_sites(@sites, @selected_roles)}
                all_sites={@sites}
                checked_site_ids={@checked_site_ids}
                selected_roles={@selected_roles}
              />
              <div
                :if={"admin" in @selected_roles}
                class="flex items-center gap-2.5 text-xs text-thamani-pewter mt-3"
              >
                <.td_icon name="info" />
                <span>Admins automatically have organization-wide access across all sites.</span>
              </div>

              <.td_button
                :if={@editing_user.id != @current_scope.user.id}
                id={"delete-user-#{@editing_user.id}"}
                variant="danger"
                label="Delete account"
                phx-click="prompt_delete"
                phx-value-id={@editing_user.id}
              />
              <div class="td-access-row">
                <%= if @editing_user.id == @current_scope.user.id do %>
                  <p>This is your account. You cannot deactivate your own account.</p>
                <% else %>
                  <%= if status(@editing_user) == :inactive do %>
                    <div>
                      <b>Account deactivated</b>
                      <p>Reactivate to restore access.</p>
                    </div>

                    <.td_button
                      id={"btn-toggle-active-user-#{@editing_user.id}"}
                      type="button"
                      variant="secondary"
                      label="Reactivate"
                      phx-click="toggle_active"
                      phx-value-id={@editing_user.id}
                    />
                  <% else %>
                    <div>
                      <b>Deactivate account</b>
                      <p>
                        {if status(@editing_user) == :invited,
                          do: "Not accepted yet. Deactivate to stop them joining.",
                          else: "They lose access straight away. You can reactivate later."}
                      </p>
                    </div>

                    <.td_button
                      id={"btn-prompt-deactivate-#{@editing_user.id}"}
                      type="button"
                      variant="danger"
                      label="Deactivate"
                      phx-click="prompt_deactivate"
                      phx-value-id={@editing_user.id}
                    />
                  <% end %>
                <% end %>
              </div>
            </form>
          </:body>

          <:footer>
            <.td_button variant="secondary" label="Cancel" patch={~p"/org/team"} />
            <.td_button
              variant="primary"
              label="Save changes"
              glyph="check"
              form="edit-form"
              type="submit"
            />
          </:footer>
        </.td_modal>

        <.table
          id="users"
          rows={@users}
          row_click={fn user -> JS.patch(~p"/org/team/#{user.id}/edit") end}
        >
          <:col :let={user} label="Name">{user.name}</:col>

          <:col :let={user} label="Email">{user.email}</:col>

          <:col :let={user} label="Role">
            <span class="sm:line-clamp-2" title={User.humanize_roles(user)}>
              {User.humanize_roles(user)}
            </span>
          </:col>

          <:col :let={user} label="Sites">
            <span class="sm:line-clamp-2" title={sites_summary(user.sites)}>
              {sites_summary(user.sites)}
            </span>
          </:col>

          <:col :let={user} label="Status">
            <.status_badge status={status(user)} />
          </:col>

          <:action :let={user}>
            <div class="td-row-menu">
              <.td_icon_button
                id={"btn-row-menu-#{user.id}"}
                label="Row actions"
                phx-click={JS.toggle(to: "#team-row-menu-#{user.id}")}
              >
                <:icon><.td_icon name="dots-three" /></:icon>
              </.td_icon_button>

              <div id={"team-row-menu-#{user.id}"} class="td-row-menu-list" hidden>
                <.td_menu_item
                  id={"btn-edit-user-#{user.id}"}
                  label="Edit"
                  patch={~p"/org/team/#{user.id}/edit"}
                />
                <.td_menu_item
                  :if={user.id != @current_scope.user.id and user.is_active}
                  id={"btn-prompt-deactivate-row-#{user.id}"}
                  label="Deactivate"
                  tone="danger"
                  phx-click="prompt_deactivate"
                  phx-value-id={user.id}
                />
                <.td_menu_item
                  :if={user.id != @current_scope.user.id and not user.is_active}
                  id={"btn-toggle-active-user-#{user.id}"}
                  label="Reactivate"
                  phx-click="toggle_active"
                  phx-value-id={user.id}
                />
              </div>
            </div>
          </:action>

          <:empty_state>
            <.blank_state
              icon="users-three"
              title={
                if @search != "" or active_filter_count(@filters) > 0,
                  do: "No team members match your search or filters",
                  else: "No team members yet"
              }
            >
              {if @search != "" or active_filter_count(@filters) > 0,
                do: "Try a different search term, or clear the applied filters.",
                else: "Invite teammates to get them access to your organization."}
            </.blank_state>
          </:empty_state>
        </.table>
        <.td_pagination page={@page_info} path={~p"/org/team?#{%{search: @search}}"} patch />
        <.td_confirm
          :if={@confirming_user}
          id="deactivate-confirm"
          title="Deactivate this account?"
          subtitle={@confirming_user.name}
          body="They lose access straight away. You can reactivate later."
          confirm="Deactivate"
          confirm_click="toggle_active"
          confirm_id={"btn-toggle-active-user-#{@confirming_user.id}"}
          confirm_value_id={@confirming_user.id}
          on_cancel={JS.push("cancel_deactivate")}
        />
      </.td_list_page>
      <.td_confirm
        :if={@deleting_user}
        id="delete-account-confirm"
        title="Delete this account permanently?"
        subtitle={@deleting_user.email}
        body="This cannot be undone. Accounts required by historical records must be deactivated instead."
        confirm="Delete account"
        confirm_click="delete_user"
        confirm_id="confirm-delete-account"
        on_cancel={JS.push("cancel_delete")}
      />
    </Layouts.org_shell>
    """
  end
end
