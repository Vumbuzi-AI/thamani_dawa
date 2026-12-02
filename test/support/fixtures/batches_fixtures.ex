defmodule ThamaniDawa.BatchesFixtures do
  @moduledoc """
  Test helpers for creating entities via `ThamaniDawa.Batches`.
  """

  alias ThamaniDawa.AccountsFixtures
  alias ThamaniDawa.Batches
  alias ThamaniDawa.OrganizationsFixtures
  alias ThamaniDawa.ProductsFixtures
  alias ThamaniDawa.Repo
  alias ThamaniDawa.SitesFixtures

  def valid_batch_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      gtin: unique_gtin(),
      batch_no: "BATCH-#{rem(System.unique_integer([:positive]), 1_000_000_000)}",
      expiry_date: ~D[2027-01-01],
      quantity: 100
    })
  end

  @doc "Generates a fresh, GS1-checksum-valid GTIN-14 for test fixtures."
  def unique_gtin do
    base =
      [:positive]
      |> System.unique_integer()
      |> Integer.to_string()
      |> String.pad_leading(13, "0")

    {:ok, gtin} = ThamaniDawa.Gtin.generate(base)
    gtin
  end

  @doc """
  Creates a fully received (active) batch. Unless given, `organization_id`
  gets a fresh organization, and `product_id`/`site_id` get fresh records
  under that organization.

  Pass `pending: true` to skip the receive step and leave the batch
  awaiting receipt at the site.
  """
  def batch_fixture(attrs \\ %{}) do
    {pending, attrs} = Map.pop(attrs, :pending, false)

    # Batches can only be received with a future expiry date, but tests also
    # need already-expired lots (e.g. for disposal flows). Receive the batch
    # with a valid date, then backdate it directly so the validation stays
    # intact while the fixture can still represent legacy on-hand stock.
    {requested_expiry, attrs} = Map.pop(attrs, :expiry_date)

    past_expiry? =
      is_struct(requested_expiry, Date) and
        Date.compare(requested_expiry, ThamaniDawa.BusinessDate.today()) != :gt

    attrs =
      if past_expiry? do
        Map.put(attrs, :expiry_date, Date.add(ThamaniDawa.BusinessDate.today(), 1))
      else
        if requested_expiry, do: Map.put(attrs, :expiry_date, requested_expiry), else: attrs
      end

    {organization_id, attrs} =
      Map.pop_lazy(attrs, :organization_id, fn ->
        OrganizationsFixtures.organization_fixture().id
      end)

    {product_id, attrs} =
      Map.pop_lazy(attrs, :product_id, fn ->
        ProductsFixtures.product_fixture(%{organization_id: organization_id}).id
      end)

    {site_id, attrs} =
      Map.pop_lazy(attrs, :site_id, fn ->
        SitesFixtures.site_fixture(%{organization_id: organization_id}).id
      end)

    attrs = Map.merge(attrs, %{product_id: product_id, site_id: site_id})

    {:ok, batch} =
      attrs
      |> valid_batch_attributes()
      |> then(&Batches.create_batch(organization_id, &1))

    batch =
      if pending do
        batch
      else
        receiver = AccountsFixtures.user_fixture(%{organization_id: organization_id})
        {:ok, received_batch} = Batches.receive_batch(batch, receiver.id)
        received_batch
      end

    if past_expiry? do
      batch
      |> Ecto.Changeset.change(expiry_date: requested_expiry)
      |> Repo.update!()
    else
      batch
    end
  end

  @doc """
  Creates an org-level batch — received by the organization but not yet
  dispatched to any site. Unless given, `organization_id` gets a fresh
  organization, and `product_id` gets a fresh record under that organization.
  """
  def org_batch_fixture(attrs \\ %{}) do
    {organization_id, attrs} =
      Map.pop_lazy(attrs, :organization_id, fn ->
        OrganizationsFixtures.organization_fixture().id
      end)

    {product_id, attrs} =
      Map.pop_lazy(attrs, :product_id, fn ->
        ProductsFixtures.product_fixture(%{organization_id: organization_id}).id
      end)

    attrs = Map.merge(attrs, %{product_id: product_id})

    {:ok, batch} =
      attrs
      |> valid_batch_attributes()
      |> then(&Batches.receive_into_org_stock(organization_id, &1))

    batch
  end
end
