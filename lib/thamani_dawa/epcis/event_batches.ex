defmodule ThamaniDawa.Epcis.EventBatches do
  @moduledoc """
  Traces distributor-tier outbox events back to the stock batches
  (GTIN + batch number) they cover, so TNT reporting can group events by
  batch.

  Each event is resolved through the business record that produced it
  (`source_type` / `source_id`), and LGTIN classes in the payload are read
  directly. A batch is keyed by `{gtin14, batch_no}`, since one batch number
  can span several stock rows (sites, splits).
  """

  import Ecto.Query

  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Repo

  @doc """
  Returns `{keys_by_event, batch_info}`:

    * `keys_by_event` — `%{event_id => [{gtin, batch_no}]}`, only for events
      that resolve to at least one batch
    * `batch_info` — `%{{gtin, batch_no} => %{product_name: name}}`
  """
  def resolve(organization_id, events) when is_integer(organization_id) and is_list(events) do
    by_source = Enum.group_by(events, & &1.source_type, & &1.source_id)

    source_keys =
      %{}
      |> Map.merge(tag("batch", batch_keys(organization_id, ids(by_source, "batch"))))
      |> Map.merge(tag("shipment", shipment_keys(organization_id, ids(by_source, "shipment"))))
      |> Map.merge(tag("shipper", shipper_keys(organization_id, ids(by_source, "shipper"))))
      |> Map.merge(
        tag("goods_receipt", receipt_keys(organization_id, ids(by_source, "goods_receipt")))
      )
      |> Map.merge(
        tag("logistic_unit", unit_keys(organization_id, ids(by_source, "logistic_unit")))
      )
      |> Map.merge(
        tag("customer_return", return_keys(organization_id, ids(by_source, "customer_return")))
      )

    keys_by_event =
      events
      |> Map.new(fn %OutboxEvent{} = event ->
        keys =
          (Map.get(source_keys, {event.source_type, event.source_id}, []) ++
             payload_keys(event.payload))
          |> Enum.reject(fn {gtin, batch_no} -> blank?(gtin) or blank?(batch_no) end)
          |> Enum.uniq()
          |> Enum.sort()

        {event.id, keys}
      end)
      |> Map.reject(fn {_id, keys} -> keys == [] end)

    all_keys = keys_by_event |> Map.values() |> List.flatten() |> Enum.uniq()

    {keys_by_event, batch_info(organization_id, all_keys)}
  end

  defp ids(by_source, type), do: by_source |> Map.get(type, []) |> Enum.reject(&is_nil/1)

  defp tag(type, map), do: Map.new(map, fn {id, keys} -> {{type, id}, keys} end)

  defp group_rows(rows) do
    rows
    |> Enum.group_by(&elem(&1, 0), fn {_id, gtin, batch_no} -> {normalize(gtin), batch_no} end)
  end

  defp batch_keys(_org, []), do: %{}

  defp batch_keys(org, ids) do
    from(b in "batches",
      where: b.organization_id == ^org and b.id in ^ids,
      select: {b.id, b.gtin, b.batch_no}
    )
    |> Repo.all()
    |> group_rows()
  end

  defp shipment_keys(_org, []), do: %{}

  defp shipment_keys(org, ids) do
    items =
      from(i in "distributor_shipment_items",
        where: i.organization_id == ^org and i.shipment_id in ^ids,
        select: {i.shipment_id, i.gtin, i.batch}
      )

    shippers =
      from(s in "distributor_shippers",
        where: s.organization_id == ^org and s.shipment_id in ^ids,
        select: {s.shipment_id, s.gtin, s.batch}
      )

    group_rows(Repo.all(items) ++ Repo.all(shippers))
  end

  defp shipper_keys(_org, []), do: %{}

  defp shipper_keys(org, ids) do
    # A pallet's contents sit in its child shippers.
    children =
      from(s in "distributor_shippers",
        where: s.organization_id == ^org and s.parent_shipper_id in ^ids,
        select: {s.parent_shipper_id, s.id}
      )
      |> Repo.all()

    owner = Map.new(children, fn {parent, child} -> {child, parent} end)
    all_ids = Enum.uniq(ids ++ Map.keys(owner))

    items =
      from(i in "distributor_shipment_items",
        where: i.organization_id == ^org and i.shipper_id in ^all_ids,
        select: {i.shipper_id, i.gtin, i.batch}
      )
      |> Repo.all()

    own =
      from(s in "distributor_shippers",
        where: s.organization_id == ^org and s.id in ^all_ids,
        select: {s.id, s.gtin, s.batch}
      )
      |> Repo.all()

    (items ++ own)
    |> Enum.map(fn {id, gtin, batch} -> {Map.get(owner, id, id), gtin, batch} end)
    |> group_rows()
  end

  defp receipt_keys(_org, []), do: %{}

  defp receipt_keys(org, ids) do
    from(b in "batches",
      where: b.organization_id == ^org and b.goods_receipt_id in ^ids,
      select: {b.goods_receipt_id, b.gtin, b.batch_no}
    )
    |> Repo.all()
    |> group_rows()
  end

  defp unit_keys(_org, []), do: %{}

  defp unit_keys(org, ids) do
    children =
      from(u in "logistic_units",
        where: u.organization_id == ^org and u.parent_logistic_unit_id in ^ids,
        select: {u.parent_logistic_unit_id, u.id}
      )
      |> Repo.all()

    owner = Map.new(children, fn {parent, child} -> {child, parent} end)
    all_ids = Enum.uniq(ids ++ Map.keys(owner))

    direct =
      from(b in "batches",
        where: b.organization_id == ^org and b.logistic_unit_id in ^all_ids,
        select: {b.logistic_unit_id, b.gtin, b.batch_no}
      )
      |> Repo.all()

    serials =
      from(s in "stock_serials",
        join: b in "batches",
        on: b.id == s.batch_id,
        where: s.organization_id == ^org and s.logistic_unit_id in ^all_ids,
        distinct: true,
        select: {s.logistic_unit_id, b.gtin, b.batch_no}
      )
      |> Repo.all()

    (direct ++ serials)
    |> Enum.map(fn {id, gtin, batch} -> {Map.get(owner, id, id), gtin, batch} end)
    |> group_rows()
  end

  defp return_keys(_org, []), do: %{}

  defp return_keys(org, ids) do
    from(i in "customer_return_items",
      join: p in "products",
      on: p.id == i.product_id,
      where: i.organization_id == ^org and i.customer_return_id in ^ids,
      select: {i.customer_return_id, p.gtin, i.batch_no}
    )
    |> Repo.all()
    |> group_rows()
  end

  # LGTIN classes carry the lot directly: urn:epc:class:lgtin:<prefix>.<item_ref>.<lot>
  defp payload_keys(payload) when is_map(payload) do
    lists = [payload["quantityList"], payload["childQuantityList"]]

    lists
    |> Enum.flat_map(&List.wrap/1)
    |> Enum.flat_map(fn
      %{"epcClass" => "urn:epc:class:lgtin:" <> rest} ->
        case String.split(rest, ".", parts: 3) do
          [prefix, item_ref, lot] -> [{gtin_from_parts(prefix, item_ref), URI.decode(lot)}]
          _ -> []
        end

      _ ->
        []
    end)
  end

  defp payload_keys(_payload), do: []

  defp gtin_from_parts(prefix, <<indicator::binary-size(1), item::binary>>) do
    body = indicator <> prefix <> item
    body <> check_digit(body)
  end

  defp gtin_from_parts(prefix, item), do: prefix <> item

  defp check_digit(body) do
    sum =
      body
      |> String.graphemes()
      |> Enum.reverse()
      |> Enum.with_index()
      |> Enum.reduce(0, fn {digit, index}, acc ->
        weight = if rem(index, 2) == 0, do: 3, else: 1
        acc + String.to_integer(digit) * weight
      end)

    Integer.to_string(rem(10 - rem(sum, 10), 10))
  rescue
    ArgumentError -> ""
  end

  defp batch_info(_org, []), do: %{}

  defp batch_info(org, keys) do
    gtins = keys |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    candidates = Enum.flat_map(gtins, &[&1, String.trim_leading(&1, "0")])

    names =
      from(p in "products",
        where: p.organization_id == ^org and p.gtin in ^candidates,
        select: {p.gtin, p.brand_name, p.generic_name}
      )
      |> Repo.all()
      |> Map.new(fn {gtin, brand, generic} -> {normalize(gtin), brand || generic} end)

    Map.new(keys, fn {gtin, _batch_no} = key ->
      {key, %{product_name: Map.get(names, gtin)}}
    end)
  end

  defp normalize(nil), do: nil

  defp normalize(gtin) when is_binary(gtin) do
    gtin = String.trim(gtin)
    if String.length(gtin) < 14, do: String.pad_leading(gtin, 14, "0"), else: gtin
  end

  defp blank?(value), do: is_nil(value) or (is_binary(value) and String.trim(value) == "")
end
