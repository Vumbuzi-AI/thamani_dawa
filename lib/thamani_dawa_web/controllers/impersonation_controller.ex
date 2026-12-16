defmodule ThamaniDawaWeb.ImpersonationController do
  @moduledoc """
  "Log in as" for platform operators: `create` signs the operator in as
  another user, `delete` returns them to their own account.
  """
  use ThamaniDawaWeb, :controller

  require Logger

  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.{Portals, UserAuth}

  def create(conn, %{"id" => id}) do
    operator = conn.assigns.current_scope.user

    case Repo.get(User, id) do
      %User{id: same} when same == operator.id ->
        back(conn, "You are already signed in as yourself.")

      %User{is_active: false} ->
        back(conn, "That account is deactivated, so you can't log in as it.")

      %User{roles: roles} = target ->
        if :superadmin in roles do
          back(conn, "You can't log in as a platform superadmin.")
        else
          Logger.info("[impersonation] user=#{operator.id} started as user=#{target.id}")

          conn
          |> UserAuth.impersonate_user(target)
          |> put_flash(
            :info,
            "You are now viewing Thamani Dawa as #{target.name || target.email}."
          )
          |> redirect(to: landing_path(target))
        end

      nil ->
        back(conn, "That user no longer exists.")
    end
  end

  def delete(conn, _params) do
    if UserAuth.impersonating?(conn) do
      case UserAuth.stop_impersonating(conn) do
        {:ok, conn} ->
          conn
          |> put_flash(:info, "Welcome back to your own account.")
          |> redirect(to: ~p"/admin/users")

        {:error, conn} ->
          conn
          |> put_flash(:info, "Your own session had expired. Log in again.")
          |> redirect(to: ~p"/login")
      end
    else
      redirect(conn, to: ~p"/")
    end
  end

  defp landing_path(target) do
    target
    |> Repo.preload(:sites)
    |> ThamaniDawa.Authorization.scope_for_user()
    |> Portals.default_path()
  end

  defp back(conn, message) do
    conn
    |> put_flash(:error, message)
    |> redirect(to: ~p"/admin/users")
  end
end
