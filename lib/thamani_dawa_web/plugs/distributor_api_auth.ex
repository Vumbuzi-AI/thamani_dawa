defmodule ThamaniDawaWeb.Plugs.DistributorApiAuth do
  @moduledoc """
  Loads a distributor warehouse mobile user from `Authorization: Bearer`.
  """

  import Plug.Conn

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor.MobileAuth
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Plugs.ManufacturerApiAuth

  def init(opts), do: opts

  def call(conn, _opts) do
    with {:ok, _device_id} <- ManufacturerApiAuth.device_id(conn),
         token when is_binary(token) <- ManufacturerApiAuth.bearer(conn),
         {:ok, mobile_user} <- MobileAuth.authenticate(token),
         :ok <- distributor_packer(mobile_user) do
      assign(conn, :current_mobile_user, mobile_user)
    else
      {:error, :wrong_mobile_module} ->
        unauthorized(
          conn,
          "wrong_mobile_module",
          "This account belongs to the manufacturer app.",
          403
        )

      {:error, :account_inactive} ->
        unauthorized(conn, "account_inactive", "This account is disabled.", 403)

      {:error, :device_required} ->
        unauthorized(conn, "bad_request", "Missing X-Device-Id.", 400)

      _ ->
        unauthorized(conn, "unauthorized", "Sign in again.", 401)
    end
  end

  def distributor_packer(%MobileUser{} = mobile_user) do
    organization = mobile_user.organization || %{}

    cond do
      not match?(%Organization{}, organization) ->
        {:error, :account_inactive}

      not organization.is_active ->
        {:error, :account_inactive}

      not Catalog.mobile_user_matches_module?(mobile_user.capabilities || [], :distributor) ->
        {:error, :wrong_mobile_module}

      not Organization.distributor?(organization) ->
        {:error, :account_inactive}

      not mobile_user.active ->
        {:error, :account_inactive}

      true ->
        :ok
    end
  end

  defp unauthorized(conn, code, message, status) do
    conn
    |> Response.error(status, code, message)
    |> halt()
  end
end
