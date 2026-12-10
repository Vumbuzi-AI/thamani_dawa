defmodule ThamaniDawa.Manufacturing.PalletLine do
  @moduledoc false

  import Ecto.Query

  require Logger

  alias ThamaniDawa.Manufacturing.AggregationSession
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Manufacturing.Product
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Repo

  @open_stages ~w(scanning awaiting_sscc awaiting_label_verification needs_attention)

  def current(organization_id) do
    case find_open(organization_id) || find_latest_completed(organization_id) do
      %AggregationSession{id: id} -> {:ok, payload(organization_id, id)}
      nil -> {:ok, nil}
    end
  end

  def open(organization_id) do
    result =
      case find_open(organization_id) do
        %AggregationSession{id: id} ->
          {:ok, payload(organization_id, id)}

        nil ->
          case Operations.start_pallet_session(organization_id, nil) do
            {:ok, session} -> {:ok, payload(organization_id, session.id)}
            {:error, :active_session_exists} -> resume(organization_id)
            other -> other
          end
      end

    Logger.info("pallet-line open org=#{organization_id} #{note(result)}")
    result
  end

  def get(organization_id, id) do
    with {:ok, id} <- parse_id(id),
         %AggregationSession{} <- Operations.get_session(organization_id, id) do
      {:ok, payload(organization_id, id)}
    else
      nil -> {:error, :pallet_not_found}
      other -> other
    end
  end

  def scan(organization_id, id, raw) do
    with {:ok, id} <- parse_id(id),
         {:ok, _} <-
           Operations.capture_shipper_scan(organization_id, id, raw,
             require_destination_gln: true
           ) do
      {:ok, payload(organization_id, id)}
    end
  end

  def mint(organization_id, id, order_number \\ nil) do
    result =
      with {:ok, id} <- parse_id(id),
           :ok <- require_destination_gln(organization_id, id),
           :ok <- finish_if_scanning(organization_id, id),
           {:ok, _} <- allocate(organization_id, id, order_number) do
        {:ok, payload(organization_id, id)}
      end

    Logger.info("pallet-line mint org=#{organization_id} id=#{id} #{note(result)}")
    result
  end

  def release(organization_id, id) do
    with {:ok, id} <- parse_id(id),
         {:ok, _} <- Operations.cancel_pallet_session(organization_id, id) do
      :ok
    end
  end

  def verify(organization_id, id, raw) do
    with {:ok, id} <- parse_id(id),
         {:ok, _} <- Operations.verify_pallet_parent(organization_id, id, raw) do
      {:ok, payload(organization_id, id)}
    end
  end

  defp resume(organization_id) do
    case find_open(organization_id) do
      %AggregationSession{id: id} -> {:ok, payload(organization_id, id)}
      nil -> {:error, :active_session_exists}
    end
  end

  defp require_destination_gln(organization_id, id) do
    case get(organization_id, id) do
      {:ok, %{shippers: []}} ->
        {:error, :no_shippers_captured}

      {:ok, %{to_gln: gln, shippers: shippers}} when is_binary(gln) and gln != "" ->
        if Enum.all?(shippers, &(&1.to_gln == gln)),
          do: :ok,
          else: {:error, :different_destination}

      {:ok, _pallet} ->
        {:error, :missing_destination}

      {:error, _reason} = error ->
        error
    end
  end

  defp finish_if_scanning(organization_id, id) do
    case Operations.get_session(organization_id, id) do
      %{status: "scanning"} ->
        case Operations.finish_pallet_loading(organization_id, id) do
          {:ok, _} -> :ok
          {:error, reason} -> {:error, reason}
        end

      %{status: "awaiting_sscc"} ->
        :ok

      nil ->
        {:error, :pallet_not_found}

      _ ->
        {:error, :not_actionable}
    end
  end

  defp allocate(organization_id, id, order_number) do
    attrs =
      if is_binary(order_number) and String.trim(order_number) != "" do
        %{order_number: order_number}
      else
        %{}
      end

    case Operations.allocate_pallet_sscc(organization_id, id, attrs) do
      {:ok, pallet} ->
        {:ok, pallet}

      {:error, {:invalid, message}} ->
        Logger.warning("pallet-line mint org=#{organization_id} id=#{id} gs1=#{inspect(message)}")

        reopen_scanning(organization_id, id)
        {:error, {:invalid, message}}

      other ->
        other
    end
  end

  defp reopen_scanning(organization_id, id) do
    Repo.update_all(
      from(s in AggregationSession,
        where:
          s.id == ^id and s.organization_id == ^organization_id and s.status == "awaiting_sscc" and
            is_nil(s.manufacturer_pallet_id)
      ),
      set: [status: "scanning", finished_loading_at: nil]
    )
  end

  defp find_open(organization_id) do
    Repo.one(
      from s in AggregationSession,
        where:
          s.organization_id == ^organization_id and s.session_type == "pallet" and
            s.status in ^@open_stages,
        order_by: [desc: s.id],
        limit: 1
    )
  end

  defp find_latest_completed(organization_id) do
    Repo.one(
      from s in AggregationSession,
        left_join: p in assoc(s, :pallet),
        where:
          s.organization_id == ^organization_id and s.session_type == "pallet" and
            s.status == "completed" and is_nil(p.shipped_at),
        order_by: [desc: s.id],
        limit: 1
    )
  end

  defp payload(organization_id, id) do
    session = Operations.get_session(organization_id, id)
    pallet = session.pallet
    party = pallet || first_shipper(session)

    %{
      id: to_string(session.id),
      pallet_id: pallet_id(pallet),
      stage: session.status,
      sscc: sscc_code(pallet, session),
      from_name: field(party, :from_company_name),
      from_gln: field(party, :from_gln),
      from_address: field(party, :from_address),
      to_name: field(party, :to_company_name),
      to_gln: field(party, :to_gln),
      to_address: field(party, :to_address),
      order_number: pallet_order(pallet) || order_number(session),
      shippers: shipper_rows(session)
    }
  end

  defp pallet_id(%{id: id}) when is_integer(id), do: to_string(id)
  defp pallet_id(_pallet), do: nil

  defp pallet_order(nil), do: nil

  defp pallet_order(pallet) do
    case pallet.order_number do
      number when is_binary(number) and number != "" -> number
      _ -> nil
    end
  end

  defp order_number(session) do
    Enum.find_value(session.items, fn item ->
      case item.shipper_sscc do
        %{order_number: number} when is_binary(number) and number != "" -> number
        _ -> nil
      end
    end)
  end

  defp first_shipper(session) do
    Enum.find_value(session.items, fn item -> item.shipper_sscc end)
  end

  defp shipper_rows(session) do
    shippers =
      Enum.flat_map(session.items, fn item ->
        case item.shipper_sscc do
          %{code: code} = shipper when is_binary(code) -> [shipper]
          _ -> []
        end
      end)

    names = product_names(session.organization_id, Enum.map(shippers, & &1.gtin))
    lines = product_lines(session.organization_id, Enum.map(shippers, & &1.id))

    Enum.map(shippers, fn shipper ->
      {count, products} = shipper_contents(shipper, names, lines)

      %{
        sscc: shipper.code,
        to_name: shipper.to_company_name,
        to_gln: shipper.to_gln,
        gtin: shipper.gtin,
        batch: shipper.batch,
        expiry_date: iso_date(shipper.expiry_date),
        production_date: iso_date(shipper.production_date),
        count: count,
        products: products
      }
    end)
  end

  defp shipper_contents(shipper, names, lines) do
    case Map.get(lines, shipper.id) do
      [_ | _] = groups ->
        {Enum.sum(Enum.map(groups, & &1.count)), product_entries(groups)}

      _ ->
        count = unit_count(shipper)
        name = name_for(names, shipper.gtin)
        products = if name, do: [%{name: name, count: count}], else: []
        {count, products}
    end
  end

  defp product_entries(groups) do
    Enum.flat_map(groups, fn group ->
      case group.name do
        name when is_binary(name) ->
          trimmed = String.trim(name)
          if trimmed == "", do: [], else: [%{name: trimmed, count: group.count}]

        _ ->
          []
      end
    end)
  end

  defp unit_count(%{count_of_trade_items: count}) when is_integer(count), do: count

  defp unit_count(%{packed_serials: serials}) when is_list(serials) and serials != [],
    do: length(serials)

  defp unit_count(_shipper), do: nil

  defp name_for(_names, gtin) when gtin in [nil, ""], do: nil

  defp name_for(names, gtin) when is_binary(gtin) do
    case Map.get(names, String.trim(gtin)) do
      name when is_binary(name) and name != "" -> name
      _ -> nil
    end
  end

  defp name_for(_names, _gtin), do: nil

  defp product_names(_organization_id, []), do: %{}

  defp product_names(organization_id, gtins) do
    gtins =
      gtins
      |> Enum.filter(&is_binary/1)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    if gtins == [] do
      %{}
    else
      Product
      |> where([p], p.organization_id == ^organization_id and p.gtin in ^gtins)
      |> select([p], {p.gtin, p.name})
      |> Repo.all()
      |> Enum.reduce(%{}, fn {gtin, name}, acc -> Map.put(acc, gtin, name) end)
    end
  end

  defp product_lines(_organization_id, []), do: %{}

  defp product_lines(organization_id, ids) do
    Serial
    |> join(:inner, [s], p in assoc(s, :product))
    |> where(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_shipper_sscc_id in ^ids and
        s.status not in ["damaged", "unused"]
    )
    |> group_by([s, p], [s.manufacturer_shipper_sscc_id, p.id, p.name])
    |> order_by([_s, p], asc: p.name)
    |> select([s, p], %{
      shipper_id: s.manufacturer_shipper_sscc_id,
      name: p.name,
      count: count(s.id)
    })
    |> Repo.all()
    |> Enum.group_by(& &1.shipper_id)
  end

  defp note({:ok, %{id: id, stage: stage, shippers: shippers, sscc: sscc}}) do
    "id=#{id} stage=#{stage} shippers=#{length(shippers)} sscc=#{sscc || "none"}"
  end

  defp note({:error, reason}), do: "failed #{inspect(reason)}"
  defp note(other), do: "failed #{inspect(other)}"

  defp sscc_code(%{code: code}, _session) when is_binary(code) and code != "", do: code

  defp sscc_code(_pallet, %{allocated_sscc: code}) when is_binary(code) and code != "", do: code

  defp sscc_code(_pallet, _session), do: nil

  defp field(nil, _key), do: nil
  defp field(party, key), do: Map.get(party, key)

  defp iso_date(%Date{} = date), do: Date.to_iso8601(date)
  defp iso_date(_), do: nil

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {parsed, ""} -> {:ok, parsed}
      _ -> {:error, :pallet_not_found}
    end
  end

  defp parse_id(_id), do: {:error, :pallet_not_found}
end
