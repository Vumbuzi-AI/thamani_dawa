defmodule ThamaniDawa.ContractManufacturers do
  @moduledoc "Contract manufacturing partners belong to the product owner's organization."

  import Ecto.Query
  alias Ecto.Changeset
  alias ThamaniDawa.Grp
  alias ThamaniDawa.Grp.Licence
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.ContractManufacturer
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  def list(organization_id) do
    Repo.all(
      from m in ContractManufacturer,
        where: m.organization_id == ^organization_id,
        order_by: [asc: m.name, asc: m.id]
    )
  end

  def get(organization_id, id) when is_integer(id) do
    Repo.get_by(ContractManufacturer, organization_id: organization_id, id: id)
  end

  def get(organization_id, id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> get(organization_id, id)
      _ -> nil
    end
  end

  def get(_organization_id, _id), do: nil

  @doc """
  Registers a contract manufacturer by its GLN. The GLN is checked with the
  GS1 registry and the licensee name becomes the partner's name. Duplicate
  and own-prefix checks run before the registry call.
  """
  def register(organization_id, attrs) do
    changeset =
      ContractManufacturer.registration_changeset(
        %ContractManufacturer{organization_id: organization_id},
        attrs
      )

    with {:ok, manufacturer} <- Changeset.apply_action(changeset, :insert),
         :ok <- check_gln_available(changeset, organization_id, manufacturer.gln),
         {:ok, status, licence} when status in [:verified, :inactive] <-
           Grp.verify_gln(manufacturer.gln),
         {:ok, name} <- registered_name(licence) do
      %ContractManufacturer{organization_id: organization_id}
      |> ContractManufacturer.changeset(%{"gln" => manufacturer.gln, "name" => name})
      |> Changeset.put_change(:verified_at, DateTime.utc_now(:second))
      |> Changeset.put_change(:verification_status, status)
      |> Repo.audited_insert()
    else
      {:ok, :not_verified} -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp registered_name(licence) do
    case Licence.name(licence) do
      name when is_binary(name) ->
        case String.trim(name) do
          "" -> {:error, :missing_company_name}
          name -> {:ok, name}
        end

      _ ->
        {:error, :missing_company_name}
    end
  end

  defp check_gln_available(changeset, organization_id, gln) do
    cond do
      Repo.exists?(
        from m in ContractManufacturer,
          where: m.organization_id == ^organization_id and m.gln == ^gln
      ) ->
        error(changeset, :gln, "is already a contract manufacturer")

      Enum.any?(
        Organizations.list_gs1_prefixes(organization_id),
        &String.starts_with?(gln, &1.prefix)
      ) ->
        error(
          changeset,
          :gln,
          "is under your own GS1 prefix. Add your own sites from Sites instead"
        )

      true ->
        :ok
    end
  end

  defp error(changeset, field, message),
    do: Changeset.apply_action(Changeset.add_error(changeset, field, message), :insert)

  @doc "Renames a contract manufacturer."
  def rename(%ContractManufacturer{} = manufacturer, attrs) do
    manufacturer
    |> ContractManufacturer.rename_changeset(attrs)
    |> Repo.audited_update()
  end

  @doc "Number of sites (active or not) linked to a contract manufacturer."
  def site_count(%ContractManufacturer{id: id}) do
    Repo.aggregate(from(s in Site, where: s.contract_manufacturer_id == ^id), :count)
  end

  @doc """
  Removes a contract manufacturer. Refused while any site still points at
  it: deactivate or reassign those sites first, so batch and shipment
  history never loses its manufacturing premises.
  """
  def delete(%ContractManufacturer{} = manufacturer) do
    if site_count(manufacturer) > 0,
      do: {:error, :has_sites},
      else: Repo.audited_delete(manufacturer)
  end

  @doc """
  Re-checks the GLN with GS1 and records the outcome. A registry outage
  leaves the stored status untouched.
  """
  def reverify(%ContractManufacturer{} = manufacturer) do
    status =
      case verify(manufacturer) do
        {:ok, :verified, _licence} -> :verified
        {:ok, :inactive, _licence} -> :inactive
        {:ok, :not_verified} -> :not_found
        {:error, reason} -> {:error, reason}
      end

    case status do
      {:error, reason} ->
        {:error, reason}

      status ->
        manufacturer
        |> Changeset.change(verification_status: status, verified_at: DateTime.utc_now(:second))
        |> Repo.audited_update()
    end
  end

  @doc """
  Re-checks every contract manufacturer of an organization with GS1 and
  returns the list as stored afterwards. Lookups that fail keep their row.
  """
  def reverify_all(organization_id) do
    organization_id
    |> list()
    |> Task.async_stream(
      fn manufacturer ->
        case reverify(manufacturer) do
          {:ok, updated} -> updated
          {:error, _reason} -> manufacturer
        end
      end,
      max_concurrency: 4,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, manufacturer} -> manufacturer end)
  end

  defp verify(%ContractManufacturer{gln: gln}) when is_binary(gln), do: Grp.verify_gln(gln)

  # Legacy partners registered before GLN registration only have a GCP.
  defp verify(%ContractManufacturer{organization_id: organization_id, gcp: prefix}) do
    with token when is_binary(token) <- Organizations.gs1_api_key(organization_id),
         {:ok, result} <- MemberApi.lookup_gcp(prefix, api_token: token) do
      case result["verification_status"] do
        "verified" -> {:ok, :verified, result}
        "inactive" -> {:ok, :inactive, result}
        "not_found" -> {:ok, :not_verified}
      end
    else
      nil -> {:error, :unconfigured}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Searches GS1 Kenya's directory for a legacy partner's GLNs."
  def fetch_glns(organization_id, manufacturer_id) do
    with {:ok, directory} <- fetch_directory(organization_id, manufacturer_id) do
      {:ok, directory["glns"]}
    end
  end

  @doc "Returns GS1's GLNs for a legacy GCP-registered partner."
  def fetch_directory(organization_id, manufacturer_id) do
    with %ContractManufacturer{gcp: gcp} = manufacturer when is_binary(gcp) <-
           get(organization_id, manufacturer_id),
         token when is_binary(token) <- Organizations.gs1_api_key(organization_id),
         {:ok, directory} <- MemberApi.lookup_gcp(manufacturer.gcp, api_token: token) do
      rows = MemberApi.prefix_glns(directory["glns"], manufacturer.gcp)
      {:ok, Map.put(directory, "glns", rows)}
    else
      nil -> {:error, :unconfigured}
      %ContractManufacturer{} -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Links only this organization's partners; contract sites must be manufacturing premises."
  def link_site(changeset, organization_id, attrs) do
    id =
      Map.get(
        attrs,
        "contract_manufacturer_id",
        Map.get(
          attrs,
          :contract_manufacturer_id,
          Changeset.get_field(changeset, :contract_manufacturer_id)
        )
      )

    if id in [nil, ""] do
      Changeset.put_change(changeset, :contract_manufacturer_id, nil)
    else
      case get(organization_id, id) do
        nil ->
          Changeset.add_error(
            changeset,
            :contract_manufacturer_id,
            "is not available to this organization"
          )

        manufacturer ->
          link_manufacturer(changeset, manufacturer)
      end
    end
  end

  defp link_manufacturer(changeset, manufacturer) do
    gln = Changeset.get_field(changeset, :gln) || ""
    activities = Changeset.get_field(changeset, :activities) || []

    changeset = Changeset.put_change(changeset, :contract_manufacturer_id, manufacturer.id)

    changeset =
      if gln_allowed?(manufacturer, gln),
        do: changeset,
        else: Changeset.add_error(changeset, :gln, "must be the contract manufacturer's GLN")

    if activities == [:manufacturing],
      do: changeset,
      else:
        Changeset.add_error(
          changeset,
          :activities,
          "must be manufacturing for a contract manufacturer"
        )
  end

  defp gln_allowed?(%ContractManufacturer{gln: gln}, site_gln) when is_binary(gln),
    do: site_gln == gln

  defp gln_allowed?(%ContractManufacturer{gcp: gcp}, site_gln) when is_binary(gcp),
    do: String.starts_with?(site_gln, gcp)

  defp gln_allowed?(_manufacturer, _site_gln), do: false

  @doc "Checks a contract site's GLN on save, including submissions outside LiveView."
  def verify_site(%Changeset{valid?: true} = changeset) do
    if Changeset.get_field(changeset, :contract_manufacturer_id) &&
         (is_nil(changeset.data.id) or
            not is_nil(Changeset.get_change(changeset, :gln)) or
            not is_nil(Changeset.get_change(changeset, :contract_manufacturer_id)) or
            is_nil(Changeset.get_field(changeset, :gln_verified_at)) or
            is_nil(Changeset.get_field(changeset, :gs1_registered_at))) do
      case lookup_site_gln(
             Changeset.get_field(changeset, :organization_id),
             Changeset.get_field(changeset, :contract_manufacturer_id),
             Changeset.get_field(changeset, :gln)
           ) do
        {:ok, :verified, licence} ->
          changeset
          |> Changeset.change(
            gln_verified_at: DateTime.utc_now(:second),
            gln_verification_source: Map.get(licence, "verificationSource", "gs1_grp")
          )
          |> maybe_register_gs1_origin(licence)

        _ ->
          Changeset.add_error(changeset, :gln, "must be verified as active with GS1")
      end
    else
      changeset
    end
  end

  def verify_site(changeset), do: changeset

  @doc "Resolves a contract GLN from its company's API directory before checking an unlisted GLN."
  def lookup_site_gln(organization_id, manufacturer_id, gln) do
    case get(organization_id, manufacturer_id) do
      %ContractManufacturer{gln: own} when is_binary(own) -> Grp.verify_gln(gln)
      _ -> lookup_directory_gln(organization_id, manufacturer_id, gln)
    end
  end

  defp lookup_directory_gln(organization_id, manufacturer_id, gln) do
    with {:ok, directory} <- fetch_directory(organization_id, manufacturer_id) do
      case Enum.find(directory["glns"], &(&1["gln"] == gln)) do
        nil ->
          Grp.verify_gln(gln)

        row ->
          {:ok, :verified,
           %{
             "gln" => gln,
             "verificationSource" => "gs1_api",
             "licenseeName" => row["description"] || directory["company_name"],
             "address" => %{"streetAddress" => ThamaniDawa.GS1.GlnLocation.address(row)}
           }}
      end
    end
  end

  # GS1 only issues SSCCs shipped from a GLN under the caller's own account or
  # registered under it as a contract location. Being in the GS1 registry or
  # in the factory's own GS1 directory is not enough, so every contract site
  # is registered. A failure does not stop the save: the site is kept
  # unregistered and RegistrationWorker retries it.
  defp maybe_register_gs1_origin(changeset, _licence) do
    organization_id = Changeset.get_field(changeset, :organization_id)
    manufacturer = get(organization_id, Changeset.get_field(changeset, :contract_manufacturer_id))

    case register_gln(
           organization_id,
           manufacturer,
           Changeset.get_field(changeset, :gln),
           Changeset.get_field(changeset, :name),
           Changeset.get_field(changeset, :address)
         ) do
      :ok -> Changeset.put_change(changeset, :gs1_registered_at, DateTime.utc_now(:second))
      {:error, _reason} -> Changeset.put_change(changeset, :gs1_registered_at, nil)
    end
  end

  @doc """
  Registers a contract site's GLN under the organization's GS1 account so
  shippers and pallets can ship from it, and records when. Errors:
  `:not_contract_site`, `:unconfigured` (no GS1 API key) and GS1's own
  reasons (for example `{:invalid, message}` or `:unavailable`).
  """
  def register_site(%Site{contract_manufacturer_id: nil}), do: {:error, :not_contract_site}

  def register_site(%Site{} = site) do
    manufacturer = get(site.organization_id, site.contract_manufacturer_id)

    with :ok <-
           register_gln(site.organization_id, manufacturer, site.gln, site.name, site.address) do
      site
      |> Changeset.change(gs1_registered_at: DateTime.utc_now(:second))
      |> Repo.audited_update()
    end
  end

  @doc "Active contract sites GLN registration has not yet reached GS1 for."
  def list_unregistered_sites do
    Repo.all(
      from s in Site,
        where:
          not is_nil(s.contract_manufacturer_id) and is_nil(s.gs1_registered_at) and
            s.is_active == true,
        order_by: [asc: s.id]
    )
  end

  @doc """
  True when `gln` is one of the organization's contract sites that GS1 has
  not registered yet, so GS1 will refuse SSCCs shipped from it.
  """
  def unregistered_contract_gln?(organization_id, gln) when is_binary(gln) do
    Repo.exists?(
      from s in Site,
        where:
          s.organization_id == ^organization_id and s.gln == ^gln and
            not is_nil(s.contract_manufacturer_id) and is_nil(s.gs1_registered_at)
    )
  end

  def unregistered_contract_gln?(_organization_id, _gln), do: false

  defp register_gln(_organization_id, nil, _gln, _name, _address), do: {:error, :not_found}

  defp register_gln(organization_id, manufacturer, gln, name, address) do
    params =
      %{
        "gcp" => manufacturer.gcp,
        "gln" => gln,
        "description" => name || manufacturer.name,
        "address" => address
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.new()

    with token when is_binary(token) <- Organizations.gs1_api_key(organization_id),
         {:ok, %{"gln" => ^gln, "active" => true}} <-
           MemberApi.register_contract_location(params, api_token: token) do
      :ok
    else
      nil -> {:error, :unconfigured}
      {:ok, _other} -> {:error, :unavailable}
      {:error, reason} -> {:error, reason}
    end
  end
end
