defmodule ThamaniDawa.Customers do
  @moduledoc """
  Distributor customers — who a distributor sells to. Address book to track
  who you sell to without re-entering GLN details each time.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Customers.Customer
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Repo

  def list_customers(organization_id) do
    Repo.all(from c in Customer, where: c.organization_id == ^organization_id, order_by: c.name)
  end

  def get_customer!(organization_id, id) do
    Repo.get_by!(Customer, organization_id: organization_id, id: id)
  end

  def get_by_gln(organization_id, gln) do
    Repo.get_by(Customer, organization_id: organization_id, gln: gln)
  end

  def change_customer(%Customer{} = customer, attrs \\ %{}) do
    Customer.changeset(customer, attrs)
  end

  def create_customer(organization_id, attrs) do
    %Customer{}
    |> Customer.changeset(Map.put(attrs, "organization_id", organization_id))
    |> Repo.insert()
  end

  def update_customer(%Customer{} = customer, attrs) do
    customer
    |> Customer.changeset(attrs)
    |> Repo.update()
  end

  def delete_customer(%Customer{} = customer), do: Repo.delete(customer)

  @doc "Creates a customer whose GLN was selected from the GS1 directory."
  def create_verified_customer(organization_id, user_id, attrs, party) do
    attrs =
      attrs
      |> Map.put("organization_id", organization_id)
      |> Map.put("gln", party.gln)
      |> Map.put_new("name", party.company)
      |> Map.put_new("address", party.address)

    %Customer{}
    |> Customer.changeset(attrs)
    |> Ecto.Changeset.change(
      verification_status: :verified,
      verified_at: DateTime.utc_now(:second),
      verified_by_id: user_id
    )
    |> Repo.insert()
  end

  @doc "Updates a customer and records that its GLN was verified with GS1."
  def update_verified_customer(%Customer{} = customer, user_id, attrs, party) do
    attrs =
      attrs
      |> Map.put("gln", party.gln)
      |> Map.put_new("address", party.address)

    customer
    |> Customer.changeset(attrs)
    |> Ecto.Changeset.change(
      verification_status: :verified,
      verified_at: DateTime.utc_now(:second),
      verified_by_id: user_id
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
