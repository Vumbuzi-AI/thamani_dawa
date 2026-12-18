defmodule ThamaniDawa.Distributor.GlnLookup do
  @moduledoc """
  GLN resolution for shipments and receipts. An origin (where a shipment
  ships from, or — for receiving — the sender) is always one of the
  organization's own active sites. A party on the other end (a shipment's
  destination, or a receipt's origin) can be anyone: another organization's
  site on this platform, or any GS1-registered company at all — resolved
  live, never stored locally, mirroring the GS1 reference implementation's
  "local directory first, GS1 registry fallback second" pattern.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Grp
  alias ThamaniDawa.Grp.Licence
  alias ThamaniDawa.GS1.GlnLocation
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.RegistryCache
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  @type resolved :: %{
          optional(:description) => String.t() | nil,
          gln: String.t(),
          company: String.t(),
          address: String.t() | nil,
          po_box: String.t() | nil,
          site_id: pos_integer() | nil
        }

  @doc "Searches the organization's own active sites by name or GLN."
  def search_origin(organization_id, term, limit \\ 10) do
    pattern = like_pattern(term)

    Repo.all(
      from s in Site,
        where: s.organization_id == ^organization_id and s.is_active,
        where: not is_nil(s.gln),
        where: ilike(s.name, ^pattern) or ilike(s.gln, ^pattern),
        order_by: [
          desc: fragment("? @> ?", s.activities, ^["distribution"]),
          asc: s.name
        ],
        limit: ^limit
    )
  end

  @doc "Resolves an origin GLN to one of the organization's own active sites."
  @spec resolve_origin(pos_integer(), String.t() | nil) ::
          {:ok, resolved()} | {:error, :not_found}
  def resolve_origin(organization_id, gln) when is_binary(gln) do
    case Repo.get_by(Site, organization_id: organization_id, gln: gln, is_active: true) do
      nil ->
        {:error, :not_found}

      site ->
        {:ok,
         %{gln: gln, company: site.name, address: site.address, po_box: nil, site_id: site.id}}
    end
  end

  def resolve_origin(_organization_id, _gln), do: {:error, :not_found}

  @doc """
  Resolves a GLN to whichever party it belongs to — this platform's own
  active sites first (any organization, so an inter-org delivery between
  two thamani_dawa tenants resolves locally), then the live GS1 registry
  for any other GS1-registered company. Used for a shipment's destination
  and a goods receipt's origin alike.
  """
  @spec resolve_party(String.t() | nil) :: {:ok, resolved()} | {:error, :not_found}
  def resolve_party(gln) when is_binary(gln) do
    # Contract-manufacturer sites can share a GLN across brand owners, so only
    # an organization's own premises identify a platform party.
    case Repo.one(
           from s in Site,
             where: s.gln == ^gln and s.is_active and is_nil(s.contract_manufacturer_id)
         ) do
      %Site{} = site ->
        {:ok,
         %{gln: gln, company: site.name, address: site.address, po_box: nil, site_id: site.id}}

      nil ->
        resolve_via_registry(gln)
    end
  end

  def resolve_party(_gln), do: {:error, :not_found}

  @doc """
  Like `resolve_party/1`, but keeps a registry outage apart from a miss:
  `{:error, :not_found}` only when GS1 answered, `{:error, :unavailable}`
  when it could not be asked.
  """
  def lookup_party(gln) when is_binary(gln) do
    case Repo.get_by(Site, gln: gln, is_active: true) do
      %Site{} -> resolve_party(gln)
      nil -> registry_party(gln)
    end
  end

  defp registry_party(gln) do
    case Grp.verify_gln(gln) do
      {:ok, :verified, _licence} -> resolve_via_registry(gln)
      {:ok, _status} -> {:error, :not_found}
      {:ok, _status, _licence} -> {:error, :not_found}
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  @doc "Searches the GS1 all-GLN directory used by the GS1 Admin portal."
  @spec search_destination(String.t() | nil, String.t() | nil, pos_integer()) ::
          {:ok, [resolved()]} | {:error, term()}
  def search_destination(api_token, query, limit \\ 25) do
    query = String.trim(query || "")

    if String.length(query) < 2 do
      {:ok, []}
    else
      cache_key = {:gs1_gln_search, token_fingerprint(api_token), String.downcase(query)}

      with {:ok, glns} <-
             RegistryCache.fetch(
               cache_key,
               fn -> MemberApi.search_glns(query, api_token: api_token) end,
               &RegistryCache.default_cacheable?/1,
               ttl_ms: :timer.seconds(30)
             ) do
        {:ok, glns |> Enum.map(&directory_result/1) |> Enum.take(limit)}
      end
    end
  end

  @doc "Resolves an exact destination GLN through the GS1 all-GLN directory."
  @spec resolve_destination(String.t() | nil, String.t() | nil) ::
          {:ok, resolved()} | {:error, :not_found | term()}
  def resolve_destination(api_token, gln) when is_binary(gln) do
    gln = String.trim(gln)

    if Regex.match?(~r/^\d{13}$/, gln) do
      with {:ok, results} <- search_destination(api_token, gln),
           result when not is_nil(result) <- Enum.find(results, &(&1.gln == gln)) do
        {:ok, result}
      else
        nil -> {:error, :not_found}
        {:error, reason} -> {:error, reason}
      end
    else
      {:error, :not_found}
    end
  end

  def resolve_destination(_api_token, _gln), do: {:error, :not_found}

  @doc """
  Names a party as "Company · Description". One company can hold many GLNs, so
  the GS1 description (such as "Test Distributor Site") tells them apart. It is
  left out when GS1 has none or it only repeats the company name.
  """
  @spec party_label(map()) :: String.t()
  def party_label(party) do
    [Map.get(party, :company), Map.get(party, :description)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq_by(&(&1 |> String.trim() |> String.downcase()))
    |> Enum.join(" · ")
  end

  defp token_fingerprint(token) when is_binary(token) do
    token |> then(fn value -> :crypto.hash(:sha256, value) end) |> binary_part(0, 8)
  end

  defp token_fingerprint(_token), do: :unconfigured

  defp resolve_via_registry(gln) do
    case Grp.verify_gln(gln) do
      {:ok, :verified, licence} ->
        {:ok,
         %{
           gln: gln,
           company: Licence.name(licence),
           address: Licence.address(licence),
           po_box: Licence.po_box(licence),
           site_id: nil
         }}

      _other ->
        {:error, :not_found}
    end
  end

  defp directory_result(row) do
    location = GlnLocation.from_row(row)

    %{
      gln: (location && location.gln) || gln_code(row["gln"]),
      company: row["company_name"] || row["company"] || row["description"] || "",
      description: GlnLocation.description(row),
      address: (location && location.address) || row["address"] || row["location"],
      po_box: row["po_box"],
      site_id: nil
    }
  end

  defp gln_code(gln) when is_binary(gln), do: gln
  defp gln_code(gln) when is_integer(gln), do: Integer.to_string(gln)
  defp gln_code(_gln), do: nil

  defp like_pattern(term) do
    escaped = Regex.replace(~r/[\\%_]/, String.trim(term || ""), fn char -> "\\" <> char end)
    "%" <> escaped <> "%"
  end
end
