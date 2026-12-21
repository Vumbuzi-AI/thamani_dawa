defmodule ThamaniDawa.Manufacturing.ShipperRepack do
  @moduledoc """
  Moves serials from a minted manufacturer shipper into a new SSCC.

  GS1 `POST /unpack_shipper_sscc` mints the new shipper in the same call.
  The old SSCC stays on record, empty or with whatever was left. An unpack
  AggregationEvent DELETE is reported, then a packing ADD for the new SSCC.

  Pass `parties:` to give the new shipper a different origin and destination
  (a relocation): GS1 receives them as `from` and `to`, and the new SSCC is
  stored and reported with them. Without it the new shipper copies the
  source's parties.
  """

  use Ecto.Schema
  import Ecto.Query

  alias ThamaniDawa.{Authorization, Epcis, Organizations, Repo}
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.GS1.Sscc

  alias ThamaniDawa.Manufacturing.{
    AggregationSessionItem,
    PalletBoxScan,
    Serial,
    ShipperSscc,
    ShipmentItem,
    SsccBatch
  }

  schema "manufacturer_shipper_repacks" do
    field :request_key, Ecto.UUID
    field :reason, :string
    field :serials, {:array, :string}
    field :children, {:array, :map}
    field :status, :string, default: "pending"
    field :parties, :map
    belongs_to :organization, ThamaniDawa.Organizations.Organization
    belongs_to :source, ShipperSscc
    belongs_to :destination, ShipperSscc
    belongs_to :created_by, ThamaniDawa.Accounts.User
    timestamps(type: :utc_datetime)
  end

  def run(scope, source_id, serials, reason, opts \\ []) do
    parties = opts |> Keyword.get(:parties) |> normalize_parties()

    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper),
         :ok <- validate_parties(parties),
         {:ok, operation} <-
           reserve(scope, source_id, serials, String.trim(to_string(reason || "")), parties) do
      execute(operation)
    end
  end

  @party_keys ~w(from_gln from_company_name from_address to_gln to_company_name to_address)

  defp normalize_parties(nil), do: nil

  defp normalize_parties(%{} = parties) do
    Map.new(@party_keys, fn key ->
      value = Map.get(parties, key) || Map.get(parties, String.to_existing_atom(key))
      {key, value |> to_string() |> String.trim()}
    end)
  end

  defp validate_parties(nil), do: :ok

  defp validate_parties(%{"from_gln" => from, "to_gln" => to}) do
    cond do
      not gln?(from) or not gln?(to) -> {:error, :invalid_gln}
      from == to -> {:error, :same_party}
      true -> :ok
    end
  end

  # 13 digits with a valid GS1 mod-10 check digit.
  defp gln?(value), do: Regex.match?(~r/^\d{13}$/, value) and check_digit_ok?(value)

  defp check_digit_ok?(value) do
    digits = value |> String.graphemes() |> Enum.map(&String.to_integer/1)
    {body, [check]} = Enum.split(digits, 12)

    sum =
      body
      |> Enum.reverse()
      |> Enum.with_index()
      |> Enum.reduce(0, fn {d, i}, acc -> acc + d * if(rem(i, 2) == 0, do: 3, else: 1) end)

    rem(10 - rem(sum, 10), 10) == check
  end

  defp reserve(scope, source_id, serials, reason, parties) do
    Repo.transaction(fn ->
      source = lock_source(scope.organization_id, source_id)
      pending = pending_for(source.id)
      selected = selected_serials(serials)

      cond do
        reason == "" ->
          Repo.rollback(:reason_required)

        pending && pending.serials == selected_or_all(source, selected) ->
          pending

        pending ->
          Repo.rollback(:repack_pending)

        true ->
          eligible!(source)
          {chosen, children} = contents!(source, selected)

          Repo.insert!(%__MODULE__{
            organization_id: scope.organization_id,
            source_id: source.id,
            created_by_id: scope.user.id,
            request_key: Ecto.UUID.generate(),
            serials: chosen,
            children: children,
            reason: reason,
            parties: parties
          })
      end
    end)
  end

  defp execute(operation) do
    Repo.transaction(fn ->
      operation = Repo.get!(__MODULE__, operation.id)

      if operation.status == "completed" do
        Repo.get!(ShipperSscc, operation.destination_id)
      else
        source = lock_source(operation.organization_id, operation.source_id)
        eligible!(source)
        contents!(source, operation.serials)
        {unpack, prefix} = events!(operation, source)

        params =
          %{"sscc" => source.code, "serials" => operation.serials}
          |> put_gs1_parties(operation.parties)

        result =
          MemberApi.unpack_shipper_sscc(params,
            api_token: Organizations.gs1_api_key(source.organization_id),
            idempotency_key: operation.request_key,
            token_site: %{site_role: "manufacturer"}
          )

        case result do
          {:ok, body} -> complete!(operation, source, body, unpack, prefix)
          {:error, reason} -> Repo.rollback(reason)
        end
      end
    end)
  end

  defp put_gs1_parties(params, nil), do: params

  defp put_gs1_parties(params, parties) do
    Map.merge(params, %{
      "from" => %{"gln" => parties["from_gln"]},
      "to" => %{"gln" => parties["to_gln"]}
    })
  end

  defp pending_for(source_id) do
    Repo.one(from r in __MODULE__, where: r.source_id == ^source_id and r.status == "pending")
  end

  defp lock_source(org, id) do
    Repo.one(
      from s in ShipperSscc,
        where: s.organization_id == ^org and s.id == ^id,
        lock: "FOR UPDATE"
    ) || Repo.rollback(:not_found)
  end

  defp eligible!(source) do
    assigned =
      Repo.exists?(from i in ShipmentItem, where: i.manufacturer_shipper_sscc_id == ^source.id)

    claimed =
      Repo.exists?(from i in PalletBoxScan, where: i.manufacturer_shipper_sscc_id == ^source.id)

    captured =
      Repo.exists?(
        from i in AggregationSessionItem,
          join: session in assoc(i, :session),
          where:
            i.manufacturer_shipper_sscc_id == ^source.id and
              session.status not in ["completed", "cancelled"]
      )

    if (source.status != "completed" or source.manufacturer_pallet_id) || assigned || claimed ||
         captured,
       do: Repo.rollback(:shipper_in_use)
  end

  defp selected_serials(serials) do
    serials
    |> List.wrap()
    |> Enum.map(&to_string/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp selected_or_all(source, []), do: source_serials(source)
  defp selected_or_all(_source, selected), do: selected

  defp source_serials(source) do
    rows =
      Repo.all(
        from s in Serial,
          where:
            s.organization_id == ^source.organization_id and
              s.manufacturer_shipper_sscc_id == ^source.id,
          select: s.serial
      )

    ((source.packed_serials || []) ++ rows) |> Enum.uniq() |> Enum.sort()
  end

  defp contents!(source, selected) do
    rows =
      Repo.all(
        from s in Serial,
          where:
            s.organization_id == ^source.organization_id and
              s.manufacturer_shipper_sscc_id == ^source.id,
          preload: [:product],
          lock: "FOR UPDATE"
      )

    all = Enum.uniq((source.packed_serials || []) ++ Enum.map(rows, & &1.serial))
    chosen = if selected == [], do: Enum.sort(all), else: selected

    if chosen == [] or Enum.any?(chosen, &(&1 not in all)),
      do: Repo.rollback(:invalid_serials)

    children =
      Enum.map(chosen, fn serial ->
        row = Enum.find(rows, &(&1.serial == serial))
        gtin = if row, do: row.product && row.product.gtin, else: source.gtin
        if is_nil(gtin) or gtin == "", do: Repo.rollback(:contents_unavailable)
        %{"gtin" => gtin, "serial" => serial}
      end)

    {chosen, children}
  end

  defp events!(operation, source) do
    with {:ok, prefix} <- Epcis.company_prefix(source.organization_id),
         {:ok, unpack} <-
           Epcis.Event.unpack(%{
             event_id: Ecto.UUID.generate(),
             org_prefix: prefix,
             biz_location_gln: source.from_gln,
             parent_sscc: source.code,
             children: children(operation),
             event_time: DateTime.utc_now()
           }) do
      {unpack, prefix}
    else
      {:error, reason} -> Repo.rollback({:epcis_unbuildable, reason})
    end
  end

  defp children(operation),
    do: Enum.map(operation.children, &%{gtin: &1["gtin"], serial: &1["serial"]})

  defp complete!(operation, source, body, unpack, prefix) do
    code = body["sscc"]
    moved = Enum.sort(List.wrap(body["primary_serials"]))
    original = body["source_sscc"]

    if original != source.code or moved != operation.serials or code == source.code or
         not Sscc.valid?(code),
       do: Repo.rollback(:response_mismatch)

    now = DateTime.utc_now() |> DateTime.truncate(:second)

    rows =
      Repo.all(from s in Serial, where: s.manufacturer_shipper_sscc_id == ^source.id)

    remaining =
      Enum.uniq((source.packed_serials || []) ++ Enum.map(rows, & &1.serial)) -- operation.serials

    destination = persist_destination!(source, code, operation.serials, operation.parties, now)

    Repo.update_all(
      from(s in Serial,
        where: s.manufacturer_shipper_sscc_id == ^source.id and s.serial in ^operation.serials
      ),
      set: [manufacturer_shipper_sscc_id: destination.id, updated_at: now]
    )

    link_batches!(source, destination)

    source
    |> Ecto.Changeset.change(%{
      packed_serials: remaining,
      count_of_trade_items: length(remaining),
      status: if(remaining == [], do: "blocked", else: source.status),
      blocked_reason:
        if(remaining == [], do: "Emptied by unpack/repack", else: source.blocked_reason)
    })
    |> Repo.update!()

    report!(operation, source, destination, unpack, prefix, now)

    operation
    |> Ecto.Changeset.change(status: "completed", destination_id: destination.id)
    |> Repo.update!()

    destination
  end

  defp persist_destination!(source, code, serials, parties, now) do
    case Repo.get_by(ShipperSscc, organization_id: source.organization_id, code: code) do
      %ShipperSscc{} = existing ->
        existing

      nil ->
        attrs =
          source
          |> Map.from_struct()
          |> Map.take([
            :from_gln,
            :from_company_name,
            :from_address,
            :to_gln,
            :to_company_name,
            :to_address,
            :to_city,
            :to_country,
            :to_contact_name,
            :to_contact_phone,
            :gtin,
            :batch,
            :production_date,
            :expiry_date,
            :order_number,
            :manufacturer_batch_id
          ])
          |> Map.merge(%{
            code: code,
            packed_serials: serials,
            count_of_trade_items: length(serials),
            status: "completed",
            allocated_at: now,
            label_prepared_at: now,
            verified_at: now,
            completed_at: now,
            trackiq_status: "pending"
          })
          |> Map.merge(party_attrs(parties))

        %ShipperSscc{organization_id: source.organization_id}
        |> ShipperSscc.changeset(attrs)
        |> Repo.insert!()
    end
  end

  defp party_attrs(nil), do: %{}

  defp party_attrs(parties) do
    %{
      from_gln: parties["from_gln"],
      from_company_name: blank_to_nil(parties["from_company_name"]),
      from_address: blank_to_nil(parties["from_address"]),
      to_gln: parties["to_gln"],
      to_company_name: blank_to_nil(parties["to_company_name"]),
      to_address: blank_to_nil(parties["to_address"]),
      to_city: nil,
      to_country: nil,
      to_contact_name: nil,
      to_contact_phone: nil
    }
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp link_batches!(source, destination) do
    batch_ids =
      Repo.all(
        from s in Serial,
          where: s.manufacturer_shipper_sscc_id == ^destination.id,
          select: s.manufacturer_batch_id,
          distinct: true
      )

    batch_ids =
      if Enum.reject(batch_ids, &is_nil/1) == [] do
        Repo.all(
          from b in SsccBatch,
            where: b.manufacturer_shipper_sscc_id == ^source.id,
            select: b.manufacturer_batch_id
        )
      else
        batch_ids
      end

    for id <- Enum.uniq(batch_ids), not is_nil(id) do
      unless Repo.get_by(SsccBatch,
               manufacturer_shipper_sscc_id: destination.id,
               manufacturer_batch_id: id
             ) do
        Repo.insert!(%SsccBatch{
          manufacturer_shipper_sscc_id: destination.id,
          manufacturer_batch_id: id
        })
      end
    end
  end

  defp report!(operation, source, destination, unpack, prefix, now) do
    unless Repo.exists?(
             from e in OutboxEvent,
               where: e.source_type == "manufacturer_repack" and e.source_id == ^operation.id
           ) do
      packing =
        case Epcis.Event.packing(%{
               event_id: Ecto.UUID.generate(),
               org_prefix: prefix,
               biz_location_gln: destination.from_gln,
               parent_sscc: destination.code,
               children: children(operation),
               event_time: DateTime.add(now, 1, :second)
             }) do
          {:ok, event} -> event
          {:error, reason} -> Repo.rollback({:epcis_unbuildable, reason})
        end

      batch_id =
        Repo.one(
          from b in SsccBatch,
            where: b.manufacturer_shipper_sscc_id == ^destination.id,
            select: b.manufacturer_batch_id,
            limit: 1
        )

      common = %{
        organization_id: source.organization_id,
        participant_tier: "manufacturer",
        manufacturer_batch_id: batch_id
      }

      Epcis.Outbox.enqueue(
        Map.merge(common, %{
          event_type: "unpacking",
          source_type: "manufacturer_repack",
          source_id: operation.id,
          occurred_at: now,
          payload: unpack
        })
      )

      Epcis.Outbox.enqueue(
        Map.merge(common, %{
          event_type: "packing",
          source_type: "manufacturer_shipper_sscc",
          source_id: destination.id,
          occurred_at: DateTime.add(now, 1, :second),
          payload: packing
        })
      )
    end
  end
end
