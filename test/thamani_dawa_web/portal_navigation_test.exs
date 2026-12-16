defmodule ThamaniDawaWeb.PortalNavigationTest do
  use ExUnit.Case, async: true

  alias ThamaniDawa.Accounts.{Scope, User}
  alias ThamaniDawaWeb.{Portals, Router, UserAuth}

  @pages [
    {:manufacturer, "/manufacturer", :mfg_view},
    {:manufacturer, "/manufacturer/shipments", :mfg_view},
    {:manufacturer, "/manufacturer/settings", :integrations_manage},
    {:manufacturer, "/manufacturer/mobile-users", :org_team_manage},
    {:manufacturer, "/manufacturer/epcis", :integrations_view},
    {:distributor, "/distributor", :dist_view},
    {:distributor, "/distributor/shipments", :dist_view},
    {:distributor, "/distributor/settings", :integrations_manage},
    {:distributor, "/distributor/mobile-users", :org_team_manage},
    {:distributor, "/distributor/orders/import", :dist_shipment_prepare},
    {:distributor, "/distributor/data-upload", :integrations_manage},
    {:distributor, "/distributor/data-upload/ssccs/new", :integrations_manage},
    {:distributor, "/distributor/data-upload/pallets/1", :integrations_manage},
    {:distributor, "/distributor/data-upload/shippers/1", :integrations_manage},
    {:distributor, "/distributor/epcis", :integrations_view}
  ]

  test "portal pages can navigate without crossing a LiveView session boundary" do
    for {portal, path, _capability} <- @pages do
      expected =
        if path in ["/manufacturer/settings", "/distributor/settings", "/distributor/epcis"],
          do: portal,
          else: :operations

      assert %{phoenix_live_view: {_, _, _, %{name: ^expected}}} = route(path)
    end
  end

  test "team and organization navigation share the operations session" do
    for path <- [
          "/org/team",
          "/org/team/new",
          "/org/team/1/edit",
          "/org/sites",
          "/org/products",
          "/manufacturer",
          "/distributor"
        ] do
      assert %{phoenix_live_view: {_, _, _, %{name: :operations}}} = route(path)
    end
  end

  test "page mounts and shell navigation enforce the same capability" do
    for {portal, path, capability} <- @pages do
      %{phoenix_live_view: {view, action, _, _}} = route(path)
      scope = scope([capability])
      socket = socket(view, action, scope)

      assert {:cont, allowed} =
               UserAuth.on_mount({:require_portal_page, portal}, %{}, %{}, socket)

      assert allowed.assigns.required_cap == capability
      assert Portals.path_accessible?(scope, path)

      denied_scope = scope([])

      assert {:halt, denied} =
               UserAuth.on_mount(
                 {:require_portal_page, portal},
                 %{},
                 %{},
                 socket(view, action, denied_scope)
               )

      assert denied.redirected
      refute Portals.path_accessible?(denied_scope, path)
    end
  end

  test "operations access does not grant settings, team or integration access" do
    scope = scope([:mfg_view, :dist_view])

    for {_portal, path, capability} <- @pages,
        capability not in [:mfg_view, :dist_view] do
      refute Portals.path_accessible?(scope, path), path
    end
  end

  test "shared-session team guard allows viewing but denies editing without management access" do
    scope = scope([:org_team_view])
    scope = %{scope | user: %{scope.user | confirmed_at: DateTime.utc_now(), roles: []}}
    view = ThamaniDawaWeb.TeamLive.Index
    assert {:cont, _} = Router.on_mount(:operations_access, %{}, %{}, socket(view, :index, scope))

    assert {:halt, denied} =
             Router.on_mount(:operations_access, %{}, %{}, socket(view, :new, scope))

    assert denied.redirected
  end

  defp route(path), do: Phoenix.Router.route_info(Router, "GET", path, "localhost")

  defp scope(capabilities) do
    %Scope{
      user: %User{is_active: true, roles: [:manufacturer, :distributor]},
      capabilities: MapSet.new(capabilities)
    }
  end

  defp socket(view, action, scope) do
    %Phoenix.LiveView.Socket{
      router: Router,
      private: %{live_temp: %{}, lifecycle: %Phoenix.LiveView.Lifecycle{}},
      view: view,
      assigns: %{__changed__: %{}, flash: %{}, current_scope: scope, live_action: action}
    }
  end
end
