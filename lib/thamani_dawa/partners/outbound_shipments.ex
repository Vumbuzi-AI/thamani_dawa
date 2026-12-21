defmodule ThamaniDawa.Partners.OutboundShipments do
  @moduledoc """
  Read access to shipments an organization prepares in the portal or the
  mobile app (not through the Partner API), and the one shape both the
  `outbound_shipment.*` webhooks and `GET /outbound-shipments` use.

  Manufacturers keep shipments in two tables, so ids carry their source:
  `manufacturer-4182` or `distributor-17`. An integration sees the shipments
  that leave from the sites it may act from. Partner API shipments are left
  out: they have `/shipments`.
  """

  import Ecto.Query

  alias ThamaniDawa.{Distributor, Manufacturing, Repo}
  alias ThamaniDawa.Partners.{Cursor, Integration}
  alias ThamaniDawa.Sites.Site

  @sources ["distributor", "manufacturer"]

  ## Reading

  @doc "A page of shipments, newest first. Filters: `status`, `limit`, `cursor`."
  def list(%Integration{} = integration, params) do
    with {:ok, limit} <- Cursor.limit(params["limit"]),
         {:ok, status} <- status_param(params["status"]),
         {:ok, cursor} <- decode_cursor(params["cursor"]) do
      rows =
        integration
        |> sources()
        |> Enum.flat_map(fn source ->
          integration
          |> query(source)
          |> where(^status_filter(status))
          |> where(^cursor_filter(source, cursor))
          |> order_by([s], desc: s.inserted_at, desc: s.id)
          |> limit(^(limit + 1))
          |> Repo.all()
          |> Enum.map(&{source, &1})
        end)
        |> Enum.sort_by(
          fn {source, s} -> {DateTime.to_unix(s.inserted_at), source, s.id} end,
          :desc
        )

      page = Enum.take(rows, limit)
      next = if length(rows) > limit, do: page |> List.last() |> encode_cursor()

      {:ok, %{data: Enum.map(page, fn {_source, s} -> public(s) end), next_cursor: next}}
    end
  end

  @doc "One shipment by its public id, if the integration may see it."
  def fetch(%Integration{} = integration, raw_id) do
    with {:ok, source, id} <- parse_id(raw_id),
         true <- source in sources(integration),
         %{} = shipment <- integration |> query(source) |> where([s], s.id == ^id) |> Repo.one() do
      {:ok, public(shipment)}
    else
      _ -> {:error, :not_found}
    end
  end

  defp sources(%Integration{role: :manufacturer}), do: @sources
  defp sources(%Integration{role: :distributor}), do: ["distributor"]

  defp query(integration, "distributor") do
    tier = Atom.to_string(integration.role)

    from s in Distributor.Shipment,
      where: s.organization_id == ^integration.organization_id,
      where: is_nil(s.partner_shipment_id) and s.participant_tier == ^tier,
      where: s.origin_site_id in ^integration.site_ids
  end

  defp query(integration, "manufacturer") do
    glns =
      from site in Site,
        where: site.organization_id == ^integration.organization_id,
        where: site.id in ^integration.site_ids and not is_nil(site.gln),
        select: site.gln

    from s in Manufacturing.Shipment,
      where: s.organization_id == ^integration.organization_id,
      where: is_nil(s.partner_shipment_id) and s.origin_gln in subquery(glns)
  end

  defp status_param(nil), do: {:ok, nil}

  defp status_param(status) when is_binary(status) and byte_size(status) in 1..32,
    do: {:ok, status}

  defp status_param(_status),
    do: {:error, {:validation, "status", "Use a shipment status such as draft or shipped."}}

  defp status_filter(nil), do: dynamic(true)
  defp status_filter(status), do: dynamic([s], s.status == ^status)

  # Rows sort by (inserted_at, source, id) descending across both tables.
  defp cursor_filter(_source, nil), do: dynamic(true)

  defp cursor_filter(source, {at, cursor_source, id}) do
    cond do
      source < cursor_source -> dynamic([s], s.inserted_at <= ^at)
      source > cursor_source -> dynamic([s], s.inserted_at < ^at)
      true -> dynamic([s], s.inserted_at < ^at or (s.inserted_at == ^at and s.id < ^id))
    end
  end

  defp encode_cursor({source, shipment}) do
    Base.url_encode64("#{DateTime.to_unix(shipment.inserted_at)}:#{source}:#{shipment.id}",
      padding: false
    )
  end

  defp decode_cursor(nil), do: {:ok, nil}

  defp decode_cursor(value) when is_binary(value) and byte_size(value) <= 80 do
    with {:ok, raw} <- Base.url_decode64(value, padding: false),
         [unix, source, id] <- String.split(raw, ":"),
         true <- source in @sources,
         {unix, ""} <- Integer.parse(unix),
         {:ok, at} <- DateTime.from_unix(unix),
         {id, ""} when id > 0 <- Integer.parse(id) do
      {:ok, {at, source, id}}
    else
      _ -> {:error, {:validation, "cursor", "Use the cursor from the previous page."}}
    end
  end

  defp decode_cursor(_value),
    do: {:error, {:validation, "cursor", "Use the cursor from the previous page."}}

  ## Ids

  def public_id(%Distributor.Shipment{id: id}), do: "distributor-#{id}"
  def public_id(%Manufacturing.Shipment{id: id}), do: "manufacturer-#{id}"

  defp parse_id(raw) when is_binary(raw) do
    with [source, id] when source in @sources <- String.split(raw, "-", parts: 2),
         {id, ""} when id > 0 <- Integer.parse(id) do
      {:ok, source, id}
    else
      _ -> :error
    end
  end

  defp parse_id(_raw), do: :error

  ## Shape

  @doc "The public shape of a portal or mobile shipment."
  def public(%Distributor.Shipment{} = shipment) do
    lines =
      Repo.all(
        from i in Distributor.ShipmentItem,
          where: i.shipment_id == ^shipment.id,
          group_by: [i.gtin, i.batch, i.expiry_date],
          order_by: [i.gtin, i.batch],
          select: {i.gtin, i.batch, i.expiry_date, count(i.id)}
      )

    ssccs =
      Repo.all(
        from s in Distributor.Shipper,
          where: s.shipment_id == ^shipment.id and not is_nil(s.sscc),
          order_by: s.sequence,
          select: s.sscc
      )

    %{
      "id" => public_id(shipment),
      "source" => "distributor",
      "kind" => if(shipment.is_return, do: "return", else: "shipment"),
      "transfer_kind" => nil,
      "reference" => shipment.reference,
      "order_number" => shipment.order_number,
      "status" => shipment.status,
      "origin" => %{
        "gln" => shipment.origin_gln,
        "company" => shipment.origin_company,
        "site_id" => shipment.origin_site_id
      },
      "destination" => destination(shipment),
      "rejection_reason" => shipment.rejection_reason,
      "ssccs" => ssccs,
      "pallet_ssccs" => [],
      "lines" => Enum.map(lines, &line/1),
      "submitted_at" => iso8601(shipment.submitted_at),
      "approved_at" => iso8601(shipment.approved_at),
      "shipped_at" => iso8601(shipment.shipped_at),
      "cancelled_at" => nil,
      "created_at" => iso8601(shipment.inserted_at),
      "updated_at" => iso8601(shipment.updated_at)
    }
  end

  def public(%Manufacturing.Shipment{} = shipment) do
    shippers =
      Repo.all(
        from i in Manufacturing.ShipmentItem,
          join: s in Manufacturing.ShipperSscc,
          on: s.id == i.manufacturer_shipper_sscc_id,
          where: i.manufacturer_shipment_id == ^shipment.id,
          order_by: s.code,
          select: s
      )

    pallets =
      Repo.all(
        from p in Manufacturing.Pallet,
          where: p.manufacturer_shipment_id == ^shipment.id,
          order_by: p.code,
          select: p.code
      )

    lines =
      shippers
      |> Enum.group_by(&{&1.gtin, &1.batch, &1.expiry_date})
      |> Enum.map(fn {{gtin, lot, expiry}, group} ->
        {gtin, lot, expiry, group |> Enum.map(&(&1.count_of_trade_items || 0)) |> Enum.sum()}
      end)
      |> Enum.sort()

    %{
      "id" => public_id(shipment),
      "source" => "manufacturer",
      "kind" => "shipment",
      "transfer_kind" => shipment.transfer_kind,
      "reference" => shipment.reference,
      "order_number" => shipment.order_number,
      "status" => shipment.status,
      "origin" => %{"gln" => shipment.origin_gln, "company" => shipment.origin_company},
      "destination" => destination(shipment),
      "rejection_reason" => nil,
      "ssccs" => Enum.map(shippers, & &1.code),
      "pallet_ssccs" => pallets,
      "lines" => Enum.map(lines, &line/1),
      "submitted_at" => nil,
      "approved_at" => nil,
      "shipped_at" => iso8601(shipment.shipped_at),
      "cancelled_at" => iso8601(shipment.cancelled_at),
      "created_at" => iso8601(shipment.inserted_at),
      "updated_at" => iso8601(shipment.updated_at)
    }
  end

  defp destination(shipment) do
    %{
      "gln" => shipment.destination_gln,
      "company" => shipment.destination_company,
      "city" => shipment.destination_city,
      "country" => shipment.destination_country
    }
  end

  defp line({gtin, lot, expiry, quantity}) do
    %{
      "gtin" => gtin,
      "lot" => lot,
      "expiry_date" => expiry && Date.to_iso8601(expiry),
      "quantity" => quantity
    }
  end

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = time), do: DateTime.to_iso8601(time)
  defp iso8601(%NaiveDateTime{} = time), do: NaiveDateTime.to_iso8601(time) <> "Z"
end
