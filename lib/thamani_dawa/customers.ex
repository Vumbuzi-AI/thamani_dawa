defmodule ThamaniDawa.Customers do
  @moduledoc """
  Distributor customers — who a distributor sells to. Address book to track
  who you sell to without re-entering GLN details each time.

  Each customer belongs to one site. Passing a `site_id` narrows a lookup to
  that site plus customers with no site (saved before site scoping); `nil`,
  the org-wide view, spans every site.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Customers.Customer
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Repo

  def list_customers(organization_id, site_id \\ nil) do
    organization_id
    |> visible(site_id)
    |> order_by([c], c.name)
    |> preload(:site)
    |> Repo.all()
  end

  def get_customer!(organization_id, id, site_id \\ nil) do
    organization_id |> visible(site_id) |> Repo.get_by!(id: id)
  end

  @doc "The customer with this GLN, preferring the site's own over a shared one."
  def get_by_gln(organization_id, gln, site_id \\ nil)

  def get_by_gln(_organization_id, nil, _site_id), do: nil

  def get_by_gln(organization_id, gln, site_id) do
    organization_id
    |> visible(site_id)
    |> where([c], c.gln == ^gln)
    |> order_by([c], asc_nulls_last: c.site_id, asc: c.id)
    |> limit(1)
    |> Repo.one()
  end

  defp visible(organization_id, nil),
    do: from(c in Customer, where: c.organization_id == ^organization_id)

  defp visible(organization_id, site_id) do
    from c in Customer,
      where: c.organization_id == ^organization_id,
      where: c.site_id == ^site_id or is_nil(c.site_id)
  end

  def change_customer(%Customer{} = customer, attrs \\ %{}) do
    Customer.changeset(customer, attrs)
  end

  def create_customer(organization_id, attrs, site_id \\ nil) do
    %Customer{site_id: site_id}
    |> Customer.changeset(Map.put(attrs, "organization_id", organization_id))
    |> reject_shared_duplicate()
    |> Repo.insert()
  end

  # The unique indexes can't see that a customer with no site already covers
  # the site being added to.
  defp reject_shared_duplicate(changeset) do
    organization_id = Ecto.Changeset.get_field(changeset, :organization_id)
    site_id = Ecto.Changeset.get_field(changeset, :site_id)
    gln = Ecto.Changeset.get_field(changeset, :gln)

    if site_id && get_by_gln(organization_id, gln, site_id),
      do: Ecto.Changeset.add_error(changeset, :organization_id, "has already been taken"),
      else: changeset
  end

  def update_customer(%Customer{} = customer, attrs) do
    customer
    |> Customer.changeset(attrs)
    |> Repo.update()
  end

  def delete_customer(%Customer{} = customer), do: Repo.delete(customer)

  @doc "Creates a customer whose GLN was selected from the GS1 directory."
  def create_verified_customer(organization_id, user_id, attrs, party, site_id \\ nil) do
    attrs =
      attrs
      |> Map.put("organization_id", organization_id)
      |> Map.put("gln", party.gln)
      |> Map.put_new("name", party.company)
      |> Map.put_new("address", party.address)

    %Customer{site_id: site_id}
    |> Customer.changeset(attrs)
    |> Ecto.Changeset.change(
      verification_status: :verified,
      verified_at: DateTime.utc_now(:second),
      verified_by_id: user_id
    )
    |> reject_shared_duplicate()
    |> Repo.insert()
  end

  @doc "Updates a customer and its site, and records that its GLN was verified with GS1."
  def update_verified_customer(%Customer{} = customer, user_id, attrs, party, site_id) do
    attrs =
      attrs
      |> Map.put("gln", party.gln)
      |> Map.put_new("address", party.address)

    customer
    |> Customer.changeset(attrs)
    |> Ecto.Changeset.change(
      verification_status: :verified,
      verified_at: DateTime.utc_now(:second),
      verified_by_id: user_id,
      site_id: site_id
    )
    |> Repo.update()
  end

  @doc """
  Resolves a GLN to GS1 business details, for prefilling a customer's name
  and address before it's saved. Does not persist anything.
  """
  @spec lookup_gln(String.t()) :: {:ok, GlnLookup.resolved()} | {:error, :not_found}
  def lookup_gln(gln), do: GlnLookup.resolve_party(gln)
end
