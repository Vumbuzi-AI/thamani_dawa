defmodule ThamaniDawa.Partners.Gs1Passthrough do
  @moduledoc """
  The GS1 Kenya calls the portal makes for an organization, offered to its
  Partner API integrations: GLN search, the member's own GLNs, GCP lookup,
  and contract manufacturers with their ship-from sites.

  Every call uses the organization's own GS1 Kenya API key, so a partner sees
  only what the organization could see in the portal.
  """

  alias ThamaniDawa.{ContractManufacturers, Organizations, Sites}
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.Organizations.ContractManufacturer
  alias ThamaniDawa.Partners.Integration

  @doc "Searches GS1 Kenya's GLN directory by name, company or GLN."
  def search_glns(%Integration{} = integration, query) do
    term = query |> to_string() |> String.trim()

    cond do
      String.length(term) < 2 ->
        {:error, {:validation, "q", "Send at least 2 characters."}}

      true ->
        with {:ok, token} <- token(integration) do
          term |> MemberApi.search_glns(api_token: token) |> rows(&gln_row/1)
        end
    end
  end

  @doc "The GLNs registered to the organization's GS1 Kenya membership."
  def member_glns(%Integration{} = integration) do
    with {:ok, token} <- token(integration) do
      [api_token: token] |> MemberApi.list_glns() |> rows(&gln_row/1)
    end
  end

  @doc "What GS1 holds for a company prefix (GCP), with its known GLNs."
  def lookup_gcp(%Integration{} = integration, prefix) do
    if is_binary(prefix) and Regex.match?(~r/\A\d{6,12}\z/, prefix) do
      with {:ok, token} <- token(integration),
           {:ok, directory} <- upstream(MemberApi.lookup_gcp(prefix, api_token: token)) do
        {:ok,
         %{
           "gcp" => prefix,
           "company" => directory["company_name"] || directory["company"],
           "glns" =>
             directory["glns"]
             |> List.wrap()
             |> MemberApi.prefix_glns(prefix)
             |> Enum.map(&gln_row/1)
         }}
      end
    else
      {:error, {:validation, "gcp", "Use a GS1 company prefix of 6 to 12 digits."}}
    end
  end

  @doc "The organization's contract manufacturers."
  def list_contract_manufacturers(%Integration{organization_id: org_id}),
    do: {:ok, org_id |> ContractManufacturers.list() |> Enum.map(&manufacturer/1)}

  def fetch_contract_manufacturer(%Integration{organization_id: org_id}, id) do
    case ContractManufacturers.get(org_id, id) do
      nil -> {:error, :not_found}
      manufacturer -> {:ok, manufacturer(manufacturer)}
    end
  end

  @doc """
  Adds a contract manufacturer by its GLN. GS1 confirms the GLN and its
  licensee name becomes the manufacturer's name.
  """
  def register_contract_manufacturer(%Integration{organization_id: org_id}, params) do
    case ContractManufacturers.register(org_id, %{"gln" => params["gln"]}) do
      {:ok, manufacturer} ->
        {:ok, manufacturer(manufacturer)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:error, changeset}

      {:error, :not_found} ->
        {:error, {:validation, "gln", "GS1 does not list this GLN as active."}}

      {:error, :missing_company_name} ->
        {:error, {:validation, "gln", "GS1 has no company name for this GLN."}}

      {:error, _reason} ->
        {:error, :upstream_unavailable}
    end
  end

  @doc """
  Adds a manufacturing ship-from site for a contract manufacturer. GS1
  verifies the GLN and, when it is new, registers it under the organization.
  """
  def add_contract_site(%Integration{organization_id: org_id}, id, params) do
    with %ContractManufacturer{} = manufacturer <-
           ContractManufacturers.get(org_id, id) || {:error, :not_found},
         {:ok, site} <-
           Sites.create_site(org_id, %{
             "name" => params["name"],
             "gln" => params["gln"],
             "address" => params["address"],
             "activities" => ["manufacturing"],
             "contract_manufacturer_id" => manufacturer.id
           }) do
      {:ok,
       %{
         "gln" => site.gln,
         "name" => site.name,
         "address" => site.address,
         "contract_manufacturer_id" => manufacturer.id
       }}
    end
  end

  defp token(%Integration{organization_id: org_id}) do
    case Organizations.gs1_api_key(org_id) do
      nil -> {:error, :gs1_unconfigured}
      token -> {:ok, token}
    end
  end

  defp rows(result, fun) do
    with {:ok, body} <- upstream(result) do
      list =
        case body do
          list when is_list(list) -> list
          %{"glns" => list} -> list
          %{"data" => list} -> list
          _ -> []
        end

      {:ok, Enum.map(List.wrap(list), fun)}
    end
  end

  defp upstream({:ok, body}), do: {:ok, body}

  defp upstream({:error, reason}) when reason in [:unauthorized, :forbidden],
    do: {:error, :gs1_unconfigured}

  defp upstream({:error, :not_found}), do: {:error, :not_found}
  defp upstream(_error), do: {:error, :upstream_unavailable}

  defp gln_row(row) when is_map(row) do
    %{
      "gln" => to_string(row["gln"]),
      "name" => row["description"] || row["name"],
      "company" => row["company"] || row["company_name"],
      "address" => row["address"]
    }
  end

  defp manufacturer(%ContractManufacturer{} = m) do
    %{
      "id" => m.id,
      "name" => m.name,
      "gln" => m.gln,
      "gcp" => m.gcp,
      "verification_status" => m.verification_status && Atom.to_string(m.verification_status),
      "verified_at" => m.verified_at && DateTime.to_iso8601(m.verified_at)
    }
  end
end
