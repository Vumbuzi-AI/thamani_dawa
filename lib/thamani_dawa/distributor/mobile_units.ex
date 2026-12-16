defmodule ThamaniDawa.Distributor.MobileUnits do
  @moduledoc """
  Verified loose-unit intake. Only units on a dispatched Thamani manufacturer
  shipment to the assigned site can be posted. External-only serials have no
  trusted unit-level source yet and are rejected instead of guessed.
  """

  import Ecto.Query

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.BusinessDate
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawa.Gtin

  alias ThamaniDawa.Manufacturing.{
    Batch,
    Product,
    Serial,
    Shipment,
    ShipmentItem,
    ShipperSscc
  }

  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  def resolve(%MobileUser{} = user, attrs) when is_map(attrs) do
    with :ok <- Authorization.authorize_packer(user, :dist_receive),
         {:ok, site} <- site(user, attrs),
         {:ok, origin} <- origin(attrs),
         {:ok, input} <- parse_input(attrs),
         {:ok, unit} <- verify(user, site, origin, input) do
      {:ok, json(unit)}
    end
  end

  def post(%MobileUser{} = user, attrs) when is_map(attrs) do
    with :ok <- Authorization.authorize_packer(user, :dist_receive),
         {:ok, site} <- site(user, attrs),
         {:ok, origin} <- origin(attrs),
         {:ok, key} <- posting_key(attrs),
         {:ok, units} <- units(attrs),
         {:ok, validated} <- verify_all(user, site, origin, units),
         {:ok, receipt} <- GoodsReceipts.receive_mobile_units(user, site, validated, origin, key) do
      {:ok,
       %{
         receipt_id: receipt.id,
         number: receipt.number,
         site_id: site.id,
         needs_review: receipt.needs_review,
         received_at: DateTime.to_iso8601(receipt.received_at),
         received_by_mobile_user_id: receipt.received_by_mobile_user_id,
         units: length(validated)
       }}
    end
  end

  defp verify_all(user, site, origin, units) do
    Enum.reduce_while(units, {:ok, []}, fn input, {:ok, acc} ->
      case parse_input(input) do
        {:ok, parsed} ->
          # A retry must reach the posting-key check even after the first
          # request has inserted its stock serials.
          case verify(user, site, origin, parsed, false) do
            {:ok, unit} -> {:cont, {:ok, [unit | acc]}}
            error -> {:halt, error}
          end

        error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, validated} -> {:ok, Enum.reverse(validated)}
      error -> error
    end
  end

  defp verify(user, site, origin, input, check_stock \\ true) do
    with {:ok, gtin} <- Gtin.normalize(input.gtin),
         true <- is_binary(input.serial) and byte_size(input.serial) in 1..20,
         true <- is_binary(input.batch_no) and input.batch_no != "",
         %Date{} = expiry <- input.expiry_date,
         :gt <- Date.compare(expiry, BusinessDate.today()),
         {:ok, source} <- shipment_source(gtin, input.serial, origin.gln, site.gln),
         true <-
           source.batch.batch_no == input.batch_no and
             source.batch.expiry_date == expiry,
         :ok <-
           if(check_stock, do: not_received(user.organization_id, gtin, input.serial), else: :ok) do
      {:ok,
       %{
         gtin: gtin,
         serial: input.serial,
         batch_no: input.batch_no,
         expiry_date: expiry,
         production_date: source.batch.production_date,
         product_name: source.product.name,
         origin_gln: origin.gln,
         destination_gln: site.gln
       }}
    else
      {:error, reason} -> {:error, reason}
      :error -> {:error, :invalid_scan}
      :lt -> {:error, :expired_stock}
      :eq -> {:error, :expired_stock}
      nil -> {:error, :expiry_required}
      false -> {:error, :invalid_scan}
    end
  end

  defp shipment_source(gtin, serial, origin_gln, destination_gln) do
    matches =
      Repo.all(
        from s in Serial,
          join: b in Batch,
          on: b.id == s.manufacturer_batch_id,
          join: p in Product,
          on: p.id == s.manufacturer_product_id,
          join: shipper in ShipperSscc,
          on: shipper.id == s.manufacturer_shipper_sscc_id,
          join: item in ShipmentItem,
          on: item.manufacturer_shipper_sscc_id == shipper.id,
          join: shipment in Shipment,
          on: shipment.id == item.manufacturer_shipment_id,
          where:
            s.serial == ^serial and shipment.origin_gln == ^origin_gln and
              shipment.destination_gln == ^destination_gln and
              shipment.status == "approved" and not is_nil(shipment.shipped_at) and
              s.status == "available",
          select: %{batch: b, product: p}
      )

    case Enum.find(matches, fn row -> Gtin.normalize(row.product.gtin) == {:ok, gtin} end) do
      nil -> {:error, :unknown_serial}
      source -> {:ok, source}
    end
  end

  defp not_received(org, gtin, serial) do
    if Repo.exists?(
         from s in StockSerial,
           where: s.organization_id == ^org and s.gtin == ^gtin and s.serial == ^serial
       ),
       do: {:error, :already_received},
       else: :ok
  end

  defp parse_input(%{"raw_data_matrix" => raw} = attrs) when is_binary(raw) do
    with :ok <- acceptable_condition(attrs),
         {:ok, parsed} <- GS1Decoder.parse(raw),
         true <-
           is_binary(parsed.gtin) and is_binary(parsed.serial) and
             is_binary(parsed.batch_no) and parsed.batch_no != "" and
             not is_nil(parsed.expiry_date) do
      {:ok, parsed}
    else
      {:error, :invalid_condition} -> {:error, :invalid_condition}
      _ -> {:error, :invalid_scan}
    end
  end

  defp parse_input(%{"gtin" => gtin, "serial" => serial} = attrs)
       when is_binary(gtin) and is_binary(serial) do
    with :ok <- acceptable_condition(attrs),
         batch when is_binary(batch) <- attrs["batch_no"],
         expiry_text when is_binary(expiry_text) <- attrs["expiry_date"],
         {:ok, expiry} <- Date.from_iso8601(expiry_text) do
      {:ok,
       %{
         gtin: String.trim(gtin),
         serial: String.trim(serial),
         batch_no: String.trim(batch),
         expiry_date: expiry
       }}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid_scan}
    end
  end

  defp parse_input(_), do: {:error, :invalid_scan}

  defp acceptable_condition(%{"condition" => condition})
       when condition not in [nil, "sellable"],
       do: {:error, :invalid_condition}

  defp acceptable_condition(_), do: :ok

  defp units(%{"units" => [_ | _] = units}) when length(units) <= 500, do: {:ok, units}
  defp units(%{"units" => []}), do: {:error, :empty_delivery}
  defp units(_), do: {:error, :bad_request}

  defp posting_key(%{"posting_key" => key}) when is_binary(key) do
    if Ecto.UUID.cast(key) == {:ok, key}, do: {:ok, key}, else: {:error, :bad_request}
  end

  defp posting_key(_), do: {:error, :bad_request}

  defp origin(%{"origin_gln" => gln}) when is_binary(gln) do
    if Regex.match?(~r/^\d{13}$/, gln), do: {:ok, %{gln: gln}}, else: {:error, :invalid_gln}
  end

  defp origin(_), do: {:error, :origin_required}

  defp site(%MobileUser{site_id: id, organization_id: org}, attrs) when is_integer(id) do
    if to_id(attrs["site_id"]) == id do
      case Repo.get_by(Site, id: id, organization_id: org, is_active: true) do
        %Site{gln: gln} = site when is_binary(gln) and gln != "" -> {:ok, site}
        _ -> {:error, :site_required}
      end
    else
      {:error, :not_assigned}
    end
  end

  defp site(_, _), do: {:error, :site_required}

  defp to_id(id) when is_integer(id), do: id

  defp to_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {parsed, ""} -> parsed
      _ -> nil
    end
  end

  defp to_id(_), do: nil

  defp json(unit),
    do: %{
      gtin: unit.gtin,
      serial: unit.serial,
      batch_no: unit.batch_no,
      expiry_date: Date.to_iso8601(unit.expiry_date),
      production_date: unit.production_date && Date.to_iso8601(unit.production_date),
      product_name: unit.product_name,
      origin_gln: unit.origin_gln,
      destination_gln: unit.destination_gln,
      eligible: true
    }
end
