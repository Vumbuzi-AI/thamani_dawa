defmodule ThamaniDawaWeb.ManufacturerNotificationLive.New do
  @moduledoc "Picks a ready-made email rule, or a blank one, and opens its setup."

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Notifications

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "New email rule")
     |> assign(:templates, Notifications.templates())}
  end

  def handle_event("pick", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    result =
      if id == "blank",
        do: Notifications.create_draft(scope, %{trigger: "serials_created"}),
        else: Notifications.create_from_template(scope, id)

    case result do
      {:ok, rule} ->
        step = if id == "blank", do: "when", else: "who"

        {:noreply,
         push_navigate(socket, to: ~p"/manufacturer/notifications/#{rule.id}?#{params(id, step)}")}

      _ ->
        {:noreply, put_flash(socket, :error, "Couldn't start the rule. Try again.")}
    end
  end

  defp params("blank", step), do: [step: step]
  defp params(_template, step), do: [step: step, flow: "quick"]

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/notifications"}
    >
      <.td_detail_page
        title="New email rule"
        subtitle="Start from a common rule below, or build your own from scratch."
        back={~p"/manufacturer/notifications"}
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
    </Layouts.manufacturer_shell>
    """
  end
end
