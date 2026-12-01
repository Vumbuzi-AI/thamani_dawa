defmodule ThamaniDawaWeb.DistributorMobileUserLive.Index do
  @moduledoc """
  Manages the organization's mobile scanning-app users: add, edit, resend
  PIN (always a brand-new PIN, emailed only — never shown here), and
  activate/deactivate. Deactivating or resending a PIN signs the user out
  of the app everywhere.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawaWeb.LiveAuthorization

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    sites =
      organization_id
      |> Sites.list_sites()
      |> Enum.filter(&(Site.distribution?(&1) and &1.is_active))

    {:ok,
     socket
     |> assign(:page_title, "Mobile users")
     |> assign(:app_download_url, app_download_url())
     |> assign(:sites, sites)
     |> assign(:search, "")
     |> assign(
       :capability_entries,
       Catalog.mobile_capability_entries(socket.assigns.current_scope.operating_models)
     )
     |> assign(:deactivate_user, nil)
     |> load_users()}
  end

  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(:mobile_user, %MobileUser{})
    |> assign(:form, to_form(Distributor.change_mobile_user(%MobileUser{}), as: :mobile_user))
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    mobile_user = Distributor.get_mobile_user!(socket.assigns.current_scope.organization_id, id)

    socket
    |> assign(:mobile_user, mobile_user)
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
          Distributor.create_mobile_user(
            scope,
            scope.organization_id,
            with_default_capabilities(scope, params)
          )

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
         |> push_patch(to: ~p"/distributor/mobile-users")}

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

  def handle_event("resend_pin", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    mobile_user = Distributor.get_mobile_user!(scope.organization_id, id)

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

  defp with_default_capabilities(%{operating_models: models}, params) do
    selected =
      params
      |> Map.get("capabilities", [])
      |> List.wrap()
      |> Enum.reject(&(&1 in [nil, ""]))

    if selected == [] do
      defaults =
        Enum.map(Catalog.preset_capabilities(:packer_full, models), &Catalog.key_string/1)

      Map.put(params, "capabilities", defaults)
    else
      params
    end
  end

  defp load_users(socket) do
    organization_id = socket.assigns.current_scope.organization_id

    mobile_users =
      organization_id
      |> Distributor.list_mobile_users()
      |> filter_by_search(socket.assigns.search)

    socket
    |> assign(:activity, Distributor.mobile_user_activity(organization_id))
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

  defp app_download_url do
    Application.get_env(:thamani_dawa, :distributor_app_download_url)
  end

  defp activity(activity, mobile_user, key), do: get_in(activity, [mobile_user.id, key]) || 0

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/mobile-users"}
    >
      <.td_list_page
        title="Mobile users"
        subtitle="People who pack shipments with the Thamani Dawa mobile app. PINs are emailed, never shown here."
      >
        <:actions>
          <.button
            id="refresh-distributor-mobile-users"
            variant="secondary"
            phx-click="refresh"
            phx-disable-with="Refreshing…"
          >
            <.icon name="hero-arrow-path" class="size-4" /> Refresh
          </.button>

          <.button
            :if={@app_download_url}
            id="download-distributor-app"
            href={@app_download_url}
          >
            <.icon name="hero-arrow-down-tray" class="size-4" /> Get the app
          </.button>

          <.button
            id="add-distributor-mobile-user"
            variant="primary"
            patch={~p"/distributor/mobile-users/new"}
          >
            <.icon name="hero-plus" class="size-4" /> Add mobile user
          </.button>
        </:actions>

        <:filters>
          <.td_table_search
            id="distributor-mobile-user-table-search"
            value={@search}
            placeholder="Search name, username or email"
          />
        </:filters>

        <.modal
          :if={@live_action in [:new, :edit]}
          id="distributor-mobile-user-modal"
          show
          on_cancel={JS.patch(~p"/distributor/mobile-users")}
        >
          <h2 class="mb-1 text-2xl font-medium tracking-tight text-thamani-forest">
            {if @live_action == :new, do: "Add mobile user", else: "Edit mobile user"}
          </h2>

          <p :if={@live_action == :new} class="mb-4 text-sm text-thamani-pewter">
            We'll email a 4-digit PIN to this address. They sign in to the app with their username and PIN.
          </p>

          <.form
            for={@form}
            id="distributor-mobile-user-form"
            phx-change="validate"
            phx-submit="save"
          >
            <.input field={@form[:name]} label="Full name" required />
            <.input
              field={@form[:username]}
              label="Username"
              autocomplete="off"
              autocapitalize="none"
              required
            />
            <div class="grid gap-x-4 sm:grid-cols-2">
              <.input field={@form[:email]} type="email" label="Email (receives the PIN)" required />
              <.input
                field={@form[:phone]}
                type="tel"
                label="Phone"
                pattern="(?=.*[0-9])\\+?[0-9 ()-]+"
                title="Use digits, spaces, hyphens, parentheses, and an optional leading +"
              />
            </div>

            <.input
              field={@form[:site_id]}
              type="select"
              label="Home site (optional)"
              options={Enum.map(@sites, &{&1.name, &1.id})}
              prompt="Leave blank to allow this account to see shipments from any of your warehouses."
            />
            <fieldset class="td-fieldset">
              <legend class="td-field-label">Permissions</legend>
              <input type="hidden" name="mobile_user[capabilities][]" value="" />
              <%= for {group, entries} <- Catalog.grouped(@capability_entries) do %>
                <div class="mt-3">
                  <p class="text-xs font-semibold uppercase tracking-wide text-thamani-pewter">
                    {group}
                  </p>

                  <div class="mt-2 grid gap-2 sm:grid-cols-2">
                    <%= for entry <- entries do %>
                      <label class="td-check">
                        <input
                          type="checkbox"
                          name="mobile_user[capabilities][]"
                          value={Catalog.key_string(entry.key)}
                          checked={
                            Catalog.key_string(entry.key) in Enum.map(
                              List.wrap(@form[:capabilities].value),
                              &Catalog.key_string/1
                            )
                          }
                        /> <span>{entry.label}</span>
                      </label>
                    <% end %>
                  </div>
                </div>
              <% end %>

              <p :for={error <- @form[:capabilities].errors} class="mt-2 text-xs text-red-700">
                {translate_error(error)}
              </p>
            </fieldset>

            <.button id="save-distributor-mobile-user" class="mt-3 w-full" variant="primary">
              {if @live_action == :new, do: "Add and email PIN", else: "Save changes"}
            </.button>
          </.form>
        </.modal>

        <.modal
          :if={@deactivate_user}
          id="deactivate-distributor-mobile-user"
          show
          on_cancel={JS.push("cancel_deactivate")}
        >
          <h2 class="mb-1 pr-10 text-base font-medium" style="color: var(--color-td-ink);">
            Deactivate {@deactivate_user.name}
          </h2>

          <p class="mb-4 text-sm" style="color: var(--color-td-ink-2);">
            They will be signed out of the app and cannot sign in until you activate them again.
          </p>

          <div class="flex flex-col-reverse gap-3 sm:flex-row sm:justify-end">
            <.button type="button" variant="ghost" phx-click="cancel_deactivate">Cancel</.button>
            <.button
              id="confirm-deactivate-distributor-mobile-user"
              variant="danger-confirm"
              phx-click="confirm_deactivate"
            >
              Deactivate
            </.button>
          </div>
        </.modal>

        <.table id="distributor-mobile-users" rows={@streams.mobile_users}>
          <:col :let={{_id, mobile_user}} label="Name">
            <div class="min-w-0 max-w-full">
              <p class="break-words font-medium text-thamani-forest">{mobile_user.name}</p>

              <p class="break-words font-mono text-xs text-thamani-pewter">@{mobile_user.username}</p>
            </div>
          </:col>

          <:col :let={{_id, mobile_user}} label="Status" mobile="aside">
            <.status_badge status={if mobile_user.active, do: :active, else: :inactive} />
          </:col>

          <:col :let={{_id, mobile_user}} label="Contact" tablet="hidden">
            <p class="max-w-full break-words text-sm">{mobile_user.email}</p>

            <p class="max-w-full break-words text-xs text-thamani-pewter">
              {mobile_user.phone || "—"}
            </p>
          </:col>

          <:col :let={{_id, mobile_user}} label="Last sign-in">
            <span class="text-sm">{date_time(mobile_user.last_login_at)}</span>
          </:col>

          <:col :let={{_id, mobile_user}} label="Shipments">
            <span class="max-w-full break-words text-sm">
              {activity(@activity, mobile_user, :total)} total
              <span class="text-thamani-pewter">
                · {activity(@activity, mobile_user, "approved")} approved
              </span>
            </span>
          </:col>

          <:action :let={{_id, mobile_user}}>
            <div
              id={"mobile-user-actions-#{mobile_user.id}"}
              class="flex min-w-0 flex-wrap justify-start gap-2 sm:min-w-[19rem] sm:justify-end"
            >
              <.button
                id={"edit-mobile-user-#{mobile_user.id}"}
                variant="ghost-edit"
                class="shrink-0 whitespace-nowrap"
                patch={~p"/distributor/mobile-users/#{mobile_user.id}/edit"}
              >
                Edit
              </.button>

              <.button
                id={"resend-pin-#{mobile_user.id}"}
                variant="ghost"
                class="shrink-0 whitespace-nowrap"
                phx-click="resend_pin"
                phx-value-id={mobile_user.id}
                data-confirm={"Email #{mobile_user.name} a new PIN? Their current PIN stops working and they'll be signed out."}
              >
                Resend PIN
              </.button>

              <.button
                :if={mobile_user.active}
                id={"deactivate-mobile-user-#{mobile_user.id}"}
                variant="ghost-delete"
                class="shrink-0 whitespace-nowrap"
                phx-click="ask_deactivate"
                phx-value-id={mobile_user.id}
              >
                Deactivate
              </.button>

              <.button
                :if={!mobile_user.active}
                id={"activate-mobile-user-#{mobile_user.id}"}
                variant="ghost"
                class="shrink-0 whitespace-nowrap"
                phx-click="activate"
                phx-value-id={mobile_user.id}
              >
                Activate
              </.button>
            </div>
          </:action>

          <:empty_state>
            <.blank_state
              icon="hero-device-phone-mobile"
              title={
                if @search != "",
                  do: "No mobile users match your search",
                  else: "No mobile users yet"
              }
            >
              {if @search != "",
                do: "Try a different name, username, or email.",
                else: "Add the people who pack shipments so they can sign in to the mobile app."}
            </.blank_state>
          </:empty_state>
        </.table>
      </.td_list_page>
    </Layouts.distributor_shell>
    """
  end
end
