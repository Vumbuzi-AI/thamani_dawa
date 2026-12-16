defmodule ThamaniDawaWeb.PricingLive do
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.PageHTML

  embed_templates "pricing_live/*"

  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Pricing")}
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={false} show_flash={false}>
      <Layouts.org_shell
        flash={@flash}
        current_scope={@current_scope}
        current_path={~p"/account/pricing"}
      >
        <.content />
      </Layouts.org_shell>
    </Layouts.app>
    """
  end
end
