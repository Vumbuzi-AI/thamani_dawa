defmodule ThamaniDawa.Suppliers do
  @moduledoc """
  Suppliers that organizations receive stock from (§4.1). `batches.supplier_id`
  is nullable — a batch arriving via an inter-site transfer has no supplier of
  its own.
  """

  import Ecto.Query, warn: false
  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Gln
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Suppliers.Supplier

  @doc "Lists an organization's suppliers."
  def list_suppliers(organization_id) do
    Repo.all(from s in Supplier, where: s.organization_id == ^organization_id)
  end

  @doc "Lists an organization's active suppliers."
  def list_active_suppliers(organization_id) do
    Repo.all(
      from s in Supplier, where: s.organization_id == ^organization_id and s.is_active == true
    )
  end

  @doc "Lists an organization's suppliers with pagination."
  def list_suppliers_paginated(organization_id, page \\ 1) do
    from(s in Supplier, where: s.organization_id == ^organization_id)
    |> Repo.paginate(page: page)
  end

  @doc "Gets a single supplier scoped to an organization. Raises if not found."
  def get_supplier!(organization_id, id) do
    Repo.get_by!(Supplier, id: id, organization_id: organization_id)
  end

  @doc false
  def create_supplier(%Scope{} = scope, organization_id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_receive) do
      create_supplier(organization_id, attrs)
    end
  end

  @doc "Creates a supplier under the given organization."
  def create_supplier(organization_id, attrs) when is_integer(organization_id) do
    %Supplier{}
    |> Supplier.changeset(attrs)
    |> Ecto.Changeset.put_change(:organization_id, organization_id)
    |> Ecto.Changeset.put_change(:gln, Gln.generate!())
    |> Repo.audited_insert()
  end

  @doc "Updates a supplier."
  def update_supplier(%Supplier{} = supplier, attrs) do
    supplier
    |> Supplier.changeset(attrs)
    |> Repo.audited_update()
  end

  @doc "Updates an organization-scoped supplier."
  def update_supplier(organization_id, supplier_id, attrs) do
    organization_id
    |> get_supplier!(supplier_id)
    |> update_supplier(attrs)
  end

  @doc "Deletes an unused organization-scoped supplier."
  def delete_supplier(organization_id, supplier_id) do
    supplier = get_supplier!(organization_id, supplier_id)

    if Repo.exists?(from b in ThamaniDawa.Batches.Batch, where: b.supplier_id == ^supplier.id) do
      {:error, :in_use}
    else
      Repo.audited_delete(supplier)
    end
  end

  @doc "Returns a changeset for the given supplier."
  def change_supplier(supplier_or_changeset, attrs \\ %{}) do
    Supplier.changeset(supplier_or_changeset, attrs)
  end
end
