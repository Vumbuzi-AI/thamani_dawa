defmodule ThamaniDawaWeb.PartnerWebhooksLive do
  @moduledoc """
  Webhooks for one Partner API integration: the endpoints Thamani Dawa posts
  to, which events each receives, the delivery log, and the event catalogue
  with sample payloads. Requires `:integrations_manage`.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Partners.Admin
  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawa.Partners.Webhooks.{Catalog, Endpoint}
  alias ThamaniDawaWeb.TimeFormat

  @overlap_hours 24

  def mount(%{"id" => id}, _session, socket) do
    case Admin.get_integration(socket.assigns.current_scope, id) do
      {:ok, integration} ->
        {:ok,
         socket
         |> assign(:page_title, "Webhooks · #{integration.namespace}")
         |> assign(:integration, integration)
         |> assign(:groups, Catalog.groups(integration.role))
         |> assign(:secret, nil)
         |> assign(:confirming, nil)
         |> assign(:delivery, nil)
         |> assign(:sample, nil)
         |> assign(:filters, %{"state" => "", "event_type" => "", "endpoint_id" => ""})
         |> load_endpoints()}

      {:error, _} ->
        {:ok,
         socket
         |> put_flash(:error, "Integration not found.")
         |> push_navigate(to: ~p"/org/partner-api")}
    end
  end

  def handle_params(params, _url, socket) do
    {:noreply, socket |> assign(:delivery, nil) |> assign(:sample, nil) |> apply_action(params)}
  end

  defp apply_action(%{assigns: %{live_action: :new}} = socket, _params) do
    types = Catalog.types_for(socket.assigns.integration.role)
    put_endpoint_form(socket, nil, %{"url" => "", "event_types" => types}, "selected")
  end

  defp apply_action(%{assigns: %{live_action: :edit}} = socket, %{"endpoint_id" => endpoint_id}) do
    scope = socket.assigns.current_scope

    case Admin.get_webhook(scope, socket.assigns.integration, endpoint_id) do
      {:ok, endpoint} ->
        mode = if Endpoint.all_events?(endpoint), do: "all", else: "selected"
        attrs = %{"url" => endpoint.url, "event_types" => endpoint.event_types}
        put_endpoint_form(socket, endpoint, attrs, mode)

      {:error, _} ->
        socket
        |> put_flash(:error, "Endpoint not found.")
        |> push_patch(to: base_path(socket))
    end
  end

  defp apply_action(%{assigns: %{live_action: :deliveries}} = socket, params) do
    filters = Map.new(~w(state event_type endpoint_id), &{&1, params[&1] || ""})
    page = parse_page(params["page"])

    socket =
      socket
      |> assign(:filters, filters)
      |> assign(:event_options, Webhooks.delivered_event_types(socket.assigns.integration))
      |> assign(
        :deliveries,
        Webhooks.page_deliveries(socket.assigns.integration, filters, page)
      )

    with id when is_binary(id) <- params["delivery"],
         {:ok, delivery} <- Webhooks.fetch_delivery(socket.assigns.integration, id) do
      assign(socket, :delivery, delivery)
    else
      _ -> socket
    end
  end

  defp apply_action(%{assigns: %{live_action: :events}} = socket, params) do
    case params["sample"] do
      type when is_binary(type) ->
        if type in Catalog.types_for(socket.assigns.integration.role),
          do: assign(socket, :sample, type),
          else: socket

      _ ->
        socket
    end
  end

  defp apply_action(socket, _params), do: socket

  ## Endpoint form

  def handle_event("validate_endpoint", %{"webhook" => params}, socket) do
    {:noreply,
     put_endpoint_form(
       socket,
       socket.assigns.editing,
       endpoint_attrs(params),
       params["mode"] || "selected"
     )}
  end

  def handle_event("toggle_group", %{"group" => key}, socket) do
    group_types =
      socket.assigns.groups
      |> Enum.find(%{events: []}, &(&1.key == key))
      |> Map.fetch!(:events)
      |> Enum.map(& &1.type)

    selected = socket.assigns.selected

    selected =
      if Enum.all?(group_types, &MapSet.member?(selected, &1)),
        do: Enum.reduce(group_types, selected, &MapSet.delete(&2, &1)),
        else: Enum.reduce(group_types, selected, &MapSet.put(&2, &1))

    attrs = %{
      "url" => socket.assigns.form[:url].value || "",
      "event_types" => MapSet.to_list(selected)
    }

    {:noreply, put_endpoint_form(socket, socket.assigns.editing, attrs, "selected")}
  end

  def handle_event("save_endpoint", %{"webhook" => params}, socket) do
    attrs = submit_attrs(params)
    scope = socket.assigns.current_scope
    integration = socket.assigns.integration

    result =
      case socket.assigns.editing do
        nil -> Admin.create_webhook(scope, integration, attrs)
        endpoint -> Admin.update_webhook(scope, integration, endpoint.id, attrs)
      end

    case result do
      {:ok, endpoint, secret} ->
        {:noreply,
         socket
         |> assign(:secret, %{url: endpoint.url, value: secret, rotated: false})
         |> load_endpoints()
         |> push_patch(to: base_path(socket))}

      {:ok, _endpoint} ->
        {:noreply,
         socket
         |> put_flash(:info, "Endpoint saved.")
         |> load_endpoints()
         |> push_patch(to: base_path(socket))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:mode, params["mode"] || "selected")
         |> assign(:selected, MapSet.new(List.wrap(attrs["event_types"])))
         |> assign(:form, to_form(changeset, as: :webhook))}

      {:error, {:validation, _field, message}} ->
        {:noreply, put_flash(socket, :error, message)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Endpoint not found.")}
    end
  end

  ## Endpoint actions

  def handle_event("toggle_endpoint", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    integration = socket.assigns.integration

    with {:ok, endpoint} <- Admin.get_webhook(scope, integration, id),
         {:ok, updated} <- Admin.set_webhook_active(scope, integration, id, not endpoint.active) do
      message = if updated.active, do: "Endpoint resumed.", else: "Endpoint paused."
      {:noreply, socket |> put_flash(:info, message) |> load_endpoints()}
    else
      _ -> {:noreply, put_flash(socket, :error, "Endpoint not found.")}
    end
  end

  def handle_event("test_endpoint", %{"id" => id}, socket) do
    case Admin.test_webhook(socket.assigns.current_scope, socket.assigns.integration, id) do
      {:ok, _delivery} ->
        {:noreply,
         socket
         |> put_flash(:info, "Test event queued. It shows under Deliveries within a few seconds.")
         |> load_endpoints()}

      {:error, :endpoint_paused} ->
        {:noreply, put_flash(socket, :error, "Resume the endpoint before sending a test.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Endpoint not found.")}
    end
  end

  def handle_event("confirm", %{"action" => action, "id" => id}, socket)
      when action in ["rotate", "delete"],
      do: {:noreply, assign(socket, :confirming, %{action: action, id: id})}

  def handle_event("cancel_confirm", _params, socket),
    do: {:noreply, assign(socket, :confirming, nil)}

  def handle_event("rotate_secret", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    socket = assign(socket, :confirming, nil)

    case Admin.rotate_webhook_secret(scope, socket.assigns.integration, id, @overlap_hours) do
      {:ok, endpoint, secret} ->
        {:noreply,
         socket
         |> assign(:secret, %{url: endpoint.url, value: secret, rotated: true})
         |> load_endpoints()
         |> push_patch(to: base_path(socket))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Endpoint not found.")}
    end
  end

  def handle_event("delete_endpoint", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    socket = assign(socket, :confirming, nil)

    case Admin.delete_webhook(scope, socket.assigns.integration, id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Endpoint removed.")
         |> load_endpoints()
         |> push_patch(to: base_path(socket))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Endpoint not found.")}
    end
  end

  def handle_event("dismiss_secret", _params, socket),
    do: {:noreply, assign(socket, :secret, nil)}

  ## Deliveries

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ["state", "event_type", "endpoint_id"] do
    filters = Map.put(socket.assigns.filters, field, value)
    {:noreply, push_patch(socket, to: deliveries_path(socket.assigns.integration, filters))}
  end

  def handle_event("redeliver", %{"id" => id}, socket) do
    case Admin.redeliver_webhook(socket.assigns.current_scope, socket.assigns.integration, id) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Redelivery queued.")
         |> push_patch(to: deliveries_path(socket.assigns.integration, socket.assigns.filters))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Delivery not found.")}
    end
  end

  ## Helpers

  defp load_endpoints(socket) do
    {:ok, endpoints} =
      Admin.list_webhooks(socket.assigns.current_scope, socket.assigns.integration)

    socket
    |> assign(:endpoints, endpoints)
    |> assign(:last_deliveries, Webhooks.last_deliveries(socket.assigns.integration))
  end

  defp put_endpoint_form(socket, endpoint, attrs, mode) do
    changeset =
      case endpoint do
        nil -> Webhooks.change_endpoint(attrs)
        endpoint -> Endpoint.update_changeset(endpoint, attrs)
      end

    selected =
      attrs["event_types"]
      |> List.wrap()
      |> Enum.reject(&(&1 == Catalog.all()))
      |> MapSet.new()

    socket
    |> assign(:editing, endpoint)
    |> assign(:mode, mode)
    |> assign(:selected, selected)
    |> assign(:form, to_form(changeset, as: :webhook))
  end

  defp endpoint_attrs(params) do
    %{
      "url" => params["url"] || "",
      "event_types" =>
        params |> Map.get("event_types", []) |> List.wrap() |> Enum.reject(&(&1 == ""))
    }
  end

  defp submit_attrs(params) do
    attrs = endpoint_attrs(params)

    if params["mode"] == "all",
      do: %{attrs | "event_types" => [Catalog.all()]},
      else: attrs
  end

  defp parse_page(value) do
    case Integer.parse(to_string(value)) do
      {page, ""} when page > 0 -> page
      _ -> 1
    end
  end

  defp base_path(socket), do: ~p"/org/partner-api/#{socket.assigns.integration.id}/webhooks"

  defp deliveries_path(integration, filters) do
    query = filters |> Enum.reject(fn {_k, v} -> v in [nil, ""] end) |> Map.new()
    ~p"/org/partner-api/#{integration.id}/webhooks/deliveries?#{query}"
  end

  defp delivery_path(integration, filters, delivery_id) do
    query =
      filters
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
      |> Map.new()
      |> Map.put("delivery", delivery_id)

    ~p"/org/partner-api/#{integration.id}/webhooks/deliveries?#{query}"
  end

  defp tab_path(integration, :endpoints), do: ~p"/org/partner-api/#{integration.id}/webhooks"

  defp tab_path(integration, :deliveries),
    do: ~p"/org/partner-api/#{integration.id}/webhooks/deliveries"

  defp tab_path(integration, :events), do: ~p"/org/partner-api/#{integration.id}/webhooks/events"

  defp tab(live_action) when live_action in [:deliveries, :events], do: live_action
  defp tab(_live_action), do: :endpoints

  defp events_summary(%Endpoint{} = endpoint) do
    if Endpoint.all_events?(endpoint),
      do: "All events",
      else: count_label(length(endpoint.event_types), "event")
  end

  defp events_detail(%Endpoint{} = endpoint) do
    if Endpoint.all_events?(endpoint),
      do: "Including ones added later",
      else: endpoint.event_types |> Enum.take(2) |> Enum.join(", ") |> more(endpoint.event_types)
  end

  defp more(text, types) when length(types) > 2, do: "#{text} +#{length(types) - 2}"
  defp more(text, _types), do: text

  defp count_label(1, noun), do: "1 #{noun}"
  defp count_label(n, noun), do: "#{n} #{noun}s"

  defp endpoint_tone(%Endpoint{active: true}), do: "success"
  defp endpoint_tone(%Endpoint{disabled_reason: reason}) when is_binary(reason), do: "danger"
  defp endpoint_tone(%Endpoint{}), do: "warning"

  defp endpoint_label(%Endpoint{active: true}), do: "Active"
  defp endpoint_label(%Endpoint{disabled_reason: reason}) when is_binary(reason), do: "Disabled"
  defp endpoint_label(%Endpoint{}), do: "Paused"

  defp delivery_tone("delivered"), do: "success"
  defp delivery_tone("failed"), do: "danger"
  defp delivery_tone(_state), do: "neutral"

  defp delivery_label("delivered"), do: "Delivered"
  defp delivery_label("failed"), do: "Failed"
  defp delivery_label(_state), do: "Pending"

  defp group_selected?(group, selected),
    do: Enum.all?(group.events, &MapSet.member?(selected, &1.type))

  defp endpoint_options(endpoints),
    do: [{"", "Any"} | Enum.map(endpoints, &{&1.id, URI.parse(&1.url).host || &1.url})]

  defp pretty(value), do: Jason.encode!(value, pretty: true)

  def render(assigns) do
    ~H"""
    <Layouts.org_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/org/partner-api"}
    >
      <.td_list_page
        title={"Webhooks for #{@integration.namespace}"}
        subtitle="Thamani Dawa posts signed JSON to your URLs when something happens. Choose which events each URL gets."
        back={~p"/org/partner-api"}
      >
        <:actions>
          <.td_button
            id="new-endpoint"
            variant="primary"
            label="Add endpoint"
            glyph="plus"
            patch={~p"/org/partner-api/#{@integration.id}/webhooks/new"}
          />
        </:actions>

        <:tabs>
          <.td_tab
            id="tab-endpoints"
            label="Endpoints"
            count={length(@endpoints)}
            active={tab(@live_action) == :endpoints}
            phx-click={JS.patch(tab_path(@integration, :endpoints))}
          />
          <.td_tab
            id="tab-deliveries"
            label="Deliveries"
            active={tab(@live_action) == :deliveries}
            phx-click={JS.patch(tab_path(@integration, :deliveries))}
          />
          <.td_tab
            id="tab-events"
            label="Event catalogue"
            active={tab(@live_action) == :events}
            phx-click={JS.patch(tab_path(@integration, :events))}
          />
        </:tabs>

        <:filters :if={@live_action == :deliveries}>
          <div class="td-filter-row">
            <.td_filter_menu
              id="deliveries"
              field="state"
              label="Status"
              value={@filters["state"]}
              options={[
                {"", "Any"},
                {"pending", "Pending"},
                {"delivered", "Delivered"},
                {"failed", "Failed"}
              ]}
            />
            <.td_filter_menu
              id="deliveries"
              field="event_type"
              label="Event"
              value={@filters["event_type"]}
              searchable
              options={[{"", "Any"} | Enum.map(@event_options, &{&1, &1})]}
            />
            <.td_filter_menu
              id="deliveries"
              field="endpoint_id"
              label="Endpoint"
              value={@filters["endpoint_id"]}
              options={endpoint_options(@endpoints)}
            />
            <.td_toolbar_count
              id="deliveries-count"
              shown={length(@deliveries.entries)}
              total={@deliveries.total_entries}
              noun="deliveries"
            />
          </div>
        </:filters>

        <%= case tab(@live_action) do %>
          <% :deliveries -> %>
            {deliveries(assigns)}
          <% :events -> %>
            {events(assigns)}
          <% :endpoints -> %>
            {endpoints(assigns)}
        <% end %>
      </.td_list_page>

      {endpoint_modal(assigns)}

      <.td_modal
        :if={@secret}
        id="webhook-secret-modal"
        width={600}
        show
        title={if @secret.rotated, do: "New signing secret", else: "Endpoint added"}
        subtitle={@secret.url}
        on_cancel={JS.push("dismiss_secret")}
      >
        <:body>
          <div class="flex flex-col gap-4">
            <p class="td-note">
              Copy this signing secret now. It is shown only once. Use it to check the
              <code class="font-mono">Thamani-Signature</code>
              header on every request.
              <span :if={@secret.rotated}>
                The old secret keeps signing alongside it for 24 hours.
              </span>
            </p>

            <div class="flex items-stretch gap-2">
              <code id="webhook-secret" class="td-json flex-1 select-all break-all">
                {@secret.value}
              </code>
              <.td_button
                id="copy-webhook-secret"
                type="button"
                label="Copy"
                phx-hook=".CopyText"
                data-target="webhook-secret"
              />
            </div>
          </div>
        </:body>

        <:footer>
          <.td_button
            id="dismiss-webhook-secret"
            variant="primary"
            label="I've stored it"
            phx-click="dismiss_secret"
          />
        </:footer>
      </.td_modal>

      <.td_confirm
        :if={@confirming && @confirming.action == "rotate"}
        id="rotate-secret-confirm"
        title="Rotate the signing secret?"
        body="A new secret is created and shown once. The current secret keeps signing alongside it for 24 hours, so you can switch over without missing a delivery."
        confirm="Rotate secret"
        confirm_id="confirm-rotate-secret"
        confirm_click="rotate_secret"
        confirm_value_id={@confirming.id}
        on_cancel={JS.push("cancel_confirm")}
      />

      <.td_confirm
        :if={@confirming && @confirming.action == "delete"}
        id="delete-endpoint-confirm"
        title="Remove this endpoint?"
        body="It stops receiving events straight away and pending deliveries to it are dropped. This cannot be undone."
        confirm="Remove endpoint"
        confirm_id="confirm-delete-endpoint"
        confirm_click="delete_endpoint"
        confirm_value_id={@confirming.id}
        on_cancel={JS.push("cancel_confirm")}
      />

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyText">
        export default {
          mounted() {
            this.el.addEventListener("click", () => {
              const source = document.getElementById(this.el.dataset.target)
              if (!source) return
              navigator.clipboard.writeText(source.innerText.trim()).then(() => {
                const label = this.el.querySelector("span") || this.el
                const text = label.innerText
                label.innerText = "Copied"
                setTimeout(() => { label.innerText = text }, 1500)
              })
            })
          }
        }
      </script>
    </Layouts.org_shell>
    """
  end

  defp endpoints(assigns) do
    ~H"""
    <.table id="webhook-endpoints" rows={@endpoints}>
      <:col :let={endpoint} label="Endpoint">
        <span class="td-mono">{endpoint.url}</span>
        <span class="td-sub">Added {TimeFormat.date(endpoint.inserted_at)}</span>
      </:col>

      <:col :let={endpoint} label="Events">
        {events_summary(endpoint)}
        <span class="td-sub">{events_detail(endpoint)}</span>
      </:col>

      <:col :let={endpoint} label="Last delivery" mobile="hidden">
        <%= case Map.get(@last_deliveries, endpoint.id) do %>
          <% nil -> %>
            <span class="td-sub">Nothing sent yet</span>
          <% delivery -> %>
            <.td_badge tone={delivery_tone(delivery.state)} label={delivery_label(delivery.state)} />
            <span class="td-sub">
              {delivery.event_type} · {TimeFormat.short_datetime(delivery.inserted_at)}
            </span>
        <% end %>
      </:col>

      <:col :let={endpoint} label="Status" mobile="aside">
        <.td_badge tone={endpoint_tone(endpoint)} label={endpoint_label(endpoint)} />
        <span :if={endpoint.disabled_reason} class="td-sub">{endpoint.disabled_reason}</span>
      </:col>

      <:action :let={endpoint}>
        <div class="td-row-menu">
          <.td_icon_button
            id={"endpoint-menu-#{endpoint.id}"}
            label="Endpoint actions"
            phx-click={JS.toggle(to: "#endpoint-menu-list-#{endpoint.id}")}
          >
            <:icon><.td_icon name="dots-three" /></:icon>
          </.td_icon_button>

          <div id={"endpoint-menu-list-#{endpoint.id}"} class="td-row-menu-list" hidden>
            <.td_menu_item
              id={"edit-endpoint-#{endpoint.id}"}
              label="Edit"
              patch={~p"/org/partner-api/#{@integration.id}/webhooks/#{endpoint.id}/edit"}
            />
            <.td_menu_item
              :if={endpoint.active}
              id={"test-endpoint-#{endpoint.id}"}
              label="Send test event"
              phx-click="test_endpoint"
              phx-value-id={endpoint.id}
            />
            <.td_menu_item
              id={"toggle-endpoint-#{endpoint.id}"}
              label={if endpoint.active, do: "Pause", else: "Resume"}
              phx-click="toggle_endpoint"
              phx-value-id={endpoint.id}
            />
            <.td_menu_item
              id={"rotate-endpoint-#{endpoint.id}"}
              label="Rotate secret"
              phx-click={JS.push("confirm", value: %{action: "rotate", id: endpoint.id})}
            />
            <.td_menu_item
              id={"delete-endpoint-#{endpoint.id}"}
              label="Remove"
              tone="danger"
              phx-click={JS.push("confirm", value: %{action: "delete", id: endpoint.id})}
            />
          </div>
        </div>
      </:action>

      <:empty_state>
        <.td_empty
          id="endpoints-empty"
          icon="broadcast"
          title="No endpoints yet"
          hint="Add a URL on your system, pick the events it should get, and we post them as they happen."
        >
          <:action>
            <.td_button
              id="empty-new-endpoint"
              variant="primary"
              label="Add endpoint"
              glyph="plus"
              patch={~p"/org/partner-api/#{@integration.id}/webhooks/new"}
            />
          </:action>
        </.td_empty>
      </:empty_state>
    </.table>
    """
  end

  defp deliveries(assigns) do
    ~H"""
    <.table
      id="webhook-deliveries"
      rows={@deliveries.entries}
      row_click={fn delivery -> JS.patch(delivery_path(@integration, @filters, delivery.id)) end}
    >
      <:col :let={delivery} label="Event">
        <.link
          class="td-link td-mono"
          patch={delivery_path(@integration, @filters, delivery.id)}
        >
          {delivery.event_type}
        </.link>
        <span class="td-sub">{TimeFormat.datetime(delivery.inserted_at)}</span>
      </:col>

      <:col :let={delivery} label="Endpoint" mobile="hidden">
        <span class="td-mono">{delivery.endpoint.url}</span>
      </:col>

      <:col :let={delivery} label="Status" mobile="aside">
        <.td_badge tone={delivery_tone(delivery.state)} label={delivery_label(delivery.state)} />
        <span :if={delivery.last_error} class="td-sub">{delivery.last_error}</span>
      </:col>

      <:col :let={delivery} label="Attempts" mobile="hidden">
        <span class="is-num">{delivery.attempts}</span>
      </:col>

      <:col :let={delivery} label="Response" mobile="hidden">
        {if delivery.last_status, do: "HTTP #{delivery.last_status}", else: "—"}
      </:col>

      <:action :let={delivery}>
        <.td_button
          :if={delivery.state != "pending"}
          id={"redeliver-#{delivery.id}"}
          label="Redeliver"
          phx-click="redeliver"
          phx-value-id={delivery.id}
        />
      </:action>

      <:empty_state>
        <.td_empty
          id="deliveries-empty"
          icon="paper-plane-tilt"
          title={
            if Enum.any?(@filters, fn {_k, v} -> v != "" end),
              do: "No deliveries match these filters",
              else: "Nothing sent yet"
          }
          hint="Deliveries show here as events happen. Send a test event from the Endpoints tab to try one."
        />
      </:empty_state>
    </.table>

    <.td_pagination
      id="deliveries-pagination"
      page={@deliveries}
      path={deliveries_path(@integration, @filters)}
      noun="deliveries"
      patch
    />

    <.td_drawer
      :if={@delivery}
      id="delivery-drawer"
      title={@delivery.event_type}
      subtitle={"Event #{@delivery.event_id}"}
      on_close={JS.patch(deliveries_path(@integration, @filters))}
    >
      <div class="td-kv-grid">
        <.td_key_value label="Status" value={delivery_label(@delivery.state)} />
        <.td_key_value label="Attempts" value={@delivery.attempts} />
        <.td_key_value
          label="Response"
          value={if @delivery.last_status, do: "HTTP #{@delivery.last_status}"}
        />
        <.td_key_value label="Created" value={TimeFormat.datetime(@delivery.inserted_at)} />
        <.td_key_value label="Delivered" value={TimeFormat.datetime(@delivery.delivered_at)} />
        <.td_key_value label="Endpoint" value={@delivery.endpoint.url} mono />
      </div>

      <p :if={@delivery.last_error} class="td-note">Last error: {@delivery.last_error}</p>

      <section class="flex flex-col gap-2">
        <h3 class="td-sec">Payload</h3>
        <pre id="delivery-payload" class="td-json max-h-none!">{pretty(@delivery.payload)}</pre>
      </section>

      <:footer>
        <.td_button
          :if={@delivery.state != "pending"}
          id="drawer-redeliver"
          variant="primary"
          label="Redeliver"
          phx-click="redeliver"
          phx-value-id={@delivery.id}
        />
      </:footer>
    </.td_drawer>
    """
  end

  defp events(assigns) do
    ~H"""
    <div id="event-catalogue" class="td-stack">
      <p class="td-note">
        Every request carries <code class="font-mono">Thamani-Event-Id</code>,
        <code class="font-mono">Thamani-Event-Type</code>
        and <code class="font-mono">Thamani-Signature</code>
        headers. Deliveries are retried for about 16 hours, so deduplicate on the event id.
      </p>

      <div :for={group <- @groups} id={"event-group-#{group.key}"} class="td-card">
        <.td_card_header title={group.title} subtitle={group.description} />
        <div class="td-list-table">
          <table class="td-rows">
            <thead>
              <tr>
                <th>Event</th>
                <th>When it is sent</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={event <- group.events} id={"event-#{event.type}"}>
                <td class="td-mono">{event.type}</td>
                <td class="is-wrap">{event.description}</td>
                <td class="td-row-actions">
                  <.td_button
                    id={"sample-#{event.type}"}
                    label="Sample payload"
                    patch={
                      ~p"/org/partner-api/#{@integration.id}/webhooks/events?#{%{sample: event.type}}"
                    }
                  />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>

    <.td_drawer
      :if={@sample}
      id="sample-drawer"
      title={@sample}
      subtitle={Catalog.description(@sample)}
      on_close={JS.patch(tab_path(@integration, :events))}
    >
      <pre id="sample-payload" class="td-json max-h-none!">{pretty(Catalog.sample_envelope(@sample))}</pre>
    </.td_drawer>
    """
  end

  defp endpoint_modal(assigns) do
    ~H"""
    <.td_modal
      :if={@live_action in [:new, :edit]}
      id="endpoint-modal"
      class="is-tall"
      width={760}
      show
      title={if @live_action == :new, do: "Add endpoint", else: "Edit endpoint"}
      subtitle="We POST each event to this URL as JSON and retry failures for about 16 hours."
      on_cancel={JS.patch(tab_path(@integration, :endpoints))}
    >
      <:body>
        <.form
          for={@form}
          id="endpoint-form"
          phx-change="validate_endpoint"
          phx-submit="save_endpoint"
          class="td-modal-form is-spacious"
        >
          <.td_input
            field={@form[:url]}
            label="URL"
            placeholder="https://erp.example.com/hooks/thamani"
            hint="HTTPS on a public host. Answer with any 2xx status within 10 seconds."
          />

          <fieldset class="td-fieldset">
            <legend class="td-field-label">Events to send</legend>

            <div class="td-check-list">
              <label class="td-check">
                <input
                  id="mode-all"
                  type="radio"
                  name="webhook[mode]"
                  value="all"
                  checked={@mode == "all"}
                />
                <span>
                  All events
                  <span class="td-note block">
                    Everything this integration can receive, including events added later.
                  </span>
                </span>
              </label>
              <label class="td-check">
                <input
                  id="mode-selected"
                  type="radio"
                  name="webhook[mode]"
                  value="selected"
                  checked={@mode == "selected"}
                />
                <span>
                  Only the events I choose
                  <span class="td-note block">{count_label(MapSet.size(@selected), "event")} selected</span>
                </span>
              </label>
            </div>

            <p :for={{msg, _} <- @form[:event_types].errors} class="td-field-error">{msg}</p>
          </fieldset>

          <input type="hidden" name="webhook[event_types][]" value="" />

          <div :if={@mode == "selected"} id="event-picker" class="flex flex-col gap-5">
            <fieldset :for={group <- @groups} id={"pick-#{group.key}"} class="td-fieldset">
              <div class="flex items-center justify-between gap-3">
                <legend class="td-field-label">{group.title}</legend>
                <.td_button
                  id={"toggle-group-#{group.key}"}
                  type="button"
                  label={if group_selected?(group, @selected), do: "Clear", else: "Select all"}
                  phx-click="toggle_group"
                  phx-value-group={group.key}
                />
              </div>

              <div class="td-check-list sm:grid! sm:grid-cols-2">
                <label :for={event <- group.events} class="td-check items-start!">
                  <input
                    type="checkbox"
                    name="webhook[event_types][]"
                    value={event.type}
                    checked={MapSet.member?(@selected, event.type)}
                  />
                  <span>
                    <span class="font-mono text-[12px]">{event.type}</span>
                    <span class="td-note block">{event.description}</span>
                  </span>
                </label>
              </div>
            </fieldset>
          </div>
        </.form>
      </:body>

      <:footer>
        <.td_button
          type="button"
          variant="secondary"
          label="Cancel"
          phx-click={JS.patch(tab_path(@integration, :endpoints))}
        />
        <.td_button
          id="save-endpoint"
          type="submit"
          variant="primary"
          label={if @live_action == :new, do: "Add endpoint", else: "Save changes"}
          form="endpoint-form"
        />
      </:footer>
    </.td_modal>
    """
  end
end
