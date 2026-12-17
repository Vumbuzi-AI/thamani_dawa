defmodule ThamaniDawaWeb.PricingLive do
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.PageHTML

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawaWeb.Portals

  embed_templates "pricing_live/*"

  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Pricing")}
  end

  # The sidebar link says which shell it came from, so the page keeps it.
  def handle_params(params, _url, socket) do
    portal =
      case params["portal"] do
        "manufacturer" -> :manufacturer
        "distributor" -> :distributor
        _ -> resolve_portal(socket.assigns.current_scope)
      end

    {:noreply, assign(socket, portal: portal, current_path: current_path(portal))}
  end

  defp current_path(:organization), do: ~p"/account/pricing"
  defp current_path(portal), do: "/account/pricing?portal=#{portal}"

  # Without a hint, fall back to the same choice as Org settings.
  defp resolve_portal(scope) do
    cond do
      Scope.admin?(scope) and is_nil(scope.current_site_id) ->
        :organization

      Scope.manufacturer_access?(scope) and Portals.manufacturer_organization?(scope) ->
        :manufacturer

      true ->
        :distributor
    end
  end

  def render(%{portal: :organization} = assigns) do
    ~H"""
    <Layouts.org_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
    >
      <.content />
    </Layouts.org_shell>
    """
  end

  def render(%{portal: :manufacturer} = assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
    >
      <.content />
    </Layouts.manufacturer_shell>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
    >
      <.content />
    </Layouts.distributor_shell>
    """
  end
end
