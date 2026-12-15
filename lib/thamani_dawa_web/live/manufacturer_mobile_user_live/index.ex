defmodule ThamaniDawaWeb.ManufacturerMobileUserLive.Index do
  @moduledoc """
  Manufacturer mobile scanning accounts with explicit task permissions.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.MobileUserPermissions

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    sites =
      organization_id
      |> Sites.list_sites()
      |> Enum.filter(&(Site.manufacturer?(&1) and &1.is_active))

    {:ok,
     socket
     |> assign(:page_title, "Mobile users")
     |> assign(:sites, sites)
     |> assign(:permission_entries, Catalog.mobile_capability_entries([:manufacturer]))
     |> assign(:search, "")
     |> assign(:resend_user, nil)
     |> assign(:permissions_user, nil)
     |> assign(:revealed_pins, MapSet.new())
     |> assign(:deactivate_user, nil)
     |> load_users()}
  end

  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new, _params) do
    mobile_user = %MobileUser{capabilities: Catalog.default_mobile_capabilities(:manufacturer)}

    socket
    |> assign(:mobile_user, mobile_user)
    |> assign(:form, to_form(Distributor.change_mobile_user(mobile_user), as: :mobile_user))
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    mobile_user = Distributor.get_mobile_user!(socket.assigns.current_scope.organization_id, id)

    socket
    |> assign(:mobile_user, mobile_user)
    |> assign(:permissions_user, nil)
    |> assign(:form, to_form(Distributor.change_mobile_user(mobile_user), as: :mobile_user))
  end

  defp apply_action(socket, :index, _params), do: assign(socket, :mobile_user, nil)

  def handle_event("validate", %{"mobile_user" => params}, socket) do
    changeset =
      socket.assigns.mobile_user
      |> Distributor.change_mobile_user(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset, as: :mobile_user))}
  end

  def handle_event("save", %{"mobile_user" => params}, socket) do
    scope = socket.assigns.current_scope

    result =
      case socket.assigns.live_action do
        :new ->
          Distributor.create_mobile_user(scope, scope.organization_id, params)

        :edit ->
          Distributor.update_mobile_user(scope, socket.assigns.mobile_user, params)
      end

    case result do
      {:ok, mobile_user} ->
        message =
          if socket.assigns.live_action == :new,
            do: "#{mobile_user.name} added. Their PIN has been emailed to #{mobile_user.email}.",
            else: "#{mobile_user.name} updated."

        {:noreply,
         socket
         |> put_flash(:info, message)
         |> load_users()
         |> push_patch(to: ~p"/manufacturer/mobile-users")}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :mobile_user))}
    end
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply,
     socket
     |> assign(:search, search)
     |> load_users()}
  end

  def handle_event("refresh", _params, socket) do
    {:noreply,
     socket
     |> load_users()
     |> put_flash(:info, "Mobile users refreshed.")}
  end

  def handle_event("toggle_pin", %{"id" => id}, socket) do
    mobile_user = Distributor.get_mobile_user!(socket.assigns.current_scope.organization_id, id)
    revealed = socket.assigns.revealed_pins

    revealed =
      if MapSet.member?(revealed, mobile_user.id),
        do: MapSet.delete(revealed, mobile_user.id),
        else: MapSet.put(revealed, mobile_user.id)

    {:noreply,
     socket
     |> assign(:revealed_pins, revealed)
     |> stream_insert(:mobile_users, mobile_user)}
  end

  def handle_event("show_permissions", %{"id" => id}, socket) do
    mobile_user = Distributor.get_mobile_user!(socket.assigns.current_scope.organization_id, id)
    {:noreply, assign(socket, :permissions_user, mobile_user)}
  end

  def handle_event("close_permissions", _params, socket) do
    {:noreply, assign(socket, :permissions_user, nil)}
  end

  def handle_event("ask_resend", %{"id" => id}, socket) do
    mobile_user = Distributor.get_mobile_user!(socket.assigns.current_scope.organization_id, id)
    {:noreply, assign(socket, :resend_user, mobile_user)}
  end

  def handle_event("cancel_resend", _params, socket) do
    {:noreply, assign(socket, :resend_user, nil)}
  end

  def handle_event("confirm_resend", _params, %{assigns: %{resend_user: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("confirm_resend", _params, socket) do
    scope = socket.assigns.current_scope

    mobile_user =
      Distributor.get_mobile_user!(scope.organization_id, socket.assigns.resend_user.id)

    socket = assign(socket, :resend_user, nil)

    case Distributor.resend_mobile_user_pin(scope, mobile_user) do
      {:ok, mobile_user} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "A new PIN was emailed to #{mobile_user.email}. They've been signed out of the app."
         )
         |> load_users()}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)
    end
  end

  def handle_event("ask_deactivate", %{"id" => id}, socket) do
    mobile_user = Distributor.get_mobile_user!(socket.assigns.current_scope.organization_id, id)
    {:noreply, assign(socket, :deactivate_user, mobile_user)}
  end

  def handle_event("cancel_deactivate", _params, socket) do
    {:noreply, assign(socket, :deactivate_user, nil)}
  end

  def handle_event("confirm_deactivate", _params, socket) do
    case Distributor.set_mobile_user_active(
           socket.assigns.current_scope,
           socket.assigns.deactivate_user,
           false
         ) do
      {:ok, mobile_user} ->
        {:noreply,
         socket
         |> assign(:deactivate_user, nil)
         |> put_flash(:info, "#{mobile_user.name} has been deactivated and signed out.")
         |> load_users()}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)
    end
  end

  def handle_event("activate", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    mobile_user = Distributor.get_mobile_user!(scope.organization_id, id)

    case Distributor.set_mobile_user_active(scope, mobile_user, true) do
      {:ok, mobile_user} ->
        {:noreply,
         socket
         |> put_flash(:info, "#{mobile_user.name} can sign in to the app again.")
         |> load_users()}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)
    end
  end

  defp load_users(socket) do
    organization_id = socket.assigns.current_scope.organization_id

    mobile_users =
      organization_id
      |> Distributor.list_mobile_users(module: :manufacturer)
      |> filter_by_search(socket.assigns.search)

    socket
    |> assign(:mobile_user_count, length(mobile_users))
    |> stream(:mobile_users, mobile_users, reset: true)
  end

  defp filter_by_search(mobile_users, search) do
    search = search |> to_string() |> String.trim() |> String.downcase()

    if search == "" do
      mobile_users
    else
      Enum.filter(mobile_users, fn user ->
        [user.name, user.username, user.email, user.phone]
        |> Enum.reject(&is_nil/1)
        |> Enum.any?(&String.contains?(String.downcase(&1), search))
      end)
    end
  end

  defp searching?(search), do: search |> to_string() |> String.trim() != ""

  defp capability_checked?(form, entry) do
    Catalog.key_string(entry.key) in List.wrap(form[:capabilities].value)
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/mobile-users"}
    >
      <.td_list_page
        title="Mobile users"
        subtitle="People who scan and pack with the Thamani Dawa mobile app. Click a PIN to reveal it."
      >
        <:actions>
          <.td_button
            id="refresh-manufacturer-mobile-users"
            variant="secondary"
            glyph="arrows-clockwise"
            label="Refresh"
            phx-click="refresh"
            phx-disable-with="Refreshing…"
          />
          <.td_button
            id="add-manufacturer-mobile-user"
            variant="primary"
            label="Add mobile user"
            patch={~p"/manufacturer/mobile-users/new"}
          />
        </:actions>

        <:filters>
          <.td_table_search
            id="manufacturer-mobile-user-table-search"
            class="is-full"
            value={@search}
            placeholder="Search name, username, email, or phone"
          />
        </:filters>

        <.td_data_table
          id="manufacturer-mobile-users"
          class="td-mobile-users-table"
          rows={@streams.mobile_users}
          row_id={fn {id, _mobile_user} -> id end}
        >
          <:col :let={{_id, mobile_user}} label="Name">
            <.td_key_value label={mobile_user.name} value={"@#{mobile_user.username}"} mono />
          </:col>

          <:col :let={{_id, mobile_user}} label="Status">
            <.td_badge
              tone={if mobile_user.active, do: "success", else: "neutral"}
              label={if mobile_user.active, do: "Active", else: "Inactive"}
            />
          </:col>

          <:col :let={{_id, mobile_user}} label="Permissions">
            <MobileUserPermissions.summary mobile_user={mobile_user} />
          </:col>

          <:col :let={{_id, mobile_user}} label="Contact">
            <.td_key_value label={mobile_user.email} value={mobile_user.phone || "—"} />
          </:col>

          <:col :let={{_id, mobile_user}} label="PIN">
            <button
              type="button"
              id={"toggle-pin-#{mobile_user.id}"}
              phx-click="toggle_pin"
              phx-value-id={mobile_user.id}
              title={
                if MapSet.member?(@revealed_pins, mobile_user.id), do: "Hide PIN", else: "Show PIN"
              }
              class="inline-flex items-center gap-1.5 rounded-md px-2 py-1 font-mono text-sm tracking-widest transition-colors hover:bg-black/5"
            >
              <%= cond do %>
                <% is_nil(mobile_user.pin) -> %>
                  <span class="font-sans text-xs tracking-normal opacity-60">Resend to view</span>
                <% MapSet.member?(@revealed_pins, mobile_user.id) -> %>
                  <span id={"pin-#{mobile_user.id}"}>{mobile_user.pin}</span>
                  <.icon name="hero-eye-slash" class="size-4 opacity-60" />
                <% true -> %>
                  <span>••••</span>
                  <.icon name="hero-eye" class="size-4 opacity-60" />
              <% end %>
            </button>
          </:col>

          <:col :let={{_id, mobile_user}} label="Last sign-in">
            {date_time(mobile_user.last_login_at)}
          </:col>

          <:action :let={{_id, mobile_user}}>
            <div class="td-mobile-user-actions">
              <.td_button
                variant="secondary"
                label="Edit"
                patch={~p"/manufacturer/mobile-users/#{mobile_user.id}/edit"}
              />
              <.td_button
                variant="secondary"
                id={"resend-pin-#{mobile_user.id}"}
                label="Resend PIN"
                phx-click="ask_resend"
                phx-value-id={mobile_user.id}
              />
              <.td_button
                :if={mobile_user.active}
                id={"deactivate-mobile-user-#{mobile_user.id}"}
                variant="danger"
                label="Deactivate"
                phx-click="ask_deactivate"
                phx-value-id={mobile_user.id}
              />
              <.td_button
                :if={!mobile_user.active}
                variant="secondary"
                label="Activate"
                phx-click="activate"
                phx-value-id={mobile_user.id}
              />
            </div>
          </:action>

          <:empty>
            <.td_empty
              icon="user"
              title={
                if searching?(@search),
                  do: "No mobile users match your search",
                  else: "No mobile users yet"
              }
              hint={
                if searching?(@search),
                  do: "Try a different name, username, email, or phone.",
                  else: "Add the people who scan and pack so they can sign in to the mobile app."
              }
            >
              <:action :if={not searching?(@search)}>
                <.td_button
                  id="empty-add-manufacturer-mobile-user"
                  variant="secondary"
                  label="Add mobile user"
                  patch={~p"/manufacturer/mobile-users/new"}
                />
              </:action>
            </.td_empty>
          </:empty>
        </.td_data_table>
      </.td_list_page>

      <.td_overlay_form
        :if={@live_action in [:new, :edit]}
        id="manufacturer-mobile-user-modal"
        title={if @live_action == :new, do: "Add mobile user", else: "Edit mobile user"}
        subtitle="We'll email a 4-digit PIN to this address. They sign in with their username and PIN."
        submit={if @live_action == :new, do: "Add and email PIN", else: "Save changes"}
        on_cancel={JS.patch(~p"/manufacturer/mobile-users")}
      >
        <.form
          for={@form}
          id="manufacturer-mobile-user-modal-form"
          class="td-modal-form is-spacious"
          phx-change="validate"
          phx-submit="save"
        >
          <.td_input field={@form[:name]} label="Full name" required />
          <.td_input
            field={@form[:username]}
            label="Username"
            autocomplete="off"
            autocapitalize="none"
            required
          />
          <.td_input
            field={@form[:email]}
            type="email"
            label="Email (receives the PIN)"
            phx-debounce="blur"
            required
          /> <.td_input field={@form[:phone]} type="tel" label="Phone" phx-debounce="blur" optional />
          <.td_select
            field={@form[:site_id]}
            label="Home site"
            optional
            options={Enum.map(@sites, &{&1.name, &1.id, &1.gln})}
            prompt="Leave blank to allow this account across your manufacturing sites."
          />
          <fieldset
            id="manufacturer-mobile-user-permissions"
            class="space-y-3 rounded-xl border border-td-hairline bg-td-raised p-4"
          >
            <legend class="px-1 text-sm font-semibold text-td-ink">Mobile app permissions</legend>
            <p class="td-note text-xs">
              Choose only the tasks this person performs. Changes sign them out so the app reloads access.
            </p>
            <input type="hidden" name="mobile_user[capabilities][]" value="" />
            <label
              :for={entry <- @permission_entries}
              class="flex cursor-pointer items-start gap-3 rounded-xl border border-td-border bg-white px-4 py-3 transition hover:border-td-primary/30 hover:bg-td-surface"
            >
              <input
                id={"manufacturer-mobile-permission-#{entry.key}"}
                type="checkbox"
                name="mobile_user[capabilities][]"
                value={Catalog.key_string(entry.key)}
                checked={capability_checked?(@form, entry)}
                class="mt-0.5 size-4 rounded border-td-border text-td-primary focus:ring-td-primary/30"
              />
              <span class="text-sm font-medium text-td-ink">{entry.label}</span>
            </label>
          </fieldset>
        </.form>
      </.td_overlay_form>

      <.td_confirm
        :if={@resend_user}
        id="resend-manufacturer-mobile-user-pin"
        title={"Send #{@resend_user.name} a new PIN?"}
        body={"A new PIN will be emailed to #{@resend_user.email}. Their current PIN will stop working and they will be signed out of the app."}
        confirm="Send new PIN"
        confirm_id="confirm-resend-manufacturer-mobile-user-pin"
        confirm_click="confirm_resend"
        on_cancel={JS.push("cancel_resend")}
      />
      <.td_confirm
        :if={@deactivate_user}
        id="deactivate-manufacturer-mobile-user"
        title={"Deactivate #{@deactivate_user.name}"}
        body="They will be signed out of the app and cannot sign in until you activate them again."
        confirm="Deactivate"
        confirm_click="confirm_deactivate"
        on_cancel={JS.push("cancel_deactivate")}
      />

      <MobileUserPermissions.details
        :if={@permissions_user}
        mobile_user={@permissions_user}
        edit_path={~p"/manufacturer/mobile-users/#{@permissions_user.id}/edit"}
      />
    </Layouts.manufacturer_shell>
    """
  end
end
