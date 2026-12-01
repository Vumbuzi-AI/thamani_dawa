defmodule ThamaniDawaWeb.Plugs.RequireCapability do
  @moduledoc false

  import Plug.Conn

  alias ThamaniDawa.Authorization
  alias ThamaniDawaWeb.Api.Response

  def init(capability) when is_atom(capability), do: capability

  def call(conn, capability) do
    if Authorization.can?(conn.assigns.current_scope, capability) do
      conn
    else
      conn
      |> Response.error(403, "forbidden", "You do not have permission for this action.")
      |> halt()
    end
  end
end
