defmodule ThamaniDawa.Manufacturing.PalletSite do
  @moduledoc """
  Resolves the manufacturing site a pallet is built at. Records are reloaded
  so a stale session cannot keep building at a site it has left.
  """

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  @doc "The signed-in user's current pallet-building site, or nil."
  def current(%Scope{organization_id: organization_id, user: user}) do
    case resolve(organization_id, {:user, user}) do
      {:ok, site} -> site
      {:error, _reason} -> nil
    end
  end

  def resolve(organization_id, {:user, %User{id: id}}) do
    case Repo.get_by(User, id: id, organization_id: organization_id) do
      %User{current_site_id: site_id} = user when not is_nil(site_id) ->
        user = Repo.preload(user, :sites)

        organization_id
        |> usable_site(site_id)
        |> authorize_assignment(user)

      _no_current_site ->
        error()
    end
  end

  def resolve(organization_id, {:mobile_user, %MobileUser{id: id}}) do
    case Repo.get_by(MobileUser, id: id, organization_id: organization_id) do
      %MobileUser{site_id: site_id} when not is_nil(site_id) ->
        usable_site(organization_id, site_id)

      _no_site ->
        error()
    end
  end

  defp usable_site(organization_id, site_id) do
    with %Site{is_active: true, gln: gln} = site <-
           Repo.get_by(Site, id: site_id, organization_id: organization_id),
         true <- Site.manufacturer?(site),
         true <- is_binary(gln) and String.trim(gln) != "" do
      {:ok, %{site | gln: String.trim(gln)}}
    else
      _unusable -> error()
    end
  end

  defp authorize_assignment({:ok, site}, user) do
    if Scope.admin?(Scope.for_user(user)) or Enum.any?(user.sites, &(&1.id == site.id)),
      do: {:ok, site},
      else: error()
  end

  defp authorize_assignment(result, _user), do: result

  defp error, do: {:error, :manufacturing_site_required}
end
