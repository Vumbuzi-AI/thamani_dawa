defmodule ThamaniDawaWeb.ReturnTo do
  @moduledoc false

  def safe(path, default) when is_binary(path) and is_binary(default) do
    if String.starts_with?(path, "/") and not String.starts_with?(path, "//") and
         not String.contains?(path, "://") do
      path
    else
      default
    end
  end

  def safe(_path, default), do: default

  def with_query(path, return_to) when is_binary(path) and is_binary(return_to) do
    sep = if String.contains?(path, "?"), do: "&", else: "?"
    path <> sep <> "return_to=" <> URI.encode_www_form(return_to)
  end

  @doc "The safe back path from params: `return_to` when it is an in-app path, else `fallback`."
  def path(%{"return_to" => value}, fallback), do: safe(value, fallback)
  def path(_params, fallback), do: fallback

  @doc "A back label for a known list path, e.g. \"Back to Orders\"."
  def label(path, default) do
    uri = URI.parse(path)

    case uri.path do
      "/distributor" <> rest -> distributor_label(rest, default)
      "/manufacturer/products/" <> rest -> manufacturer_product_label(rest, uri.query, default)
      "/manufacturer" <> rest -> manufacturer_label(rest, default)
      _ -> default
    end
  end

  defp distributor_label("", _default), do: "Back to Dashboard"
  defp distributor_label("/shipments", _default), do: "Back to Shipments"
  defp distributor_label("/receiving", _default), do: "Back to Receiving"
  defp distributor_label("/returns", _default), do: "Back to Returns"
  defp distributor_label("/expiry-write-offs", _default), do: "Back to Expiry write-offs"
  defp distributor_label(_rest, default), do: default

  defp manufacturer_label("", _default), do: "Back to Dashboard"
  defp manufacturer_label("/products", _default), do: "Back to Products"

  defp manufacturer_label("/inventory", _default), do: "Back to Inventory"
  defp manufacturer_label("/aggregations", _default), do: "Back to Aggregations"
  defp manufacturer_label("/shipments", _default), do: "Back to Shipments"
  defp manufacturer_label("/shipments/" <> _rest, _default), do: "Back to shipment"
  defp manufacturer_label("/batches/" <> _rest, _default), do: "Back to batch"
  defp manufacturer_label("/aggregations/ssccs/" <> _rest, _default), do: "Back to shipper"
  defp manufacturer_label("/sscc/" <> _rest, _default), do: "Back to shipper"
  defp manufacturer_label(_rest, default), do: default

  defp manufacturer_product_label(rest, query, default) do
    section = URI.decode_query(query || "")["section"]

    case String.split(rest, "/") do
      [_gtin, "serials"] when section == "shippers" -> "Back to Shipper SSCCs"
      [_gtin, "serials"] -> "Back to Batches"
      [_gtin, "ssccs"] -> "Back to Shipper SSCCs"
      [_id] -> "Back to Product"
      _ -> default
    end
  end
end
