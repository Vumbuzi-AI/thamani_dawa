defmodule ThamaniDawaWeb.Api.V1.TeamController do
  @moduledoc """
  The web's team page. Like the web, admins always get in; other staff
  need `org_team_view` to list the team and `org_roles_manage` to invite,
  edit or see the organization's roles. `org_role_ids` assigns roles
  through `Authorization.assign_roles/3`, with its delegation checks.
  """

  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Params
  alias ThamaniDawaWeb.Api.Response
  alias ThamaniDawaWeb.Api.Serializer
  alias ThamaniDawaWeb.Api.V1.Helpers
  alias ThamaniDawaWeb.Endpoint
  alias ThamaniDawaWeb.Plugs.RequireAdminOrCapability
  alias ThamaniDawaWeb.Plugs.RequireIdempotency

  import Helpers

  action_fallback FallbackController

  plug RequireAdminOrCapability, :org_team_view when action in [:index]
  plug RequireAdminOrCapability, :org_roles_manage when action in [:create, :update, :roles]
  plug RequireIdempotency when action in [:create, :update]

  def index(conn, params) do
    {page, per_page} = Params.page(params)
    users = Accounts.list_users(org_id(conn))
    {entries, meta} = Params.slice(users, page, per_page)

    Response.page(
      conn,
      Enum.map(entries, fn user ->
        user = Repo.preload(user, [:organization, :current_site, :sites])
        member(user)
      end),
      meta
    )
  end

  # The roles the team form offers, with their capabilities and member counts.
  def roles(conn, _params) do
    roles = Authorization.list_roles(org_id(conn))
    Response.data(conn, Enum.map(roles, &Serializer.org_role/1))
  end

  def create(conn, params) do
    idempotent(conn, fn ->
      case Accounts.invite_user(org_id(conn), actor_id(conn), Params.drop_tenant(params)) do
        {:ok, user, token} ->
          org = scope(conn).user.organization

          _ =
            Accounts.deliver_user_invite(
              user,
              org.name,
              scope(conn).user.name,
              token,
              &invite_url/1
            )

          # As on the web, the invite stands even if the roles are refused.
          with {:ok, _user} <- assign_org_roles(conn, user, params) do
            user = Repo.preload(user, [:organization, :current_site, :sites])
            {:ok, 201, %{data: member(user)}}
          end

        {:error, reason} ->
          {:error, reason}
      end
    end)
  end

  def update(conn, %{"id" => id} = params) do
    idempotent(conn, fn ->
      with {:ok, id} <- parse_id(id) do
        update_member(conn, id, params)
      end
    end)
  end

  defp update_member(conn, id, params) do
    result = change_member(conn, id, params)

    with {:ok, user} <- result,
         {:ok, _user} <- assign_org_roles(conn, user, params) do
      user = Repo.preload(user, [:organization, :current_site, :sites], force: true)
      {:ok, 200, %{data: member(user)}}
    end
  end

  # The web's team form always sends its role picker; over the API a request
  # without `org_role_ids` leaves the user's roles alone.
  defp assign_org_roles(_conn, user, params) when not is_map_key(params, "org_role_ids"),
    do: {:ok, user}

  defp assign_org_roles(conn, user, params) do
    case org_role_ids(params) do
      {:ok, ids} -> Authorization.assign_roles(scope(conn), user, ids)
      :error -> {:error, :invalid_role}
    end
  end

  defp org_role_ids(params) do
    params
    |> Map.get("org_role_ids", [])
    |> List.wrap()
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.reduce_while({:ok, []}, fn raw, {:ok, ids} ->
      case Params.integer(raw) do
        {:ok, id} -> {:cont, {:ok, [id | ids]}}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, ids} -> {:ok, Enum.reverse(ids)}
      :error -> :error
    end
  end

  defp member(user) do
    user
    |> Serializer.user()
    |> Map.put(:org_role_ids, Authorization.assigned_role_ids(user))
  end

  defp change_member(conn, id, params) do
    cond do
      roles_only?(params) ->
        fetch(fn -> Accounts.get_user!(org_id(conn), id) end)

      Map.has_key?(params, "is_active") ->
        active? = params["is_active"] in [true, "true"]
        Accounts.set_user_active(org_id(conn), actor_id(conn), id, active?)

      true ->
        Accounts.update_user(org_id(conn), id, Params.drop_tenant(params))
    end
  end

  # `update_user/3` replaces the whole edit form (sites included), so a
  # request that only sets `org_role_ids` skips it.
  defp roles_only?(params) do
    params |> Params.drop_tenant() |> Map.drop(["id", "org_role_ids"]) |> map_size() == 0 and
      Map.has_key?(params, "org_role_ids")
  end

  defp invite_url(token), do: Endpoint.url() <> "/invites/" <> token
end
