defmodule ThamaniDawaWeb.Api.V1.DistributorGlnController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.Api.FallbackController
  alias ThamaniDawaWeb.Api.Response

  action_fallback FallbackController

  plug ThamaniDawaWeb.Plugs.RequirePackerCapability, %{index: :dist_receive}

  def index(conn, params) do
    organization_id = conn.assigns.current_mobile_user.organization_id
    query = if is_binary(params["q"]), do: params["q"], else: nil

    case GlnLookup.search_destination(Organizations.gs1_api_key(organization_id), query) do
      {:ok, rows} -> Response.data(conn, Enum.flat_map(rows, &hit/1))
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  defp hit(%{gln: gln} = row) when is_binary(gln) and gln != "" do
    label = GlnLookup.party_label(row)

    [
      %{
        gln: gln,
        name: if(label == "", do: gln, else: label),
        address: address(row.address)
      }
    ]
  end

  defp hit(_row), do: []

  defp address(value) when is_binary(value) and value != "", do: value
  defp address(_value), do: nil
end
