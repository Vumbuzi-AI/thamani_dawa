defmodule ThamaniDawaWeb.Plugs.RequireAdminOrCapability do
  @moduledoc """
  The API twin of the router's `{:require_admin_or_capability, capability}`
  on_mount: organization admins always pass, and other staff pass when one
  of their organization roles grants `capability`. Used for the org pages
  the web opens to non-admins by role (team, stock-take approvals).
  """

  import Plug.Conn

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Authorization
  alias ThamaniDawaWeb.Api.Response

  def init(capability) when is_atom(capability), do: capability

  def call(conn, capability) do
    scope = conn.assigns.current_scope

    if Scope.admin?(scope) or Authorization.can?(scope, capability) do
      conn
    else
      conn
      |> Response.error(403, "forbidden", "You cannot open this part of the app.")
      |> halt()
    end
  end
end
