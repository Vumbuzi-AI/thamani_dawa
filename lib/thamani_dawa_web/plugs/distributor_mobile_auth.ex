defmodule ThamaniDawaWeb.Plugs.DistributorMobileAuth do
  @moduledoc """
  Loads `conn.assigns.mobile_user` from `Authorization: Bearer` for the
  distributor packing app. These tokens come from username + PIN sign-in
  (`ThamaniDawa.Distributor.MobileAuth`), not from `/api/v1/login`, so the
  two token kinds never open each other's routes.

  No audit actor is set: audit rows reference `users`, and a mobile user is
  not one. Shipment events already record the mobile user.

  `MobileAuth` accepts mobile users from distributor and manufacturer
  organizations; this plug only lets in those whose organization still
  operates as a distributor (`distributor_packer?/1`). Manufacturer packers
  use `/api/v1/manufacturer`.
  """

  import Plug.Conn

  alias ThamaniDawa.Distributor.MobileAuth
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Plugs.ApiAuth

  def init(opts), do: opts

  def call(conn, _opts) do
    case MobileAuth.authenticate(ApiAuth.bearer(conn)) do
      {:ok, mobile_user} ->
        if distributor_packer?(mobile_user) do
          assign(conn, :mobile_user, mobile_user)
        else
          conn
          |> Response.error(403, "account_inactive", "This account is disabled.")
          |> halt()
        end

      {:error, _reason} ->
        conn
        |> Response.error(401, "unauthorized", "Sign in again.")
        |> halt()
    end
  end

  @doc "Whether this mobile user's organization operates as a distributor."
  def distributor_packer?(%MobileUser{} = mobile_user) do
    %MobileUser{organization: organization} = Repo.preload(mobile_user, :organization)
    match?(%Organization{}, organization) and Organization.distributor?(organization)
  end

  def distributor_packer?(_mobile_user), do: false
end
