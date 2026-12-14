defmodule ThamaniDawaWeb.RolesLive.Index do
  @moduledoc """
  Organization roles and the capabilities each one grants. Roles are the only
  way staff receive capabilities; portal routing remains on `users.roles`.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Authorization.{Catalog, OrgRole}

  @tabs [
    {:manufacturing, "Manufacturing", [:manufacturer]},
    {:distribution, "Distribution", [:distributor]},
    {:organization, "Organization", [:org, :integrations]}
  ]

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Roles and permissions")
     |> assign(:tabs, capability_tabs(socket.assigns.current_scope))
     |> assign(:selected_capabilities, [])
     |> assign(:deleting_role, nil)
     |> assign_active_tab()
     |> load_roles()}
  end

  def handle_params(params, _url, socket) do
    case socket.assigns.live_action do
      :new ->
        {:noreply,
         socket
         |> assign(:role, nil)
         |> assign(:selected_capabilities, [])
         |> assign_active_tab()
         |> put_form(%OrgRole{})}

      :edit ->
        role = Authorization.get_role!(socket.assigns.current_scope.organization_id, params["id"])

        {:noreply,
         socket
         |> assign(:role, role)
         |> assign(:selected_capabilities, role.capabilities || [])
         |> assign_active_tab()
         |> put_form(role)}

      _ ->
        {:noreply, socket |> assign(:role, nil) |> assign(:selected_capabilities, [])}
    end
  end

  def handle_event("select_tab", %{"tab" => tab}, socket) do
    case Enum.find(socket.assigns.tabs, &(Atom.to_string(&1.id) == tab)) do
      nil -> {:noreply, socket}
      %{id: id} -> {:noreply, assign(socket, :active_tab, id)}
    end
  end

  def handle_event("validate", %{"role" => attrs}, socket) do
    changeset =
      (socket.assigns.role || %OrgRole{})
      |> OrgRole.changeset(attrs)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:selected_capabilities, capabilities_from(attrs))
     |> assign(:form, to_form(changeset, as: :role))}
  end

  def handle_event("save", %{"role" => attrs}, socket) do
    scope = socket.assigns.current_scope
    attrs = Map.put(attrs, "capabilities", capabilities_from(attrs))

    result =
      case socket.assigns.live_action do
        :new -> Authorization.create_role(scope, attrs)
        :edit -> Authorization.update_role(scope, socket.assigns.role, attrs)
      end

    case result do
      {:ok, _role} ->
        {:noreply,
         socket
         |> put_flash(:info, "Role saved.")
         |> load_roles()
         |> push_patch(to: ~p"/org/roles")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :role))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, role_error(reason))}
    end
  end

  def handle_event("request_delete", %{"id" => id}, socket) do
    role = Enum.find(socket.assigns.roles, &(to_string(&1.id) == id))
    {:noreply, assign(socket, :deleting_role, role)}
  end

  def handle_event("cancel_delete", _params, socket) do
    {:noreply, assign(socket, :deleting_role, nil)}
  end

  def handle_event("confirm_delete", %{"id" => id}, socket) do
    role = Authorization.get_role!(socket.assigns.current_scope.organization_id, id)
    socket = assign(socket, :deleting_role, nil)

    case Authorization.delete_role(socket.assigns.current_scope, role) do
      {:ok, _role} ->
        {:noreply,
         socket
         |> put_flash(:info, "Role deleted.")
         |> load_roles()}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, role_error(reason))}
    end
  end

  defp delete_warning(0), do: "No one has this role. This can't be undone."

  defp delete_warning(1),
    do: "1 member will lose the access this role gives them. This can't be undone."

  defp delete_warning(count),
    do:
      "#{number(count)} members will lose the access this role gives them. This can't be undone."

  defp load_roles(socket) do
    assign(socket, :roles, Authorization.list_roles(socket.assigns.current_scope.organization_id))
  end

  defp put_form(socket, role) do
    assign(socket, :form, to_form(OrgRole.changeset(role, %{}), as: :role))
  end

  defp capability_tabs(%{operating_models: models, capabilities: capabilities}) do
    entries =
      models
      |> Catalog.entries_for_models()
      |> Enum.filter(fn entry ->
        entry.module in [:org, :integrations] or MapSet.member?(capabilities, entry.key)
      end)

    for {id, label, modules} <- @tabs,
        tab_entries = Enum.filter(entries, &(&1.module in modules)),
        tab_entries != [] do
      %{
        id: id,
        label: label,
        keys: Enum.map(tab_entries, &Catalog.key_string(&1.key)),
        groups: Catalog.grouped(tab_entries)
      }
    end
  end

  defp assign_active_tab(%{assigns: %{tabs: tabs, selected_capabilities: selected}} = socket) do
    tab = Enum.find(tabs, List.first(tabs), &(selected_count(&1, selected) > 0))
    assign(socket, :active_tab, tab.id)
  end

  defp selected_count(%{keys: keys}, selected), do: Enum.count(keys, &(&1 in selected))

  defp capabilities_from(attrs) do
    attrs
    |> Map.get("capabilities", [])
    |> List.wrap()
    |> Enum.reject(&(&1 in [nil, ""]))
  end

  defp role_error(:protected_role), do: "Preset roles cannot be deleted."

  defp role_error(:cannot_grant_unheld_capability),
    do: "You cannot grant a permission you do not hold."

  defp role_error(:unknown_capability), do: "That permission is not in the catalogue."

  defp role_error(:last_roles_manager),
    do: "The organization must keep at least one role manager."

  defp role_error(reason), do: "The role could not be changed (#{inspect(reason)})."

  def render(assigns) do
    ~H"""
    <Layouts.org_shell flash={@flash} current_scope={@current_scope} current_path={~p"/org/roles"}>
      <div
        id="roles-page"
        class="mx-auto w-full max-w-[1500px] [&_.td-page-header]:min-h-[72px] [&_.td-page-header]:px-5 [&_.td-page-header]:py-4 [&_.td-page-title]:gap-1.5"
      >
        <.td_list_page
          title="Roles and permissions"
          subtitle="Give people only the access their job needs. A user's permissions are the union of their roles."
        >
          <:actions>
            <.td_button
              id="new-role"
              variant="primary"
              label="New role"
              glyph="plus"
              patch={~p"/org/roles/new"}
            />
          </:actions>

          <div class="td-card mt-3 shadow-sm sm:mt-4">
            <div class="td-table overflow-x-auto">
              <table class="td-rows min-w-[760px]">
                <thead>
                  <tr>
                    <th class="w-[44%]">Role</th>
                    <th class="w-[20%]">Permissions</th>
                    <th class="w-[12%]">Members</th>
                    <th class="w-[24%]"><span class="sr-only">Actions</span></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={role <- @roles} id={"role-#{role.id}"}>
                    <td class="py-3!">
                      <div class="flex min-w-0 items-center gap-3">
                        <b class="truncate font-medium">{role.name}</b>
                        <span :if={role.protected} class="td-badge is-neutral shrink-0">
                          Protected preset
                        </span>
                      </div>
                    </td>
                    <td class="td-note">
                      {number(length(role.capabilities || []))} permissions
                    </td>
                    <td>{number(role.member_count)}</td>
                    <td class="py-2!">
                      <div class="flex items-center justify-end gap-2">
                        <.td_button
                          variant="secondary"
                          label="Edit"
                          patch={~p"/org/roles/#{role.id}/edit"}
                        />
                        <.td_button
                          :if={not role.protected}
                          id={"delete-role-#{role.id}"}
                          variant="danger"
                          label="Delete"
                          phx-click="request_delete"
                          phx-value-id={role.id}
                        />
                      </div>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
          </div>
        </.td_list_page>
      </div>

      <.td_modal
        :if={@live_action in [:new, :edit]}
        id="role-form-modal"
        class="is-tall"
        width={640}
        show
        title={if @live_action == :new, do: "New role", else: "Edit #{@role.name}"}
        on_cancel={JS.patch(~p"/org/roles")}
      >
        <:body>
          <.form
            for={@form}
            id="role-form"
            phx-change="validate"
            phx-submit="save"
            class="td-modal-form is-spacious"
          >
            <.td_input field={@form[:name]} label="Role name" required />
            <input type="hidden" name="role[capabilities][]" value="" />
            <div>
              <nav class="td-tabs px-0!" aria-label="Permission areas">
                <.td_tab
                  :for={tab <- @tabs}
                  id={"role-tab-#{tab.id}"}
                  label={tab.label}
                  count={selected_count(tab, @selected_capabilities)}
                  active={tab.id == @active_tab}
                  aria-current={tab.id == @active_tab && "true"}
                  phx-click="select_tab"
                  phx-value-tab={tab.id}
                />
              </nav>
              <div
                :for={tab <- @tabs}
                id={"role-panel-#{tab.id}"}
                class={["flex flex-col gap-5 pt-5", tab.id != @active_tab && "hidden!"]}
              >
                <fieldset :for={{group, entries} <- tab.groups} class="td-fieldset">
                  <legend class={["td-field-label", length(tab.groups) == 1 && "sr-only"]}>
                    {group}
                  </legend>
                  <div class="td-check-list sm:grid! sm:grid-cols-2">
                    <label :for={entry <- entries} class="td-check">
                      <input
                        type="checkbox"
                        name="role[capabilities][]"
                        value={Catalog.key_string(entry.key)}
                        checked={Catalog.key_string(entry.key) in @selected_capabilities}
                      />
                      <span>{entry.label}</span>
                    </label>
                  </div>
                </fieldset>
              </div>
            </div>
            <p
              :for={{message, _} <- @form[:capabilities].errors}
              :if={@form.source.action in [:insert, :update]}
              id="role-capabilities-error"
              class="td-field-error"
            >
              {message}
            </p>
          </.form>
        </:body>
        <:footer>
          <.td_button
            type="button"
            variant="secondary"
            label="Cancel"
            phx-click={JS.patch(~p"/org/roles")}
          />
          <.td_button
            id="save-role"
            type="submit"
            variant="primary"
            label="Save role"
            form="role-form"
          />
        </:footer>
      </.td_modal>

      <.td_confirm
        :if={@deleting_role}
        id="delete-role-modal"
        title={"Delete #{@deleting_role.name}?"}
        body={delete_warning(@deleting_role.member_count)}
        confirm="Delete role"
        confirm_id="confirm-delete-role"
        confirm_click="confirm_delete"
        confirm_value_id={@deleting_role.id}
        on_cancel={JS.push("cancel_delete")}
      />
    </Layouts.org_shell>
    """
  end
end
