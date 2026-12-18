defmodule ThamaniDawaWeb.ManufacturerNotificationLive.New do
  @moduledoc "Picks a ready-made email rule, or a blank one, and opens its setup."

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Notifications

  import ThamaniDawaWeb.NotificationLive.Helpers

  def mount(_params, session, socket) do
    portal = notification_portal(session)

    {:ok,
     socket
     |> assign(:notification_portal, portal)
     |> assign(:page_title, "New email rule")
     |> assign(:templates, Notifications.templates(portal))}
  end

  def handle_event("pick", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    result =
      if id == "blank",
        do:
          Notifications.create_draft(scope, %{
            trigger: Notifications.default_trigger(socket.assigns.notification_portal)
          }),
        else: Notifications.create_from_template(scope, id, socket.assigns.notification_portal)

    case result do
      {:ok, rule} ->
        step = if id == "blank", do: "when", else: "who"

        {:noreply,
         push_navigate(socket,
           to:
             notification_path(
               socket.assigns.notification_portal,
               "/#{rule.id}?#{URI.encode_query(params(id, step))}"
             )
         )}

      _ ->
        {:noreply, put_flash(socket, :error, "Couldn't start the rule. Try again.")}
    end
  end

  defp params("blank", step), do: [step: step]
  defp params(_template, step), do: [step: step, flow: "quick"]

  def render(assigns) do
    ~H"""
    <.notification_shell
      portal={@notification_portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={notification_path(@notification_portal)}
    >
      <.td_detail_page
        title="New email rule"
        subtitle="Start from a common rule below, or build your own from scratch."
        back={notification_path(@notification_portal)}
      >
        <:actions>
          <.td_button
            id="template-blank"
            variant="primary"
            label="Start from scratch"
            phx-click="pick"
            phx-value-id="blank"
          />
        </:actions>
        <:body>
          <div class="td-card td-notif-card">
            <.td_card_header
              title="Common rules"
              subtitle="We fill in the step, files and wording. You add who gets it."
            />
            <div class="td-notif-templates">
              <.td_option_card
                :for={t <- @templates}
                id={"template-#{t.id}"}
                title={t.title}
                body={t.body}
                phx-click="pick"
                phx-value-id={t.id}
              />
            </div>
          </div>
        </:body>
      </.td_detail_page>
    </.notification_shell>
    """
  end
end
