defmodule ThamaniDawaWeb.Api.V1.DistributorSessionController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Distributor.MobileAuth
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Api.V1.MobileSessionJson
  alias ThamaniDawaWeb.Plugs.{DistributorApiAuth, ManufacturerApiAuth}

  action_fallback FallbackController

  def login(conn, params) do
    with {:ok, device_id} <- ManufacturerApiAuth.device_id(conn) do
      meta = %{device_id: device_id, ip: ManufacturerApiAuth.client_ip(conn)}

      case MobileAuth.login(params["username"], params["pin"], meta) do
        {:ok, tokens} ->
          user = Repo.preload(tokens.mobile_user, [:organization, :site])

          case DistributorApiAuth.distributor_packer(user) do
            :ok ->
              json(conn, MobileSessionJson.session_body(%{tokens | mobile_user: user}))

            {:error, :account_inactive} ->
              MobileAuth.logout(tokens.access_token)
              {:error, :account_inactive}

            {:error, :wrong_mobile_module} ->
              MobileAuth.logout(tokens.access_token)

              Response.error(
                conn,
                403,
                "wrong_mobile_module",
                "This account belongs to the manufacturer app."
              )
          end

        {:error, :locked} ->
          {:error, {:account_locked, locked_until(params["username"])}}

        {:error, :inactive} ->
          {:error, :account_inactive}

        {:error, :invalid_credentials} ->
          Response.error(conn, 401, "invalid_credentials", "Invalid username or PIN.")

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def refresh(conn, params) do
    with {:ok, _device_id} <- ManufacturerApiAuth.device_id(conn) do
      case MobileAuth.refresh(params["refresh_token"]) do
        {:ok, tokens} ->
          user = Repo.preload(tokens.mobile_user, [:organization, :site])

          case DistributorApiAuth.distributor_packer(user) do
            :ok ->
              json(conn, MobileSessionJson.session_body(%{tokens | mobile_user: user}))

            {:error, :account_inactive} ->
              {:error, :account_inactive}

            {:error, :wrong_mobile_module} ->
              MobileAuth.logout(tokens.access_token)

              Response.error(
                conn,
                403,
                "wrong_mobile_module",
                "This account belongs to the manufacturer app."
              )
          end

        {:error, :inactive} ->
          {:error, :account_inactive}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def logout(conn, _params) do
    _ = conn |> ManufacturerApiAuth.bearer() |> MobileAuth.logout()
    send_resp(conn, 204, "")
  end

  def me(conn, _params) do
    user = Repo.preload(conn.assigns.current_mobile_user, [:organization, :site])
    Response.data(conn, MobileSessionJson.user_json(user))
  end

  defp locked_until(username) when is_binary(username) do
    case Repo.get_by(MobileUser, username: MobileUser.normalize_username(username)) do
      %MobileUser{locked_until: locked_until} -> locked_until
      _ -> nil
    end
  end

  defp locked_until(_username), do: nil
end
