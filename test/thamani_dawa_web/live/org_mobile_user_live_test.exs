defmodule ThamaniDawaWeb.OrgMobileUserLiveTest do
  use ExUnit.Case, async: true

  test "mobile-user management is available only through manufacturer and distributor portals" do
    routes = Phoenix.Router.routes(ThamaniDawaWeb.Router)
    paths = Enum.map(routes, & &1.path)

    for path <- ["/org/mobile-users", "/org/mobile-users/new", "/org/mobile-users/:id/edit"] do
      refute path in paths
    end

    for portal <- ["manufacturer", "distributor"],
        suffix <- ["", "/new", "/:id/edit"] do
      assert "/#{portal}/mobile-users#{suffix}" in paths
    end
  end
end
