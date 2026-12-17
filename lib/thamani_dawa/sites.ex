defmodule ThamaniDawa.Sites do
  @moduledoc """
  Pharmacy/lab branches and warehouses. Every organization gets one default
  site created in the same transaction as its signup — see
  `ThamaniDawa.Organizations.signup/2` — and only gains the
  requisition/transfer layer once it has more than one (§5 of project.md).
  """

  import Ecto.Query, warn: false
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  @doc "Lists an organization's sites."
  def list_sites(organization_id) do
    Repo.all(
      from s in Site,
        where: s.organization_id == ^organization_id,
        preload: :contract_manufacturer
    )
  end

  @doc "Lists an organization's sites with pagination."
  def list_sites_paginated(organization_id, page \\ 1) do
    from(s in Site, where: s.organization_id == ^organization_id)
    |> Repo.paginate(page: page)
  end

  @doc "Gets a single site scoped to an organization. Raises if not found."
  def get_site!(organization_id, id) do
    Repo.get_by!(Site, id: id, organization_id: organization_id)
  end

  @doc "The name of the site with `gln`, or nil."
  def name_for_gln(gln) when is_binary(gln) and gln != "" do
    from(s in Site, where: s.gln == ^gln, select: s.name, limit: 1) |> Repo.one()
  end

  def name_for_gln(_gln), do: nil

  @doc """
  Whether `gln` is already in use by an existing site. Lets the signup
  wizard flag this as soon as the GLN itself is verified against the GS1
  registry, instead of only discovering the `unique_constraint(:gln)`
  conflict after the user has filled out every remaining step.
  """
  @spec gln_taken?(String.t()) :: boolean()
  def gln_taken?(gln) when is_binary(gln) and gln != "" do
    Repo.exists?(from(s in Site, where: s.gln == ^gln and is_nil(s.contract_manufacturer_id)))
  end

  def gln_taken?(_gln), do: false

  @doc """
  Whether `gln` is unavailable for a new site in `organization_id`.

  An own site needs a GLN no other organization owns. A contract
  manufacturer's plant may serve several brand owners, so it is only
  taken when this organization already has a site with that GLN.
  """
  def gln_taken?(gln, organization_id, contract?)

  def gln_taken?(gln, organization_id, contract?) when is_binary(gln) and gln != "" do
    in_org? =
      Repo.exists?(
        from(s in Site, where: s.gln == ^gln and s.organization_id == ^organization_id)
      )

    in_org? or (not contract? and gln_taken?(gln))
  end

  def gln_taken?(_gln, _organization_id, _contract?), do: false

  @doc """
  Resolves a scanned GLN (GS1 AI `414`) to a site under the given
  organization (§9 "GLN site lookup"). Returns `{:error, :not_found}` when
  no site with that GLN exists in this organization.
  """
  def get_site_by_gln(organization_id, gln) do
    case Repo.get_by(Site, organization_id: organization_id, gln: gln) do
      nil -> {:error, :not_found}
      site -> {:ok, site}
    end
  end

  @doc """
  Whether an organization has more than one site — the §5 gate for showing
  the optional requisition/transfer layer at all.
  """
  def multi_site?(organization_id) do
    Repo.aggregate(from(s in Site, where: s.organization_id == ^organization_id), :count) > 1
  end

  @doc "Whether an organization has at least one site capable of lab work."
  def lab_enabled?(organization_id) do
    Repo.exists?(
      from s in Site,
        where: s.organization_id == ^organization_id,
        where: fragment("? @> ?", s.activities, ^["laboratory"])
    )
  end

  @doc """
  Convenience constructor for a basic pharmacy site, with placeholder PPB
  fields auto-filled since `Site.default_changeset/2` requires them for a
  pharmacy activity. The real signup flow (`Organizations.signup/3`) never
  calls this arity — it always supplies real, user-entered PPB details via
  the map-attrs clause below — so this exists for tests/fixtures that just
  need *a* working site and don't care about PPB verification specifically.
  """
  def create_default_site(organization_id, name)
      when is_integer(organization_id) and is_binary(name) do
    create_default_site(organization_id, %{
      name: name,
      activities: [:pharmacy],
      ppb_facility_name: name,
      license_number: "AUTO-#{System.unique_integer([:positive])}"
    })
  end

  def create_default_site(organization_id, attrs, opts \\ [])
      when is_integer(organization_id) and is_map(attrs) do
    %Site{}
    |> Site.default_changeset(attrs, opts)
    |> Ecto.Changeset.put_change(:organization_id, organization_id)
    |> Repo.audited_insert()
  end

  @doc "Creates a site under the given organization."
  def create_site(organization_id, attrs) when is_integer(organization_id) do
    %Site{}
    |> Site.changeset(attrs)
    |> Ecto.Changeset.put_change(:organization_id, organization_id)
    |> ThamaniDawa.ContractManufacturers.link_site(organization_id, attrs)
    |> ThamaniDawa.ContractManufacturers.verify_site()
    |> Repo.audited_insert()
    |> tap(fn
      {:ok, %Site{activities: activities}} ->
        if :manufacturing in (activities || []),
          do: ThamaniDawa.Manufacturing.ProductSyncWorker.enqueue(organization_id)

      _ ->
        :ok
    end)
  end

  @doc "Updates a site."
  def update_site(%Site{} = site, attrs) do
    site
    |> Site.changeset(attrs)
    |> ThamaniDawa.ContractManufacturers.link_site(site.organization_id, attrs)
    |> ThamaniDawa.ContractManufacturers.verify_site()
    |> Repo.audited_update()
  end

  @doc """
  Deletes a site that holds nothing. Refuses the organization's last site,
  a site with stock batches or patient visits (the database would cascade
  those away), and any site other records still point at. Staff lose the
  site from their assignments.
  """
  def delete_site(%Site{} = site) do
    cond do
      Repo.aggregate(from(s in Site, where: s.organization_id == ^site.organization_id), :count) <=
          1 ->
        {:error, :last_site}

      Repo.exists?(from b in ThamaniDawa.Batches.Batch, where: b.site_id == ^site.id) or
          Repo.exists?(
            from v in ThamaniDawa.PatientVisits.PatientVisit, where: v.site_id == ^site.id
          ) ->
        {:error, :in_use}

      true ->
        try do
          Repo.audited_delete(site)
        rescue
          e in [Ecto.ConstraintError, Postgrex.Error] ->
            _ = e
            {:error, :in_use}
        end
    end
  end

  @doc """
  Per-site supply-chain overview for an organization: stock on hand, products
  in stock, and shipments out of and into each site.
  """
  def supply_chain_overview(organization_id) do
    sites = list_sites(organization_id)
    site_ids = Enum.map(sites, & &1.id)
    stock = stock_by_site(organization_id)
    outbound = count_by(ThamaniDawa.Distributor.Shipment, :origin_site_id, site_ids)

    inbound =
      Map.merge(
        count_by(ThamaniDawa.Distributor.Shipment, :destination_site_id, site_ids),
        count_by(ThamaniDawa.Manufacturing.Shipment, :destination_site_id, site_ids),
        fn _id, a, b -> a + b end
      )

    sites
    |> Enum.sort_by(&{!&1.is_active, String.downcase(&1.name || "")})
    |> Enum.map(fn site ->
      {units, products} = Map.get(stock, site.id, {0, 0})

      %{
        site: site,
        units: units,
        products: products,
        shipped_out: Map.get(outbound, site.id, 0),
        incoming: Map.get(inbound, site.id, 0)
      }
    end)
  end

  defp stock_by_site(organization_id) do
    from(b in ThamaniDawa.Batches.Batch,
      where:
        b.organization_id == ^organization_id and not is_nil(b.site_id) and
          b.remaining_quantity > 0,
      group_by: b.site_id,
      select:
        {b.site_id,
         {type(coalesce(sum(b.remaining_quantity), 0), :integer), count(b.product_id, :distinct)}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp count_by(_schema, _field, []), do: %{}

  defp count_by(schema, field, site_ids) do
    from(s in schema,
      where: field(s, ^field) in ^site_ids and s.status not in ["draft", "cancelled"],
      group_by: field(s, ^field),
      select: {field(s, ^field), count(s.id)}
    )
    |> Repo.all()
    |> Map.new()
  end
end
