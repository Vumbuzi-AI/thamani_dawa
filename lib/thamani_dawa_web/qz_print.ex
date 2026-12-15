defmodule ThamaniDawaWeb.QzPrint do
  @moduledoc """
  LiveView handlers that serve the QZ Tray certificate and signatures to the
  `QzLabelPrint` hook, so the private key never leaves the server.
  """

  import Phoenix.LiveView

  alias ThamaniDawa.QzSigning

  def on_mount(:default, _params, _session, socket) do
    {:cont, attach_hook(socket, :qz_print, :handle_event, &handle_event/3)}
  end

  defp handle_event("qz_certificate", _params, socket) do
    case QzSigning.certificate() do
      {:ok, pem} -> {:halt, %{certificate: pem}, socket}
      {:error, _} -> {:halt, %{error: "not_configured"}, socket}
    end
  end

  defp handle_event("qz_sign", %{"request" => request}, socket) when is_binary(request) do
    case QzSigning.sign(request) do
      {:ok, signature} -> {:halt, %{signature: signature}, socket}
      {:error, _} -> {:halt, %{error: "not_configured"}, socket}
    end
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}
end
