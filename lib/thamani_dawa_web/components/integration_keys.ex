defmodule ThamaniDawaWeb.IntegrationKeys do
  @moduledoc """
  The TNT and GS1 key cards, with their events, shared by organization
  settings and the onboarding key step.
  """

  use ThamaniDawaWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3, start_async: 3, cancel_async: 2]

  alias ThamaniDawa.Epcis.Client, as: EpcisClient
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations

  def assign_defaults(socket) do
    socket
    |> assign(:editing_key_tier, nil)
    |> assign(:tnt_check, :idle)
    |> assign(:editing_gs1, false)
    |> assign(:gs1_check, :idle)
    |> assign(:clearing_key, nil)
    |> assign(:prefix_sync_error, nil)
  end

  def relevant_tiers(organization) do
    models = organization.operating_models || []

    [
      :distributor in models && "distributor",
      :manufacturer in models && "manufacturer",
      Enum.any?(models, &(&1 in [:pharmacy, :laboratory])) && "facility"
    ]
    |> Enum.filter(& &1)
  end

  def handle_event("edit_api_key", %{"tier" => tier}, socket)
      when tier in ["distributor", "facility", "manufacturer"] do
    {:noreply,
     socket
     |> close_gs1_form()
     |> close_tnt_form()
     |> assign(:editing_key_tier, tier)}
  end

  def handle_event("cancel_edit_api_key", _params, socket) do
    {:noreply, close_tnt_form(socket)}
  end

  def handle_event("save_api_key", _params, %{assigns: %{tnt_check: :checking}} = socket),
    do: {:noreply, socket}

  def handle_event("save_api_key", %{"tier" => tier, "key" => key}, socket)
      when tier in ["distributor", "facility", "manufacturer"] do
    key = String.trim(key)

    if key == "" do
      {:noreply, reject_tnt_key(socket, "Paste your TNT API key before saving.")}
    else
      {:noreply,
       socket
       |> assign(:tnt_check, :checking)
       |> start_async(:tnt_key_check, fn ->
         {tier, key, EpcisClient.verify_key(tier, key)}
       end)}
    end
  end

  def handle_event("clear_api_key", %{"tier" => tier}, socket)
      when tier in ["distributor", "facility", "manufacturer"] do
    {:ok, updated} = Organizations.clear_epcis_api_key(socket.assigns.organization, tier)

    {:noreply,
     socket
     |> assign(:organization, updated)
     |> close_tnt_form()
     |> assign(:clearing_key, nil)
     |> put_flash(
       :info,
       "#{tier_label(tier)} key cleared. Reporting for these events is paused until you add a new key."
     )}
  end

  def handle_event("edit_gs1_key", _params, socket) do
    {:noreply,
     socket
     |> close_tnt_form()
     |> assign(:editing_gs1, true)
     |> assign(:gs1_check, :idle)}
  end

  def handle_event("cancel_gs1_key", _params, socket) do
    {:noreply, close_gs1_form(socket)}
  end

  def handle_event("save_gs1_key", _params, %{assigns: %{gs1_check: :checking}} = socket),
    do: {:noreply, socket}

  def handle_event("save_gs1_key", %{"key" => key}, socket) do
    key = String.trim(key)

    if key == "" do
      {:noreply,
       assign(socket, :gs1_check, {:error, "Paste your GS1 member API key before saving."})}
    else
      {:noreply,
       socket
       |> assign(:gs1_check, :checking)
       |> start_async(:gs1_key_check, fn ->
         {key, MemberApi.get_company_prefixes(api_token: key)}
       end)}
    end
  end

  def handle_event("clear_gs1_key", _params, socket) do
    {:ok, updated} = Organizations.set_gs1_api_key(socket.assigns.organization, nil)

    {:noreply,
     socket
     |> assign(:organization, updated)
     |> close_gs1_form()
     |> assign(:clearing_key, nil)
     |> put_flash(
       :info,
       "GS1 key cleared. Generating serials and shippers is paused until you add a new key."
     )}
  end

  def handle_event("prompt_clear_api_key", %{"tier" => tier}, socket)
      when tier in ["distributor", "facility", "manufacturer"] do
    {:noreply,
     assign(socket, :clearing_key, %{
       kind: :tnt,
       tier: tier,
       last4: key_last4(socket.assigns.organization, tier)
     })}
  end

  def handle_event("prompt_clear_gs1_key", _params, socket) do
    {:noreply,
     assign(socket, :clearing_key, %{
       kind: :gs1,
       last4: socket.assigns.organization.gs1_api_key_last4
     })}
  end

  def handle_event("cancel_clear_key", _params, socket) do
    {:noreply, assign(socket, :clearing_key, nil)}
  end

  def handle_async(:tnt_key_check, {:ok, {tier, key, :ok}}, socket) do
    {:noreply,
     save_tnt_key(socket, tier, key, :info, "#{tier_label(tier)} key verified and saved.")}
  end

  def handle_async(:tnt_key_check, {:ok, {_tier, _key, {:error, :unauthorized}}}, socket) do
    {:noreply,
     reject_tnt_key(socket, "PPB didn't accept this key. Check that you copied it correctly.")}
  end

  def handle_async(:tnt_key_check, {:ok, {_tier, _key, {:error, :forbidden}}}, socket) do
    {:noreply,
     reject_tnt_key(
       socket,
       "PPB refused access for this key. Check its permissions in the Partner Portal."
     )}
  end

  def handle_async(:tnt_key_check, {:ok, {tier, key, {:error, :unavailable}}}, socket) do
    {:noreply,
     save_tnt_key(
       socket,
       tier,
       key,
       :warning,
       "#{tier_label(tier)} key saved, but we couldn't reach PPB to verify it."
     )}
  end

  def handle_async(:tnt_key_check, {:exit, {:shutdown, :cancel}}, socket),
    do: {:noreply, socket}

  def handle_async(:tnt_key_check, {:exit, _reason}, socket) do
    {:noreply, reject_tnt_key(socket, "We couldn't check this key. Try saving it again.")}
  end

  def handle_async(:gs1_key_check, {:ok, {key, {:ok, _prefixes}}}, socket) do
    {:noreply, save_gs1_key(socket, key, :info, "GS1 key verified and saved.")}
  end

  def handle_async(:gs1_key_check, {:ok, {_key, {:error, :unauthorized}}}, socket) do
    {:noreply,
     reject_gs1_key(socket, "GS1 didn't accept this key. Check that you copied it correctly.")}
  end

  def handle_async(:gs1_key_check, {:ok, {_key, {:error, :forbidden}}}, socket) do
    {:noreply,
     reject_gs1_key(
       socket,
       "GS1 refused access for this key. Check its permissions in the GS1 portal."
     )}
  end

  def handle_async(:gs1_key_check, {:ok, {key, {:error, _reason}}}, socket) do
    {:noreply,
     save_gs1_key(
       socket,
       key,
       :warning,
       "GS1 key saved, but we couldn't reach GS1 to verify it."
     )}
  end

  def handle_async(:gs1_key_check, {:exit, {:shutdown, :cancel}}, socket),
    do: {:noreply, socket}

  def handle_async(:gs1_key_check, {:exit, _reason}, socket) do
    {:noreply, reject_gs1_key(socket, "We couldn't check this key. Try saving it again.")}
  end

  defp save_gs1_key(socket, key, kind, message) do
    case Organizations.set_gs1_api_key(socket.assigns.organization, key) do
      {:ok, updated} ->
        socket
        |> assign(:organization, updated)
        |> assign(:prefix_sync_error, nil)
        |> assign(:editing_gs1, false)
        |> assign(:gs1_check, :idle)
        |> put_flash(kind, message)

      {:error, _changeset} ->
        reject_gs1_key(socket, "Couldn't save that key.")
    end
  end

  defp save_tnt_key(socket, tier, key, kind, message) do
    case Organizations.set_epcis_api_key(socket.assigns.organization, tier, key) do
      {:ok, updated} ->
        socket
        |> assign(:organization, updated)
        |> assign(:editing_key_tier, nil)
        |> assign(:tnt_check, :idle)
        |> put_flash(kind, message)

      {:error, _changeset} ->
        reject_tnt_key(socket, "Couldn't save that key.")
    end
  end

  defp reject_tnt_key(socket, message), do: assign(socket, :tnt_check, {:error, message})

  defp close_tnt_form(socket) do
    socket =
      if socket.assigns.tnt_check == :checking,
        do: cancel_async(socket, :tnt_key_check),
        else: socket

    socket
    |> assign(:editing_key_tier, nil)
    |> assign(:tnt_check, :idle)
  end

  defp reject_gs1_key(socket, message), do: assign(socket, :gs1_check, {:error, message})

  defp close_gs1_form(socket) do
    socket =
      if socket.assigns.gs1_check == :checking,
        do: cancel_async(socket, :gs1_key_check),
        else: socket

    socket
    |> assign(:editing_gs1, false)
    |> assign(:gs1_check, :idle)
  end

  defp check_errors({:error, message}), do: [message]
  defp check_errors(_check), do: []

  defp tier_label("distributor"), do: "Distributor"
  defp tier_label("facility"), do: "Facility"
  defp tier_label("manufacturer"), do: "Manufacturer"

  defp tier_events("distributor"), do: "Receiving, packing, and shipping"
  defp tier_events("facility"), do: "Receiving and dispensing"
  defp tier_events("manufacturer"), do: "Commissioning, packing, and shipping"

  def key_last4(organization, "distributor"), do: organization.epcis_distributor_api_key_last4
  def key_last4(organization, "facility"), do: organization.epcis_facility_api_key_last4
  def key_last4(organization, "manufacturer"), do: organization.epcis_manufacturer_api_key_last4

  defp keys_needed?(organization, tiers) do
    Enum.any?(tiers, &(key_last4(organization, &1) in [nil, ""]))
  end

  defp clear_key_identity(%{kind: :gs1, last4: last4}), do: "GS1 key ending #{last4}"

  defp clear_key_identity(%{kind: :tnt, tier: tier, last4: last4}),
    do: "#{tier_label(tier)} key ending #{last4}"

  defp clear_key_fallback(%{kind: :gs1}),
    do: "Generating serials and shippers is paused until you add a new key."

  defp clear_key_fallback(_key),
    do: "Reporting for these events is paused until you add a new key."

  attr :organization, :map, required: true
  attr :editing_key_tier, :string, default: nil
  attr :tnt_check, :any, required: true

  def tnt_keys_card(assigns) do
    tiers = relevant_tiers(assigns.organization)

    assigns =
      assigns
      |> assign(:tiers, tiers)
      |> assign(:keys_needed?, keys_needed?(assigns.organization, tiers))

    ~H"""
    <section
      id="epcis-api-key-settings"
      class="td-card"
    >
      <.td_card_header
        title={if(@keys_needed?, do: "Add your TNT API key", else: "TNT API key")}
        subtitle="Connects your TNT reporting. Get your key from the Partner Portal."
      >
        <:actions>
          <.td_button
            variant="secondary"
            label="Partner Portal"
            glyph="arrow-up-right"
            href="https://trackiq.apeiro-digital.com/partners/docs"
            target="_blank"
            rel="noopener noreferrer"
          />
        </:actions>
      </.td_card_header>

      <div :if={@tiers == []} class="td-key-row">
        <div class="td-key-row-value is-empty">
          This organization has no distributor or facility reporting tier yet.
        </div>
      </div>

      <.api_key_row
        :for={tier <- @tiers}
        tier={tier}
        last4={key_last4(@organization, tier)}
        editing={@editing_key_tier == tier}
        check={@tnt_check}
      />
    </section>
    """
  end

  defp gs1_card_subtitle(%{gs1_member_id: nil}),
    do: "Connects your GS1 account. Get your key from the GS1 Portal."

  defp gs1_card_subtitle(_organization),
    do:
      "GS1 Kenya gave us this key when you signed in. It updates when an administrator signs in with GS1 Kenya."

  attr :organization, :map, required: true
  attr :editing_gs1, :boolean, required: true
  attr :gs1_check, :any, required: true

  def gs1_key_card(assigns) do
    ~H"""
    <section id="gs1-api-key-settings" class="td-card">
      <.td_card_header
        title={
          if(@organization.gs1_api_key_last4,
            do: "GS1 member API key",
            else: "Add your GS1 member API key"
          )
        }
        subtitle={gs1_card_subtitle(@organization)}
      >
        <:actions>
          <.td_button
            :if={ThamaniDawa.Gs1Sso.enabled?()}
            id="connect-gs1"
            variant={if(@organization.gs1_member_id, do: "secondary", else: "primary")}
            label={if(@organization.gs1_member_id, do: "Reconnect", else: "Connect with GS1 Kenya")}
            href="/auth/gs1?connect=1"
          />
          <.td_button
            variant="secondary"
            label="GS1 Portal"
            glyph="arrow-up-right"
            href="https://gs1kenya.org/"
            target="_blank"
            rel="noopener noreferrer"
          />
        </:actions>
      </.td_card_header>

      <div id="gs1-api-key-row" class={["td-key-row", @editing_gs1 && "is-editing"]}>
        <div class="td-key-row-meta">
          <b>API key</b>
        </div>

        <form
          :if={@editing_gs1}
          id="gs1-api-key-form"
          phx-submit="save_gs1_key"
          class="td-key-row-form"
        >
          <.td_input
            id="gs1-api-key-input"
            type="password"
            name="key"
            label="GS1 member API key"
            autocomplete="off"
            placeholder="Paste the GS1 member API key"
            readonly={@gs1_check == :checking}
            state={if(check_errors(@gs1_check) == [], do: "default", else: "error")}
            errors={check_errors(@gs1_check)}
          />
          <.td_button
            type="submit"
            variant="primary"
            label={if(@gs1_check == :checking, do: "Verifying…", else: "Save")}
            disabled={@gs1_check == :checking}
          />
          <.td_button
            type="button"
            variant="secondary"
            label="Cancel"
            phx-click="cancel_gs1_key"
          />
        </form>

        <div
          :if={!@editing_gs1}
          class={["td-key-row-value", is_nil(@organization.gs1_api_key_last4) && "is-empty"]}
        >
          <%= if @organization.gs1_api_key_last4 do %>
            {if @organization.gs1_member_id,
              do: "Connected through GS1 Kenya, key ending",
              else: "Key ending"} <code>{@organization.gs1_api_key_last4}</code>
          <% else %>
            No key saved
          <% end %>
        </div>
        <div
          :if={!@editing_gs1 and is_nil(@organization.gs1_member_id)}
          class="td-key-row-actions"
        >
          <.td_button
            type="button"
            id="edit-gs1-key"
            phx-click="edit_gs1_key"
            variant={if(@organization.gs1_api_key_last4, do: "secondary", else: "primary")}
            glyph={if(@organization.gs1_api_key_last4, do: nil, else: "plus")}
            label={if(@organization.gs1_api_key_last4, do: "Replace", else: "Add key")}
          />
          <.td_button
            :if={@organization.gs1_api_key_last4}
            type="button"
            id="clear-gs1-key"
            variant="secondary"
            label="Clear"
            phx-click="prompt_clear_gs1_key"
          />
        </div>
      </div>
    </section>
    """
  end

  attr :tier, :string, required: true
  attr :last4, :string, default: nil
  attr :editing, :boolean, default: false
  attr :check, :any, default: :idle

  def api_key_row(assigns) do
    ~H"""
    <div id={"tnt-api-key-#{@tier}"} class={["td-key-row", @editing && "is-editing"]}>
      <div class="td-key-row-meta">
        <b>{tier_label(@tier)}</b>
        <span>{tier_events(@tier)}</span>
      </div>

      <form
        :if={@editing}
        id={"tnt-api-key-form-#{@tier}"}
        phx-submit="save_api_key"
        class="td-key-row-form"
      >
        <input type="hidden" name="tier" value={@tier} />
        <.td_input
          id={"tnt-api-key-input-#{@tier}"}
          type="password"
          name="key"
          label={"#{tier_label(@tier)} API key"}
          autocomplete="off"
          placeholder="trk_live_…"
          readonly={@check == :checking}
          state={if(check_errors(@check) == [], do: "default", else: "error")}
          errors={check_errors(@check)}
        />
        <.td_button
          type="submit"
          variant="primary"
          label={if(@check == :checking, do: "Verifying…", else: "Save")}
          disabled={@check == :checking}
        />
        <.td_button type="button" variant="secondary" label="Cancel" phx-click="cancel_edit_api_key" />
      </form>

      <div :if={!@editing} class={["td-key-row-value", is_nil(@last4) && "is-empty"]}>
        <%= if @last4 do %>
          Key ending <code>{@last4}</code>
        <% else %>
          No key saved
        <% end %>
      </div>
      <div :if={!@editing} class="td-key-row-actions">
        <.td_button
          type="button"
          id={"edit-tnt-key-#{@tier}"}
          phx-click="edit_api_key"
          phx-value-tier={@tier}
          variant={if(@last4, do: "secondary", else: "primary")}
          glyph={if(@last4, do: nil, else: "plus")}
          label={if(@last4, do: "Replace", else: "Add key")}
        />
        <.td_button
          :if={@last4}
          type="button"
          id={"clear-tnt-key-#{@tier}"}
          variant="secondary"
          label="Clear"
          phx-click="prompt_clear_api_key"
          phx-value-tier={@tier}
        />
      </div>
    </div>
    """
  end

  attr :clearing_key, :map, default: nil

  def clear_key_modal(assigns) do
    ~H"""
    <.td_modal
      :if={@clearing_key}
      id="clear-key-confirm"
      show
      title="Clear this key?"
      subtitle={clear_key_identity(@clearing_key)}
      on_cancel={JS.push("cancel_clear_key")}
    >
      <:body>
        <p class="td-note">{clear_key_fallback(@clearing_key)}</p>
      </:body>
      <:footer>
        <.td_button
          type="button"
          variant="secondary"
          label="Cancel"
          phx-click="cancel_clear_key"
        />
        <.td_button
          :if={@clearing_key.kind == :tnt}
          id="confirm-clear-key"
          type="button"
          variant="danger-confirm"
          label="Clear key"
          phx-click="clear_api_key"
          phx-value-tier={@clearing_key.tier}
        />
        <.td_button
          :if={@clearing_key.kind == :gs1}
          id="confirm-clear-key"
          type="button"
          variant="danger-confirm"
          label="Clear key"
          phx-click="clear_gs1_key"
        />
      </:footer>
    </.td_modal>
    """
  end
end
