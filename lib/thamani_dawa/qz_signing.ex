defmodule ThamaniDawa.QzSigning do
  @moduledoc """
  Signs QZ Tray requests with a self-signed certificate so that label
  printers on each station print silently once the certificate is trusted.
  """

  def certificate do
    with {:ok, path} <- fetch_path(:certificate_path),
         {:ok, pem} <- File.read(path) do
      {:ok, pem}
    else
      _ -> {:error, :not_configured}
    end
  end

  def sign(request) when is_binary(request) do
    with {:ok, path} <- fetch_path(:private_key_path),
         {:ok, pem} <- File.read(path),
         [entry | _] <- :public_key.pem_decode(pem) do
      key = :public_key.pem_entry_decode(entry)
      {:ok, request |> :public_key.sign(:sha512, key) |> Base.encode64()}
    else
      _ -> {:error, :not_configured}
    end
  end

  defp fetch_path(key) do
    case Application.get_env(:thamani_dawa, __MODULE__, [])[key] do
      path when is_binary(path) and path != "" -> {:ok, path}
      _ -> :error
    end
  end
end
