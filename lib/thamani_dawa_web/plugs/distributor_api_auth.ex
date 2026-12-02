defmodule ThamaniDawaWeb.Plugs.DistributorApiAuth do
  @moduledoc """
  Loads a distributor warehouse mobile user from `Authorization: Bearer`.
  """

  import Plug.Conn

  alias ThamaniDawa.Distributor.MobileAuth
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Sites.Site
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
      not match?(%Organization{}, organization) -> {:error, :account_inactive}
      not organization.is_active -> {:error, :account_inactive}
      not Organization.distributor?(organization) -> {:error, :account_inactive}
      not mobile_user.active -> {:error, :account_inactive}
      not distributor_site?(mobile_user.site) -> {:error, :account_inactive}
      true -> :ok
    end
  end

  defp distributor_site?(%Site{} = site),
    do: site.is_active and Site.distribution?(site)

  defp distributor_site?(_), do: true

  defp unauthorized(conn, code, message, status) do
    conn
    |> Response.error(status, code, message)
    |> halt()
  end
end