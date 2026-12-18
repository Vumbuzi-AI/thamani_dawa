defmodule ThamaniDawaWeb.ManufacturerNotificationLive.Index do
  @moduledoc "Email notification rules and the log of emails they sent."

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Notifications

  import ThamaniDawaWeb.NotificationLive.Helpers
  alias ThamaniDawaWeb.TimeFormat

  def mount(_params, session, socket) do
    portal = notification_portal(session)

    {:ok,
     socket
     |> assign(:notification_portal, portal)
     |> assign(:page_title, "Email rules")
     |> assign(:confirming_delete, nil)
     |> assign(:open_menu_id, nil)}
  end

  def handle_params(_params, _url, socket) do
    {:noreply, load(socket)}
  end

  defp load(socket) do
    org_id = socket.assigns.current_scope.organization_id

    socket = assign(socket, :open_menu_id, nil)

    case socket.assigns.live_action do
      :sent ->
        socket
        |> assign(:rules, [])
        |> assign(
          :deliveries,
          Notifications.list_deliveries(org_id, 100, socket.assigns.notification_portal)
        )

      _ ->
        socket
        |> assign(:rules, Notifications.list_rules(org_id, socket.assigns.notification_portal))
        |> assign(:deliveries, [])
    end
  end

  def handle_event("toggle_menu", %{"id" => id}, socket) do
    id = to_string(id)

    {:noreply,
     assign(
       socket,
       :open_menu_id,
       if(socket.assigns.open_menu_id == id, do: nil, else: id)
     )}
  end

  def handle_event("close_menu", %{"id" => id}, socket) do
    id = to_string(id)

    {:noreply,
     assign(
       socket,
       :open_menu_id,
       if(socket.assigns.open_menu_id == id, do: nil, else: socket.assigns.open_menu_id)
     )}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    rule = Notifications.get_rule!(scope.organization_id, id, socket.assigns.notification_portal)

    result =
      case rule.status do
        "active" -> Notifications.pause_rule(scope, rule)
        "paused" -> Notifications.resume_rule(scope, rule)
        _ -> {:error, :draft}
      end

    socket =
      case result do
        {:ok, %{status: "active"}} -> put_flash(socket, :info, "Rule turned on.")
        {:ok, _} -> put_flash(socket, :info, "Rule paused. No emails will be sent.")
        _ -> put_flash(socket, :error, "This rule can't be turned on yet. Open it to finish it.")
      end

    {:noreply, load(socket)}
  end

  def handle_event("confirm_delete", %{"id" => id}, socket) do
    rule =
      Notifications.get_rule!(
        socket.assigns.current_scope.organization_id,
        id,
        socket.assigns.notification_portal
      )

    {:noreply, assign(socket, confirming_delete: rule, open_menu_id: nil)}
  end

  def handle_event("cancel_delete", _params, socket) do
    {:noreply, assign(socket, :confirming_delete, nil)}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope
    rule = Notifications.get_rule!(scope.organization_id, id, socket.assigns.notification_portal)

    socket =
      case Notifications.delete_rule(scope, rule) do
        {:ok, _} -> put_flash(socket, :info, "Rule deleted.")
        _ -> put_flash(socket, :error, "Couldn't delete the rule.")
      end

    {:noreply, socket |> assign(:confirming_delete, nil) |> load()}
  end

  def handle_event("resend", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    delivery =
      Notifications.get_delivery!(scope.organization_id, id, socket.assigns.notification_portal)

    socket =
      case Notifications.resend(scope, delivery) do
        {:ok, _} -> put_flash(socket, :info, "Sending again.")
        _ -> put_flash(socket, :error, "Couldn't send it again.")
      end

    {:noreply, load(socket)}
  end

  def render(assigns) do
    ~H"""
    <.notification_shell
      portal={@notification_portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={notification_path(@notification_portal)}
    >
      <.td_list_page
        title="Email rules"
        subtitle="Emails we send to your partners and team when work is done."
      >
        <:actions>
          <.td_button
            id="new-notification-rule"
            variant="primary"
            label="New email rule"
            navigate={notification_path(@notification_portal, "/new")}
          />
        </:actions>

        <:tabs>
          <.td_tab
            id="notifications-tab-rules"
            label="Rules"
            active={@live_action == :index}
            patch={notification_path(@notification_portal)}
          />
          <.td_tab
            id="notifications-tab-sent"
            label="Sent emails"
            active={@live_action == :sent}
            patch={notification_path(@notification_portal, "/sent")}
          />
        </:tabs>

        <div :if={@live_action == :index} class="td-list-table">
          <table :if={@rules != []} id="notification-rules" class="td-rows">
            <thead>
              <tr>
                <th>Sends when</th>
                <th>To</th>
                <th>Products</th>
                <th>Status</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={rule <- @rules}
                id={"rule-#{rule.id}"}
              >
                <td>
                  <.link
                    class="td-link"
                    navigate={notification_path(@notification_portal, "/#{rule.id}")}
                  >
                    {Notifications.when_text(rule)}
                  </.link>
                </td>
                <td class="is-wrap">{recipients_text(rule.recipients)}</td>
                <td>{if rule.all_products, do: "All products", else: products_text(rule)}</td>
                <td>
                  <.td_badge tone={status_tone(rule.status)} label={status_label(rule.status)} />
                </td>
                <td class="td-row-actions">
                  <.td_switch
                    :if={rule.status in ["active", "paused"]}
                    id={"toggle-rule-#{rule.id}"}
                    on={rule.status == "active"}
                    label={if rule.status == "active", do: "Pause rule", else: "Turn rule on"}
                    phx-click="toggle"
                    phx-value-id={rule.id}
                  />
                  <div
                    class="td-row-menu"
                    phx-click-away={JS.push("close_menu", value: %{id: rule.id})}
                  >
                    <.td_icon_button
                      id={"btn-row-menu-#{rule.id}"}
                      label="Row actions"
                      phx-click="toggle_menu"
                      phx-value-id={rule.id}
                    >
                      <:icon><.td_icon name="dots-three" /></:icon>
                    </.td_icon_button>

                    <div
                      :if={@open_menu_id == to_string(rule.id)}
                      id={"rule-row-menu-#{rule.id}"}
                      class="td-row-menu-list"
                    >
                      <.td_menu_item
                        :if={rule.status == "draft"}
                        id={"continue-rule-#{rule.id}"}
                        label="Continue"
                        navigate={notification_path(@notification_portal, "/#{rule.id}")}
                      />
                      <.td_menu_item
                        :if={rule.status in ["active", "paused"]}
                        id={"edit-rule-#{rule.id}"}
                        label="Edit"
                        navigate={notification_path(@notification_portal, "/#{rule.id}")}
                      />
                      <.td_menu_item
                        id={"delete-rule-#{rule.id}"}
                        label="Delete"
                        tone="danger"
                        phx-click="confirm_delete"
                        phx-value-id={rule.id}
                      />
                    </div>
                  </div>
                </td>
              </tr>
            </tbody>
          </table>

          <.td_empty
            :if={@rules == []}
            id="notification-rules-empty"
            icon="envelope-simple"
            title="No email rules yet"
            hint="Start from a common rule and we fill in most of it."
          >
            <:action>
              <.td_button
                id="empty-new-notification-rule"
                label="New email rule"
                navigate={notification_path(@notification_portal, "/new")}
              />
            </:action>
          </.td_empty>
        </div>

        <div :if={@live_action == :sent} class="td-list-table">
          <table :if={@deliveries != []} id="notification-deliveries" class="td-rows">
            <thead>
              <tr>
                <th>Sent</th>
                <th>Subject</th>
                <th>To</th>
                <th>Status</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={d <- @deliveries} id={"delivery-#{d.id}"}>
                <td class="td-sub">{TimeFormat.date(d.sent_at || d.inserted_at)}</td>
                <td class="is-wrap">
                  {d.subject}
                  <span :if={d.error && d.status != "sent"} class="td-sub">{d.error}</span>
                </td>
                <td class="is-wrap">{recipients_text(d.recipients)}</td>
                <td>
                  <.td_badge tone={delivery_tone(d)} label={delivery_label(d)} />
                </td>
                <td class="td-row-actions">
                  <.td_button
                    :if={d.status in ["failed", "cancelled"]}
                    id={"resend-#{d.id}"}
                    label="Send again"
                    phx-click="resend"
                    phx-value-id={d.id}
                  />
                </td>
              </tr>
            </tbody>
          </table>

          <.td_empty
            :if={@deliveries == []}
            id="notification-deliveries-empty"
            icon="envelope-simple"
            title="No emails sent yet"
            hint="Emails show here once a rule sends one."
          />
        </div>
      </.td_list_page>

      <.td_confirm
        :if={@confirming_delete}
        id="delete-rule-confirm"
        title={
          if @confirming_delete.status == "draft",
            do: "Delete this draft rule?",
            else: "Delete this rule?"
        }
        subtitle={Notifications.when_text(@confirming_delete)}
        body={
          if @confirming_delete.status == "draft",
            do: "This draft will be removed. Nothing was ever sent.",
            else: "No more emails will be sent."
        }
        confirm="Delete"
        confirm_click="delete"
        confirm_id="confirm-delete-rule"
        confirm_value_id={@confirming_delete.id}
        on_cancel={JS.push("cancel_delete")}
      />
    </.notification_shell>
    """
  end

  defp recipients_text([]), do: "No one yet"
  defp recipients_text([one]), do: one
  defp recipients_text([one | rest]), do: "#{one} and #{length(rest)} more"

  defp products_text(%{product_ids: ids}),
    do: "#{length(ids)} #{if length(ids) == 1, do: "product", else: "products"}"

  defp status_tone("active"), do: "success"
  defp status_tone("paused"), do: "neutral"
  defp status_tone(_), do: "warning"

  defp status_label("active"), do: "On"
  defp status_label("paused"), do: "Paused"
  defp status_label(_), do: "Draft"

  defp delivery_tone(%{status: "sent"}), do: "success"
  defp delivery_tone(%{status: "failed"}), do: "danger"
  defp delivery_tone(%{status: "queued"}), do: "info"
  defp delivery_tone(_), do: "neutral"

  defp delivery_label(%{status: "sent", link_revoked_at: %DateTime{}}), do: "Sent · links off"
  defp delivery_label(%{status: "sent"}), do: "Sent"
  defp delivery_label(%{status: "failed"}), do: "Failed"
  defp delivery_label(%{status: "queued"}), do: "Sending"
  defp delivery_label(_), do: "Cancelled"
end
