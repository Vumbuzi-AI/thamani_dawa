defmodule ThamaniDawaWeb.SiteSwitchController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Accounts
  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawaWeb.Portals

  def update(conn, params) do
    scope = conn.assigns.current_scope
    return_to = safe_return_to(params["return_to"])

    if scope && scope.user do
      site_id = to_site_id(params["site_id"])

      case Accounts.select_current_site(scope, site_id) do
        {:ok, user} ->
          # The portal is inherited from the site just picked: a distributor
          # site lands in distribution operations, a pharmacy site in the
          # pharmacy, a lab-only site in the lab, an org-wide admin in the
          # organization dashboard — never the page they happened to be on.
          conn
          |> put_session("active_site_id", site_id)
          |> redirect(
            to:
              Portals.default_path(Scope.for_user(user)) <>
                "?" <> URI.encode_query(%{"site_id" => site_id || ""})
          )

        {:error, :not_assigned} ->
          conn
          |> put_flash(:error, "You're not assigned to that site.")
          |> redirect(to: return_to)
      end
    else
      redirect(conn, to: ~p"/login")
    end
  end

  defp to_site_id(nil), do: nil
  defp to_site_id(""), do: nil

  defp to_site_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> id
      _ -> :invalid
    end
  end

  defp to_site_id(_), do: :invalid

  defp safe_return_to("/" <> _ = path), do: path
  defp safe_return_to(_), do: ~p"/"
end
