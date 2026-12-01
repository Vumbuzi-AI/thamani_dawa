defmodule ThamaniDawaWeb.LiveAuthorization do
  @moduledoc "Helpers for checking capabilities inside LiveView event handlers."

  import Phoenix.LiveView

  alias ThamaniDawa.Authorization

  def can?(socket, capability) do
    Authorization.can?(socket.assigns[:current_scope], capability)
  end

  def authorize(socket, capability) do
    if can?(socket, capability), do: :ok, else: {:error, :forbidden}
  end

  def deny(socket) do
    {:noreply, put_flash(socket, :error, "You do not have permission for that action.")}
  end
end
