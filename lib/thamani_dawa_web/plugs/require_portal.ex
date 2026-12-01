defmodule ThamaniDawaWeb.Plugs.RequirePortal do
  @moduledoc false

  import Plug.Conn

  alias ThamaniDawa.Authorization
  alias ThamaniDawaWeb.Api.Access
  alias ThamaniDawaWeb.Api.Response

  def init(portal) when portal in [:org, :manufacturer, :distributor, :pharmacy, :lab],
    do: {portal, nil}

  def init({portal, capability})
      when portal in [:org, :manufacturer, :distributor, :pharmacy, :lab] and
             (is_atom(capability) or is_nil(capability)),
      do: {portal, capability}

  def call(conn, {portal, capability}) do
    scope = conn.assigns.current_scope

    if Access.portal?(scope, portal) and
         (is_nil(capability) or Authorization.can?(scope, capability)) do
      conn
    else
      conn
      |> Response.error(403, "forbidden", "You cannot open this part of the app.")
      |> halt()
    end
  end
end
