defmodule ThamaniDawa.Partners.Directory do
  @moduledoc """
  Read-only master data for the Partner API: the integration itself, its
  sites, the manufacturer's GTIN master and GS1 lookups/parsing.

  Nothing here writes. Sites, GLNs and products are maintained in the portal.
  """

  import Ecto.Query

  alias ThamaniDawa.{
    GS1Decoder,
    GtinLookup,
    Manufacturing,
    Organizations,
    Partners,
    RegistryCache,
    Repo
  }

  alias ThamaniDawa.GS1.Sscc
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Manufacturing.Product
  alias ThamaniDawa.Partners.{Cursor, Integration}

  @page 100
  @max_scan 256

  def me(%Integration{} = integration) do
    %{
      "integration_id" => integration.id,
      "environment" => Atom.to_string(ThamaniDawa.Environment.current()),
      "namespace" => integration.namespace,
      "role" => Atom.to_string(integration.role),
      "organization" => %{
        "id" => integration.organization_id,
        "name" => organization_name(integration)
      },
      "grants" => Enum.sort(integration.grants),
      "locations" => Enum.map(Partners.list_sites(integration), &location/1)
    }
  end

  def list_locations(%Integration{} = integration),
    do: Enum.map(Partners.list_sites(integration), &location/1)

  def list_products(%Integration{} = integration, params) do
    with {:ok, after_id} <- Cursor.decode(params["cursor"]) do
      rows =
        Repo.all(
          from p in products(integration),
            where: ^after_filter(after_id),
            where: ^status_filter(params["status"]),
            order_by: [asc: p.id],
            limit: ^(@page + 1)
        )

      {page, next} = Cursor.page(rows, @page)
      {:ok, %{data: Enum.map(page, &product/1), next_cursor: next}}
    end
  end

  def fetch_product(%Integration{} = integration, gtin) do
    case Repo.get_by(products(integration), gtin: gtin) do
      nil -> {:error, :not_found}
      product -> {:ok, product(product)}
    end
  end

  @doc "Verifies a GTIN against the GS1 GRP registry."
  def lookup_gtin(gtin) do
    # Only definitive answers are cached (RegistryCache); outages are not remembered.
    case RegistryCache.fetch({:partner_gtin, gtin}, fn -> GtinLookup.lookup(gtin) end) do
      {:ok, data} ->
        {:ok, Map.new(data, fn {key, value} -> {Atom.to_string(key), value} end)}

      {:error, :invalid_gtin} ->
        {:error, {:validation, "gtin", "Use a valid GTIN-8, 12, 13 or 14."}}

      {:error, :not_found} ->
        {:error, :not_found}

      {:error, _upstream} ->
        {:error, :upstream_unavailable}
    end
  end

  @doc "The organization's GS1 Kenya serialisation balance (cached briefly)."
  def serialisation_balance(%Integration{organization_id: org_id}) do
    result =
      RegistryCache.fetch({:gs1_serialisation_balance, org_id}, fn ->
        Organizations.serialisation_balance(org_id, receive_timeout: 10_000, retry: false)
      end)

    case result do
      {:ok, balance} ->
        {:ok,
         balance
         |> Map.update(:next_billing_date, nil, &(&1 && Date.to_iso8601(&1)))
         |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)}

      {:error, :unconfigured} ->
        {:error, :gs1_unconfigured}

      {:error, _reason} ->
        {:error, :upstream_unavailable}
    end
  end

  @doc """
  What GS1 Kenya holds inside an SSCC the organization minted: one entry per
  serial with GTIN, lot and dates. Read live from GS1, never from local state.
  """
  def sscc_contents(%Integration{organization_id: org_id}, sscc) do
    if Sscc.valid?(sscc) do
      case Manufacturing.fetch_sscc_serials(org_id, sscc) do
        {:ok, serials} ->
          {:ok,
           %{
             "sscc" => sscc,
             "count" => length(serials),
             "items" =>
               Enum.map(serials, fn item ->
                 %{
                   "gtin" => item.gtin,
                   "serial" => item.serial,
                   "lot" => item.batch,
                   "production_date" =>
                     item.production_date && Date.to_iso8601(item.production_date),
                   "expiry_date" => item.expiry_date && Date.to_iso8601(item.expiry_date)
                 }
               end)
           }}

        {:error, :not_found} ->
          {:error, :not_found}

        {:error, :unconfigured} ->
          {:error, :gs1_unconfigured}

        {:error, reason} when reason in [:unauthorized, :forbidden] ->
          {:error, :not_found}

        {:error, _reason} ->
          {:error, :upstream_unavailable}
      end
    else
      {:error, {:validation, "sscc", "Use an 18-digit SSCC with a valid check digit."}}
    end
  end

  @doc """
  Resolves a trading-partner GLN: platform sites first, then GS1. Never
  exposes another tenant's internal ids.
  """
  def lookup_gln(gln) when is_binary(gln) do
    if Regex.match?(~r/\A\d{13}\z/, gln) do
      case GlnLookup.resolve_party(gln) do
        {:ok, party} ->
          {:ok,
           %{
             "gln" => party.gln,
             "company" => party.company,
             "address" => party.address,
             "po_box" => party.po_box,
             "on_platform" => not is_nil(party.site_id)
           }}

        {:error, _} ->
          {:error, :not_found}
      end
    else
      {:error, {:validation, "gln", "Use a 13-digit GLN."}}
    end
  end

  @doc "Parses a raw GS1 scan (element string or HRI) into its identifiers."
  def parse_scan(%{"scan" => scan}) when is_binary(scan) and byte_size(scan) in 1..@max_scan do
    # A bare 18-digit value is an SSCC label read without its (00) AI; the
    # element-string parser would otherwise misread a leading "10" as a lot.
    if Regex.match?(~r/\A\d{18}\z/, String.trim(scan)),
      do: sscc_only(scan),
      else: parse_element_string(scan)
  end

  def parse_scan(_params),
    do: {:error, {:validation, "scan", "Send the raw scan as a string of up to 256 bytes."}}

  defp parse_element_string(scan) do
    case GS1Decoder.parse(scan) do
      {:ok, result} ->
        {:ok, Map.new(result, fn {key, value} -> {Atom.to_string(key), encode(value)} end)}

      {:error, _reason} ->
        sscc_only(scan)
    end
  end

  defp sscc_only(scan) do
    case GS1Decoder.extract_sscc(scan) do
      {:ok, sscc} ->
        {:ok,
         %{
           "sscc" => sscc,
           "gtin" => nil,
           "batch_no" => nil,
           "production_date" => nil,
           "expiry_date" => nil,
           "serial" => nil,
           "gln" => nil
         }}

      :error ->
        {:error, {:validation, "scan", "The scan is not a supported GS1 element string."}}
    end
  end

  defp products(integration),
    do: from(p in Product, where: p.organization_id == ^integration.organization_id)

  defp after_filter(nil), do: dynamic(true)
  defp after_filter(id), do: dynamic([p], p.id > ^id)

  defp status_filter(status) when status in ["active", "inactive"],
    do: dynamic([p], p.status == ^status)

  defp status_filter(_status), do: dynamic(true)

  defp location(site) do
    %{
      "gln" => site.gln,
      "name" => site.name,
      "address" => site.address,
      "activities" => Enum.map(site.activities, &Atom.to_string/1),
      "gln_verified" => not is_nil(site.gln_verified_at),
      "ppb_verification_status" =>
        site.ppb_verification_status && Atom.to_string(site.ppb_verification_status)
    }
  end

  defp product(product) do
    %{
      "gtin" => product.gtin,
      "name" => product.name,
      "description" => product.description,
      "brand_owner" => product.brand_owner,
      "status" => product.status
    }
  end

  defp organization_name(integration) do
    case integration.organization do
      %{name: name} ->
        name

      _ ->
        Repo.one(
          from o in "organizations", where: o.id == ^integration.organization_id, select: o.name
        )
    end
  end

  defp encode(%Date{} = date), do: Date.to_iso8601(date)
  defp encode(value), do: value
end
