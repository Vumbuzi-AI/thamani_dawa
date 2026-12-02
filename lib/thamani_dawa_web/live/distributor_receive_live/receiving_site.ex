defmodule ThamaniDawaWeb.DistributorReceiveLive.ReceivingSite do
  @moduledoc "The distribution site a distributor user is receiving into."

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site

  def fetch(%Scope{current_site_id: nil}), do: :error

  def fetch(%Scope{} = scope) do
    site = Sites.get_site!(scope.organization_id, scope.current_site_id)
    if Site.distribution?(site), do: {:ok, site}, else: :error
  rescue
    Ecto.NoResultsError -> :error
  end
end
