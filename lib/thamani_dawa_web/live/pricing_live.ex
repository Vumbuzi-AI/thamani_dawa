defmodule ThamaniDawaWeb.PricingLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawaWeb.Portals

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Pricing", meta_robots: "noindex, nofollow")}
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={false} show_flash={false}>
      <.pricing_shell flash={@flash} current_scope={@current_scope} current_path="/pricing">
        <ThamaniDawaWeb.PageHTML.pricing />
      </.pricing_shell>
    </Layouts.app>
    """
  end

  defp pricing_shell(assigns) do
    shell =
      case Portals.default_path(assigns.current_scope) do
        "/platform" -> :platform_shell
        "/manufacturer" -> :manufacturer_shell
        "/distributor" -> :distributor_shell
        "/pharmacy" <> _ -> :pharmacy_shell
        "/lab" <> _ -> :lab_shell
        _ -> :org_shell
      end

    assigns =
      assigns
      |> assign(:table_search, false)
      |> assign(:back, nil)
      |> assign(:back_label, nil)
      |> assign(:crumb, "Pricing")
      |> assign(:crumb_parent, nil)
      |> assign(:search, [])
      |> assign(:tools, [])

    apply(Layouts, shell, [assigns])
  end
end
