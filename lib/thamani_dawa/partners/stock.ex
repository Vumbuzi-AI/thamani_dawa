defmodule ThamaniDawa.Partners.Stock do
  @moduledoc """
  Distributor stock over the Partner API: on-hand batches at a site and
  resolution of a scan or SSCC to the stock it represents. Read-only.
  """

  alias ThamaniDawa.Distributor.{Inventory, MobileApi}
  alias ThamaniDawa.Partners
  alias ThamaniDawa.Partners.Integration

  @filters %{"all" => :all, "near_expiry" => :near, "low" => :low}

  def list(%Integration{role: :distributor} = integration, params) do
    with {:ok, site} <- Partners.fetch_site(integration, params["site_gln"]),
         {:ok, filter} <- filter(params["filter"]) do
      rows = Inventory.list(integration.organization_id, site.id, filter)
      {:ok, %{data: Enum.map(rows, &row/1)}}
    end
  end

  def list(_integration, _params), do: {:error, :forbidden}

  def resolve(%Integration{role: :distributor} = integration, params) do
    with {:ok, site} <- Partners.fetch_site(integration, params["site_gln"]),
         scan when is_binary(scan) and byte_size(scan) in 1..256 <- params["scan"] do
      case MobileApi.resolve_stock_at(integration.organization_id, site.id, scan) do
        {:ok, stock} -> {:ok, %{data: stock}}
        {:error, :not_found} -> {:error, :not_found}
        {:error, :invalid_scan} -> invalid("scan", "Not a GS1 SSCC or unit code.")
        {:error, _} -> {:error, :not_found}
      end
    else
      {:error, reason} -> {:error, reason}
      _ -> invalid("scan", "Send the raw scan as a string of up to 256 bytes.")
    end
  end

  def resolve(_integration, _params), do: {:error, :forbidden}

  defp filter(nil), do: {:ok, :all}

  defp filter(value) do
    case Map.fetch(@filters, value) do
      {:ok, filter} -> {:ok, filter}
      :error -> invalid("filter", "Use all, near_expiry or low.")
    end
  end

  defp row(row) do
    %{
      "batch_id" => row.id,
      "product_name" => row.product_name,
      "lot" => row.batch_no,
      "expiry_date" => row.expiry_date && Date.to_iso8601(row.expiry_date),
      "units" => row.units,
      "opened" => row.opened?,
      "needs_review" => row.needs_review
    }
  end

  defp invalid(field, message), do: {:error, {:validation, field, message}}
end
