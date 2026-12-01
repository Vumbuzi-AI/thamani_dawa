defmodule ThamaniDawaWeb.Plugs.RequirePackerCapability do
  @moduledoc false

  import Plug.Conn

  alias ThamaniDawa.Authorization
  alias ThamaniDawaWeb.Api.Response

  def init(opts), do: opts

  def call(conn, capabilities_by_action) when is_map(capabilities_by_action) do
    action = conn.private[:phoenix_action]

    case Map.fetch(capabilities_by_action, action) do
      :error ->
        conn
        |> Response.error(403, "forbidden", "You do not have permission for this action.")
        |> halt()

      {:ok, capability} ->
        allowed? =
          case conn.assigns[:current_mobile_user] do
            nil -> Authorization.can?(conn.assigns[:current_scope], capability)
            packer -> Authorization.can_packer?(packer, capability)
          end

        if allowed? do
          conn
        else
          conn
          |> Response.error(403, "forbidden", "You do not have permission for this action.")
          |> halt()
        end
    end
  end
end
