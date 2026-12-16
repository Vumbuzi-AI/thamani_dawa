defmodule ThamaniDawaWeb.NotificationLive.Helpers do
  use Phoenix.Component

  alias ThamaniDawaWeb.Layouts

  def notification_portal(session),
    do: if(session["notification_portal"] == "distributor", do: :distributor, else: :manufacturer)

  def notification_path(portal, suffix \\ ""), do: "/#{portal}/email-rules#{suffix}"

  attr :portal, :atom, required: true
  attr :flash, :map, required: true
  attr :current_scope, :any, required: true
  attr :current_path, :string, required: true
  slot :inner_block, required: true

  def notification_shell(assigns) do
    ~H"""
    <%= if @portal == :distributor do %>
      <Layouts.distributor_shell
        flash={@flash}
        current_scope={@current_scope}
        current_path={@current_path}
      >
        {render_slot(@inner_block)}
      </Layouts.distributor_shell>
    <% else %>
      <Layouts.manufacturer_shell
        flash={@flash}
        current_scope={@current_scope}
        current_path={@current_path}
      >
        {render_slot(@inner_block)}
      </Layouts.manufacturer_shell>
    <% end %>
    """
  end
end
