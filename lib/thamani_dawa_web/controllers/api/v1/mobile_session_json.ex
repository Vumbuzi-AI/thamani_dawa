defmodule ThamaniDawaWeb.Api.V1.MobileSessionJson do
  @moduledoc false

  alias ThamaniDawa.Authorization.Catalog
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Sites.Site

  def session_body(tokens) do
    %MobileUser{} = tokens.mobile_user

    expires_in = DateTime.diff(tokens.access_expires_at, DateTime.utc_now(), :second)

    %{
      access_token: tokens.access_token,
      refresh_token: tokens.refresh_token,
      expires_in: max(expires_in, 0),
      user: user_json(tokens.mobile_user)
    }
  end

  def user_json(%MobileUser{} = user) do
    organization = user.organization

    %{
      id: to_string(user.id),
      name: user.name,
      username: user.username,
      organization_name: organization && organization.name,
      organization_type: organization_type(user, organization),
      role: primary_capability_label(user),
      permissions: Enum.sort(user.capabilities || []),
      site_id: user.site_id && to_string(user.site_id),
      site_name: site_name(user.site)
    }
  end

  defp site_name(%Site{name: name}) when is_binary(name), do: name
  defp site_name(_), do: nil

  defp organization_type(%MobileUser{capabilities: capabilities}, %Organization{} = org) do
    capabilities = capabilities || []

    cond do
      Catalog.mobile_user_matches_module?(capabilities, :manufacturer) -> "manufacturer"
      Catalog.mobile_user_matches_module?(capabilities, :distributor) -> "distributor"
      Organization.distributor?(org) and not Organization.manufacturer?(org) -> "distributor"
      Organization.manufacturer?(org) and not Organization.distributor?(org) -> "manufacturer"
      Organization.distributor?(org) -> "distributor"
      Organization.manufacturer?(org) -> "manufacturer"
      true -> "unknown"
    end
  end

  defp organization_type(_, _), do: "unknown"

  defp primary_capability_label(%MobileUser{capabilities: capabilities})
       when is_list(capabilities) do
    case capabilities do
      [] -> "packer"
      [first | _] -> first
    end
  end

  defp primary_capability_label(_), do: "packer"
end
