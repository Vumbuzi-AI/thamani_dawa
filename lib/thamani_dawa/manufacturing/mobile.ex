defmodule ThamaniDawa.Manufacturing.Mobile do
  @moduledoc """
  Manufacturer packer-app operations: lot list, parties, draft boxes,
  exclusive serial claims, and Save that mints a shipper SSCC.
  """

  import Ecto.Query, warn: false

  require Logger

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.Destination
  alias ThamaniDawa.Manufacturing.PackBox
  alias ThamaniDawa.Manufacturing.PackBoxScan
  alias ThamaniDawa.Manufacturing.Product
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site

  def list_batches(organization_id, %MobileUser{} = mobile_user) do
    Manufacturing.reconcile_untracked_serials(organization_id)
    drafts = drafts_by_batch_id(organization_id, mobile_user.id)

    batches = local_batches(organization_id)
    batch_ids = Enum.map(batches, & &1.id)
    written_off = written_off_counts(organization_id, batch_ids)
    progress = Manufacturing.serial_progress_counts(organization_id, batch_ids)

    Enum.map(batches, &batch_payload(&1, drafts, written_off, progress, nil, :summary))
  end

  def get_batch(organization_id, id, %MobileUser{} = mobile_user) do
    with {:ok, batch} <- fetch_batch(organization_id, id) do
      batch = repair_issued(organization_id, batch)
      drafts = drafts_by_batch_id(organization_id, mobile_user.id)
      written_off = written_off_counts(organization_id, [batch.id])
      progress = Manufacturing.serial_progress_counts(organization_id, [batch.id])
      {:ok, batch_payload(batch, drafts, written_off, progress, mobile_user, :full)}
    end
  end

  def resolve_line(organization_id, raw, %MobileUser{} = mobile_user) when is_binary(raw) do
    raw = String.trim(raw)

    result =
      if raw == "" do
        {:error, :unreadable}
      else
        do_resolve_line(organization_id, raw, mobile_user)
      end

    Logger.info(
      "pack-line resolve org=#{organization_id} raw=#{inspect(String.slice(raw, 0, 48))} result=#{inspect(pack_line_result(result))}"
    )

    result
  end

  def resolve_line(_organization_id, _raw, _mobile_user), do: {:error, :bad_request}

  def search_glns(organization_id, query) do
    term = query |> to_string() |> String.trim()

    member_rows =
      if term == "" do
        organization = Organizations.get_organization!(organization_id)

        case Organizations.fetch_member_gln_rows(organization) do
          {:ok, rows} -> rows
          {:error, _reason} -> nil
        end
      end

    member_glns =
      if member_rows,
        do: member_rows |> Enum.map(&to_string(&1["gln"])) |> MapSet.new()

    origins =
      if term == "" do
        organization_id
        |> Sites.list_sites()
        |> Enum.filter(&(&1.is_active and Site.manufacturer?(&1) and is_binary(&1.gln)))
      else
        GlnLookup.search_origin(organization_id, term, 8)
      end
      |> Enum.map(fn site ->
        %{
          gln: site.gln,
          name: site.name,
          address: site.address,
          member_registered: if(member_glns, do: MapSet.member?(member_glns, site.gln))
        }
      end)

    # A member may have registered GLNs that have not yet been added as local
    # sites. They still need to be selectable as the shipper's origin.
    member_origins =
      Enum.map(member_rows || [], fn row ->
        %{
          gln: row["gln"],
          name: row["description"] || row["company"] || row["company_name"] || row["gln"],
          address: row["address"],
          member_registered: true
        }
      end)

    destinations =
      if String.length(term) < 2 do
        []
      else
        case GlnLookup.search_destination(Organizations.gs1_api_key(organization_id), term, 25) do
          {:ok, rows} ->
            Enum.map(rows, &%{gln: &1.gln, name: &1.company || &1.gln, address: &1.address})

          {:error, _} ->
            []
        end
      end

    (origins ++ member_origins ++ destinations)
    |> Enum.reject(&(&1.gln in [nil, ""]))
    |> Enum.uniq_by(& &1.gln)
  end

  def save_parties(organization_id, id, from_gln, %{} = to, %MobileUser{} = mobile_user) do
    from_gln = trim(from_gln)

    cond do
      not gln?(from_gln) ->
        {:error, :invalid_gln}

      not Destination.address?(address_attrs(to)) ->
        {:error, :invalid_destination}

      true ->
        with {:ok, batch} <- fetch_batch(organization_id, id) do
          attrs =
            to
            |> address_attrs()
            |> Map.merge(%{
              from_gln: from_gln,
              from_name: party_name(organization_id, from_gln, :from),
              to_gln: nil,
              to_name: Map.get(address_attrs(to), :to_company_name)
            })

          apply_parties(organization_id, batch, attrs, mobile_user)
        end
    end
  end

  def save_parties(organization_id, id, from_gln, to_gln, %MobileUser{} = mobile_user) do
    from_gln = trim(from_gln)
    to_gln = trim(to_gln)

    cond do
      not gln?(from_gln) or not gln?(to_gln) ->
        {:error, :invalid_gln}

      from_gln == to_gln ->
        {:error, :same_party}

      true ->
        with {:ok, batch} <- fetch_batch(organization_id, id) do
          update_parties(organization_id, batch, from_gln, to_gln, mobile_user)
        end
    end
  end

  defp update_parties(organization_id, batch, from_gln, to_gln, mobile_user) do
    attrs = %{
      from_gln: from_gln,
      from_name: party_name(organization_id, from_gln, :from),
      to_gln: to_gln,
      to_name: party_name(organization_id, to_gln, :to)
    }

    apply_parties(organization_id, batch, attrs, mobile_user)
  end

  defp address_attrs(to) do
    %{
      to_company_name: to_value(to, "company_name"),
      to_address: to_value(to, "address"),
      to_city: to_value(to, "city"),
      to_country: to_value(to, "country"),
      to_contact_name: to_value(to, "contact_name"),
      to_contact_phone: to_value(to, "contact_phone")
    }
  end

  defp to_value(to, key) do
    case Map.get(to, key) do
      value when is_binary(value) -> String.trim(value)
      _ -> nil
    end
  end

  defp apply_parties(organization_id, batch, attrs, mobile_user) do
    case batch |> Batch.parties_changeset(attrs) |> Repo.update() do
      {:ok, batch} ->
        refresh_draft_parties(organization_id, batch)
        get_batch(organization_id, batch.id, mobile_user)

      {:error, %Ecto.Changeset{} = changeset} ->
        parties_changeset_error(changeset)
    end
  end

  defp refresh_draft_parties(organization_id, %Batch{} = batch) do
    Repo.update_all(
      from(b in PackBox,
        where:
          b.organization_id == ^organization_id and b.manufacturer_batch_id == ^batch.id and
            b.status == "draft"
      ),
      set: [
        from_gln: batch.from_gln,
        from_name: batch.from_name,
        to_gln: batch.to_gln,
        to_name: batch.to_name || batch.to_company_name,
        updated_at: DateTime.utc_now() |> DateTime.truncate(:second)
      ]
    )
  end

  defp batch_completed?(organization_id, %Batch{} = batch) do
    not is_nil(batch.manufacturing_completed_at) or
      Repo.exists?(
        from b in Batch,
          where:
            b.id == ^batch.id and b.organization_id == ^organization_id and
              not is_nil(b.manufacturing_completed_at)
      )
  end

  defp ensure_batch_open!(organization_id, batch) do
    if batch_completed?(organization_id, batch), do: {:error, :batch_completed}, else: :ok
  end

  defp unavailable_serials?(organization_id, serials) do
    Repo.exists?(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.serial in ^serials and
            s.status != "available"
    )
  end

  def open_box(organization_id, id, %MobileUser{} = mobile_user) do
    result =
      with {:ok, batch} <- fetch_batch(organization_id, id),
           :ok <- ensure_batch_open!(organization_id, batch),
           :ok <- parties_present(batch, mobile_user),
           batch <- repair_issued(organization_id, batch),
           :ok <- ensure_loose_serials(batch, mobile_owner(mobile_user)) do
        case existing_draft(organization_id, mobile_owner(mobile_user), batch.id) do
          %PackBox{} = box ->
            {:ok, :existing, box_payload(preload_box(box))}

          nil ->
            insert_draft(
              organization_id,
              mobile_owner(mobile_user),
              batch,
              from_party(batch, mobile_user)
            )
        end
      end

    Logger.info(
      "pack-line open_box org=#{organization_id} batch=#{id} result=#{inspect(pack_line_result(result))}"
    )

    result
  end

  def get_box(organization_id, box_id, %MobileUser{} = mobile_user) do
    with {:ok, box} <- fetch_owned_box(organization_id, mobile_owner(mobile_user), box_id) do
      {:ok, box_payload(box)}
    end
  end

  def claim_scan(organization_id, box_id, raw, %MobileUser{} = mobile_user) do
    do_claim_scan(organization_id, mobile_owner(mobile_user), box_id, raw, "scan")
  end

  defp do_claim_scan(organization_id, owner, box_id, raw, source) do
    result =
      with {:ok, box} <- fetch_owned_draft(organization_id, owner, box_id),
           :ok <- ensure_batch_open!(organization_id, box.batch),
           {:ok, serial, parsed} <- resolve_serial(box, raw),
           :ok <- match_batch(box, parsed) do
        Logger.info(
          "pack-line claim box=#{box_id} box_batch=#{box.batch.id}/#{box.batch.batch_no} serial=#{inspect(serial)} parsed_gtin=#{inspect(parsed[:gtin])} parsed_batch=#{inspect(parsed[:batch_no])}"
        )

        case Enum.find(box.scans, &(&1.serial == serial)) do
          %PackBoxScan{} ->
            {:ok, :repeat, scan_payload(box, serial)}

          nil ->
            insert_new_claim(organization_id, box, serial, source)
        end
      end

    Logger.info(
      "pack-line claim_scan org=#{organization_id} box=#{box_id} result=#{inspect(pack_line_result(result))}"
    )

    result
  end

  def release_scan(organization_id, box_id, serial, %MobileUser{} = mobile_user) do
    serial = trim(serial)

    do_release_scan(organization_id, mobile_owner(mobile_user), box_id, serial)
  end

  defp do_release_scan(organization_id, owner, box_id, serial) do
    with {:ok, box} <- fetch_owned_box(organization_id, owner, box_id),
         :ok <- ensure_batch_open!(organization_id, box.batch) do
      delete_scan_if_editable(box, serial)
    end
  end

  defp delete_scan_if_editable(box, serial) do
    if box.status != "draft" do
      {:error, :not_editable}
    else
      delete_scan(box, serial)
    end
  end

  defp delete_scan(box, serial) do
    {count, _} =
      Repo.delete_all(
        from s in PackBoxScan,
          where: s.box_id == ^box.id and s.serial == ^serial
      )

    if count == 1, do: :ok, else: {:error, :not_found}
  end

  def save_box(organization_id, box_id, idempotency_key, %MobileUser{} = mobile_user) do
    idempotency_key = trim(idempotency_key)

    if idempotency_key == "" do
      {:error, :bad_request}
    else
      Repo.transaction(fn ->
        save_box_in_transaction(
          organization_id,
          mobile_owner(mobile_user),
          box_id,
          idempotency_key,
          &mint_shipper(organization_id, &1, &2, &3)
        )
      end)
    end
  end

  defp save_box_in_transaction(organization_id, owner, box_id, key, mint) do
    case lock_owned_box(organization_id, owner, box_id) do
      {:ok, box} ->
        case do_save_box(organization_id, box, key, mint) do
          {:ok, payload} -> payload
          {:error, reason} -> Repo.rollback(reason)
        end

      {:error, reason} ->
        Repo.rollback(reason)
    end
  end

  def open_web_box(%Scope{} = scope, batch_id, {_from_gln, _from_name} = from_party) do
    organization_id = scope.organization_id

    with {:ok, owner} <- web_owner(scope),
         {:ok, batch} <- fetch_batch(organization_id, batch_id),
         :ok <- ensure_batch_open!(organization_id, batch),
         :ok <- ensure_loose_serials(batch, owner) do
      case existing_draft(organization_id, owner, batch.id) do
        %PackBox{} = box -> {:ok, :existing, box_payload(preload_box(box))}
        nil -> insert_draft(organization_id, owner, batch, from_party)
      end
    end
  end

  def get_web_box(%Scope{} = scope, box_id) do
    with {:ok, owner} <- web_owner(scope),
         {:ok, box} <- fetch_owned_box(scope.organization_id, owner, box_id) do
      {:ok, box_payload(box)}
    end
  end

  def claim_web_scan(%Scope{} = scope, box_id, raw) when is_binary(raw) do
    with {:ok, owner} <- web_owner(scope) do
      do_claim_scan(scope.organization_id, owner, box_id, raw, "scan")
    end
  end

  def claim_web_scan(_scope, _box_id, _raw), do: {:error, :bad_request}

  def add_web_serial(%Scope{} = scope, box_id, serial) when is_binary(serial) do
    with {:ok, owner} <- web_owner(scope) do
      do_claim_scan(scope.organization_id, owner, box_id, serial, "manual")
    end
  end

  def add_web_serial(_scope, _box_id, _serial), do: {:error, :bad_request}

  def release_web_scan(%Scope{} = scope, box_id, serial) when is_binary(serial) do
    with {:ok, owner} <- web_owner(scope) do
      do_release_scan(scope.organization_id, owner, box_id, trim(serial))
    end
  end

  def release_web_scan(_scope, _box_id, _serial), do: {:error, :bad_request}

  def save_web_box(%Scope{} = scope, box_id, idempotency_key, %{} = attrs, opts \\ []) do
    idempotency_key = trim(idempotency_key)

    with {:ok, owner} <- web_owner(scope) do
      if idempotency_key == "" do
        {:error, :bad_request}
      else
        Repo.transaction(fn ->
          save_box_in_transaction(
            scope.organization_id,
            owner,
            box_id,
            idempotency_key,
            &mint_web_shipper(scope, &1, &2, &3, attrs, opts)
          )
        end)
      end
    end
  end

  defp web_owner(%Scope{user: %User{id: id}} = scope) do
    case Authorization.authorize(scope, :mfg_aggregate_shipper) do
      :ok -> {:ok, {:user, id}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp web_owner(_scope), do: {:error, :forbidden}

  defp mint_web_shipper(scope, box, serials, key, attrs, opts) do
    box = ensure_idempotency_key(box, key)
    batch = box.batch

    result =
      Manufacturing.pack_serials_into_shipper(
        scope,
        scope.organization_id,
        batch.product,
        batch,
        serials,
        attrs,
        Keyword.put(opts, :pack_box_id, box.id)
      )

    handle_shipper_result(box, result)
  end

  def claimed_serials(organization_id, gtin, batch_no)
      when is_binary(gtin) and is_binary(batch_no) do
    Repo.all(
      from s in PackBoxScan,
        join: b in PackBox,
        on: b.id == s.box_id,
        join: batch in Batch,
        on: batch.id == b.manufacturer_batch_id,
        join: p in Product,
        on: p.id == batch.manufacturer_product_id,
        where: s.organization_id == ^organization_id,
        where: p.gtin == ^gtin and batch.batch_no == ^batch_no,
        select: s.serial
    )
  end

  defp do_save_box(_organization_id, %PackBox{status: "saved"} = box, _key, _mint) do
    {:ok, box_payload(preload_box(box))}
  end

  defp do_save_box(organization_id, %PackBox{status: "draft"} = box, key, mint) do
    serials = Enum.map(box.scans, & &1.serial)

    cond do
      batch_completed?(organization_id, box.batch) ->
        {:error, :batch_completed}

      unavailable_serials?(organization_id, serials) ->
        {:error, :serial_not_available}

      serials == [] ->
        {:error, :empty_box}

      shipper_over_capacity?(box, serials) ->
        {:error, :shipper_full}

      box.idempotency_key not in [nil, key] ->
        {:error, :idempotency_conflict}

      true ->
        mint.(box, serials, key)
    end
  end

  defp mint_shipper(organization_id, box, serials, key) do
    box = ensure_idempotency_key(box, key)
    batch = box.batch

    attrs = with_party_details(organization_id, shipper_attrs(box, batch))

    result =
      Manufacturing.pack_serials_into_shipper(
        organization_id,
        batch.product,
        batch,
        serials,
        attrs,
        site_gln: attrs["from_gln"],
        dispatch: false,
        pack_box_id: box.id
      )

    handle_shipper_result(box, result)
  end

  defp ensure_idempotency_key(box, key) do
    if box.idempotency_key == key do
      box
    else
      box
      |> PackBox.changeset(%{idempotency_key: key})
      |> Repo.update!()
    end
  end

  defp shipper_attrs(box, batch) do
    fallback_gln = if Destination.address?(batch), do: "", else: box.to_gln

    Map.merge(shipper_address_attrs(batch), %{
      "from_gln" => present_or(batch.from_gln, box.from_gln),
      "from_company_name" => present_or(batch.from_name, box.from_name),
      "to_gln" => present_or(batch.to_gln, fallback_gln),
      "to_company_name" => batch.to_company_name || present_or(batch.to_name, box.to_name) || "",
      "order_number" => batch.order_number || ""
    })
  end

  defp shipper_address_attrs(batch) do
    Map.new(
      [:to_address, :to_city, :to_country, :to_contact_name, :to_contact_phone],
      &{Atom.to_string(&1), Map.get(batch, &1) || ""}
    )
  end

  defp with_party_details(organization_id, attrs) do
    {from_name, from_address} = origin_party(organization_id, blank_to_nil(attrs["from_gln"]))
    {to_name, to_address} = destination_party(organization_id, blank_to_nil(attrs["to_gln"]))

    attrs
    |> Map.put("from_company_name", present_or(attrs["from_company_name"], from_name))
    |> Map.put("from_address", present_or(attrs["from_address"], from_address))
    |> Map.put("to_company_name", present_or(attrs["to_company_name"], to_name || ""))
    |> Map.put("to_address", present_or(attrs["to_address"], to_address || ""))
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp present_or(value, _fallback) when is_binary(value) and value != "", do: value
  defp present_or(_value, fallback), do: fallback

  defp handle_shipper_result(box, result) do
    case result do
      {:ok, shipper} ->
        box
        |> PackBox.changeset(%{
          status: "saved",
          manufacturer_shipper_sscc_id: shipper.id
        })
        |> Repo.update!()
        |> preload_box()
        |> box_payload()
        |> then(&{:ok, &1})

      {:error, {:invalid, message}} ->
        Logger.warning("pack-line save_box rejected box=#{box.id} reason=#{inspect(message)}")
        {:error, {:gs1_rejected, message}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp do_resolve_line(organization_id, raw, mobile_user) do
    parsed =
      case GS1Decoder.parse(raw) do
        {:ok, map} -> map
        _ -> %{gtin: nil, batch_no: nil, serial: nil}
      end

    cond do
      present?(parsed[:serial]) ->
        lookup_unit(organization_id, parsed.serial, parsed[:gtin], mobile_user)

      present?(parsed[:batch_no]) or present?(parsed[:gtin]) ->
        match_lot_label(organization_id, parsed, mobile_user)

      true ->
        lookup_unit(organization_id, raw, nil, mobile_user)
    end
  end

  defp lookup_unit(organization_id, serial, gtin, mobile_user) do
    serial = String.trim(to_string(serial))
    needle = if present?(gtin), do: gtin_key(gtin)

    serial_rows =
      Repo.all(
        from s in Serial,
          where: s.organization_id == ^organization_id and s.serial == ^serial,
          preload: [:product, :batch]
      )

    rows =
      Enum.filter(serial_rows, fn row ->
        is_nil(needle) or gtin_key(row.product.gtin) == needle
      end)

    if Enum.any?(rows, &(&1.status != "available")),
      do: {:error, :serial_not_available},
      else: resolve_unit_rows(rows, organization_id, mobile_user)
  end

  defp resolve_unit_rows([%Serial{manufacturer_shipper_sscc_id: packed_id} | _], _org, _user)
       when not is_nil(packed_id),
       do: {:error, :not_unpacked}

  defp resolve_unit_rows([%Serial{} = row], organization_id, mobile_user),
    do: resolve_unit_row(row, organization_id, mobile_user)

  defp resolve_unit_rows([], _organization_id, _mobile_user), do: {:error, :unknown_lot}

  defp resolve_unit_rows(rows, organization_id, mobile_user) do
    rows
    |> Enum.filter(&is_nil(&1.manufacturer_shipper_sscc_id))
    |> resolve_unpacked_unit_rows(organization_id, mobile_user)
  end

  defp resolve_unpacked_unit_rows([%Serial{} = row], organization_id, mobile_user),
    do: resolve_unit_row(row, organization_id, mobile_user)

  defp resolve_unpacked_unit_rows([], _organization_id, _mobile_user), do: {:error, :not_unpacked}

  defp resolve_unpacked_unit_rows(_rows, _organization_id, _mobile_user),
    do: {:error, :unknown_lot}

  defp resolve_unit_row(row, organization_id, mobile_user) do
    with {:ok, batch} <- get_batch(organization_id, row.manufacturer_batch_id, mobile_user) do
      {:ok, %{batch: batch, serial: row.serial}}
    end
  end

  defp match_lot_label(organization_id, parsed, mobile_user) do
    hits =
      organization_id
      |> list_batches(mobile_user)
      |> Enum.filter(&lot_hit?(&1, parsed))
      |> Enum.sort_by(&{&1.unpacked_count, &1.packed_count}, :desc)

    case hits do
      [] ->
        {:error, :unknown_lot}

      [hit | _] ->
        with {:ok, batch} <- get_batch(organization_id, hit.id, mobile_user) do
          {:ok, %{batch: batch, serial: nil}}
        end
    end
  end

  defp lot_hit?(row, parsed) do
    batch_ok =
      not present?(parsed[:batch_no]) or
        String.downcase(row.batch_no) == String.downcase(parsed.batch_no)

    gtin_ok = not present?(parsed[:gtin]) or gtin_key(row.gtin) == gtin_key(parsed.gtin)
    batch_ok and gtin_ok
  end

  defp gtin_key(value) when is_binary(value) do
    value |> String.replace(~r/\D/, "") |> String.pad_leading(14, "0")
  end

  defp gtin_key(_), do: ""

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_), do: false

  defp local_batches(organization_id) do
    Repo.all(
      from b in Batch,
        join: p in assoc(b, :product),
        where:
          b.organization_id == ^organization_id and
            not coalesce(b.shipper_labels_requested, false),
        order_by: [desc: b.inserted_at, desc: b.id],
        preload: [product: p]
    )
  end

  defp written_off_counts(_organization_id, []), do: %{}

  defp written_off_counts(organization_id, batch_ids) do
    Repo.all(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.manufacturer_batch_id in ^batch_ids and
            is_nil(s.manufacturer_shipper_sscc_id) and s.status in ["damaged", "unused"],
        group_by: s.manufacturer_batch_id,
        select: {s.manufacturer_batch_id, count(s.id)}
    )
    |> Map.new()
  end

  defp loose_count(issued, packed, written_off) do
    max(issued - packed - written_off, 0)
  end

  defp batch_payload(batch, drafts, written_off, progress, mobile_user, detail) do
    product = batch.product
    open_box_id = drafts |> Map.get(batch.id) |> then(&(&1 && &1.id))
    %{issued: issued, packed: packed} = Map.get(progress, batch.id, %{issued: 0, packed: 0})
    unpacked = loose_count(issued, packed, Map.get(written_off, batch.id, 0))

    summary = %{
      id: to_string(batch.id),
      product_name: product.name,
      gtin: product.gtin,
      batch_no: batch.batch_no,
      expiry_date: expiry(batch.expiry_date),
      unpacked_count: unpacked,
      packed_count: packed,
      packs_per_shipper: batch.packs_per_shipper,
      open_box_id: open_box_id && to_string(open_box_id)
    }

    if detail == :full do
      {from_gln, from_name} = from_party(batch, mobile_user)

      Map.merge(summary, %{
        from_gln: from_gln,
        from_name: from_name,
        to_gln: batch.to_gln,
        to_name: batch.to_name || batch.to_company_name,
        to: destination_payload(batch)
      })
    else
      summary
    end
  end

  defp from_party(%Batch{from_gln: from_gln} = batch, _mobile_user)
       when is_binary(from_gln) and from_gln != "" do
    {batch.from_gln, batch.from_name}
  end

  defp from_party(_batch, %MobileUser{site: %{gln: gln, name: name}})
       when is_binary(gln) and gln != "" do
    {gln, name}
  end

  defp from_party(_batch, _mobile_user), do: {nil, nil}

  defp drafts_by_batch_id(organization_id, mobile_user_id) do
    rows =
      Repo.all(
        from b in PackBox,
          where:
            b.organization_id == ^organization_id and b.mobile_user_id == ^mobile_user_id and
              b.status == "draft"
      )

    Map.new(rows, &{&1.manufacturer_batch_id, &1})
  end

  defp repair_issued(organization_id, batch) do
    Manufacturing.reconcile_untracked_serials(organization_id)
    batch = Repo.preload(Repo.get!(Batch, batch.id), :product)

    if batch.issued_count > 0 do
      batch
    else
      _ = Manufacturing.sync_issued_serials(organization_id, batch.product, batch)
      Repo.preload(Repo.get!(Batch, batch.id), :product)
    end
  end

  defp ensure_loose_serials(batch, owner) do
    if existing_draft(batch.organization_id, owner, batch.id) do
      :ok
    else
      written_off = written_off_counts(batch.organization_id, [batch.id])

      %{issued: issued, packed: packed} =
        batch.organization_id
        |> Manufacturing.serial_progress_counts([batch.id])
        |> Map.get(batch.id, %{issued: 0, packed: 0})

      if loose_count(issued, packed, Map.get(written_off, batch.id, 0)) > 0,
        do: :ok,
        else: {:error, :no_unpacked}
    end
  end

  defp parties_present(%Batch{from_gln: from, to_gln: to}, _mobile_user)
       when is_binary(from) and from != "" and is_binary(to) and to != "" do
    :ok
  end

  defp parties_present(%Batch{from_gln: from} = batch, mobile_user) do
    cond do
      not Destination.address?(batch) ->
        parties_present_without_address(batch, mobile_user)

      is_binary(from) and from != "" ->
        :ok

      true ->
        {from_gln, _} = from_party(batch, mobile_user)
        if gln?(from_gln), do: :ok, else: {:error, :parties_required}
    end
  end

  defp parties_present_without_address(%Batch{to_gln: to} = batch, %MobileUser{} = mobile_user)
       when is_binary(to) and to != "" do
    {from_gln, _} = from_party(batch, mobile_user)
    if gln?(from_gln), do: :ok, else: {:error, :parties_required}
  end

  defp parties_present_without_address(_batch, _mobile_user), do: {:error, :parties_required}

  defp existing_draft(organization_id, owner, batch_id) do
    Repo.one(
      from b in owned_boxes(organization_id, owner),
        where: b.manufacturer_batch_id == ^batch_id and b.status == "draft",
        preload: [scans: [], batch: :product, shipper_sscc: []]
    )
  end

  defp mobile_owner(%MobileUser{id: id}), do: {:mobile_user, id}

  defp owned_boxes(organization_id, {:mobile_user, id}) do
    from b in PackBox, where: b.organization_id == ^organization_id and b.mobile_user_id == ^id
  end

  defp owned_boxes(organization_id, {:user, id}) do
    from b in PackBox, where: b.organization_id == ^organization_id and b.user_id == ^id
  end

  defp new_box(organization_id, {:mobile_user, id}, batch) do
    %PackBox{
      organization_id: organization_id,
      mobile_user_id: id,
      manufacturer_batch_id: batch.id
    }
  end

  defp new_box(organization_id, {:user, id}, batch) do
    %PackBox{organization_id: organization_id, user_id: id, manufacturer_batch_id: batch.id}
  end

  defp owner_constraint_key({:mobile_user, _id}), do: :mobile_user_id
  defp owner_constraint_key({:user, _id}), do: :user_id

  defp insert_draft(organization_id, owner, batch, {from_gln, from_name}) do
    attrs = %{
      from_gln: from_gln,
      from_name: from_name,
      to_gln: batch.to_gln,
      to_name: batch.to_name
    }

    result =
      organization_id
      |> new_box(owner, batch)
      |> PackBox.changeset(attrs)
      |> Repo.insert()

    case result do
      {:ok, box} ->
        {:ok, :created, box_payload(preload_box(box))}

      {:error, %Ecto.Changeset{} = changeset} ->
        if Keyword.has_key?(changeset.errors, owner_constraint_key(owner)) do
          box = existing_draft(organization_id, owner, batch.id)
          {:ok, :existing, box_payload(preload_box(box))}
        else
          {:error, changeset}
        end
    end
  end

  defp fetch_batch(organization_id, id) do
    case parse_int(id) do
      {:ok, parsed} ->
        case Repo.get_by(Batch, id: parsed, organization_id: organization_id) do
          %Batch{shipper_labels_requested: true} -> {:error, :prepacked_batch}
          %Batch{} = batch -> {:ok, Repo.preload(batch, :product)}
          nil -> {:error, :not_found}
        end

      :error ->
        {:error, :not_found}
    end
  end

  defp fetch_owned_box(organization_id, owner, box_id) do
    case parse_uuid(box_id) do
      {:ok, id} ->
        query =
          from b in owned_boxes(organization_id, owner),
            where: b.id == ^id,
            preload: [scans: [], batch: :product, shipper_sscc: []]

        case Repo.one(query) do
          %PackBox{} = box -> {:ok, box}
          nil -> {:error, :not_found}
        end

      :error ->
        {:error, :not_found}
    end
  end

  defp fetch_owned_draft(organization_id, owner, box_id) do
    with {:ok, box} <- fetch_owned_box(organization_id, owner, box_id) do
      if box.status == "draft", do: {:ok, box}, else: {:error, :not_editable}
    end
  end

  defp lock_owned_box(organization_id, owner, box_id) do
    case parse_uuid(box_id) do
      {:ok, id} ->
        query =
          from b in owned_boxes(organization_id, owner),
            where: b.id == ^id,
            lock: "FOR UPDATE",
            preload: [scans: [], batch: :product, shipper_sscc: []]

        case Repo.one(query) do
          %PackBox{} = box -> {:ok, box}
          nil -> {:error, :not_found}
        end

      :error ->
        {:error, :not_found}
    end
  end

  defp preload_box(%PackBox{} = box) do
    Repo.preload(box, [:scans, :shipper_sscc, batch: :product], force: true)
  end

  defp resolve_serial(box, raw) do
    raw = trim(raw)

    case GS1Decoder.parse(raw) do
      {:ok, parsed} when is_binary(parsed.serial) and parsed.serial != "" ->
        {:ok, parsed.serial, parsed}

      _ ->
        if typed_serial?(box, raw) do
          {:ok, raw, %{serial: raw, gtin: nil, batch_no: nil}}
        else
          {:error, :unreadable}
        end
    end
  end

  defp match_batch(box, parsed) do
    product = box.batch.product

    cond do
      present?(parsed[:gtin]) and gtin_key(parsed.gtin) != gtin_key(product.gtin) ->
        Logger.warning(
          "pack-line match_batch gtin box=#{product.gtin} scanned=#{inspect(parsed.gtin)}"
        )

        {:error, :wrong_batch}

      present?(parsed[:batch_no]) and not same_batch_no?(parsed.batch_no, box.batch.batch_no) ->
        Logger.warning(
          "pack-line match_batch lot box=#{box.batch.batch_no} scanned=#{inspect(parsed.batch_no)}"
        )

        {:error, :wrong_batch}

      true ->
        :ok
    end
  end

  defp same_batch_no?(left, right) do
    String.downcase(String.trim(to_string(left))) ==
      String.downcase(String.trim(to_string(right)))
  end

  defp pack_line_result({:error, reason}), do: {:error, reason}
  defp pack_line_result({:ok, :existing, _}), do: {:ok, :existing}
  defp pack_line_result({:ok, :created, _}), do: {:ok, :created}
  defp pack_line_result({:ok, :repeat, _}), do: {:ok, :repeat}

  defp pack_line_result({:ok, %{batch: batch, serial: serial}}),
    do: {:ok, %{batch_id: batch[:id], serial: serial}}

  defp ensure_unpacked(_organization_id, box, serial) do
    product = box.batch.product

    case Repo.get_by(Serial,
           organization_id: box.organization_id,
           manufacturer_product_id: product.id,
           serial: serial
         ) do
      %Serial{status: status} when status != "available" ->
        {:error, :serial_not_available}

      %Serial{manufacturer_batch_id: batch_id, manufacturer_shipper_sscc_id: nil} ->
        if batch_id == box.batch.id, do: :ok, else: {:error, :wrong_batch}

      %Serial{manufacturer_shipper_sscc_id: packed_id} when not is_nil(packed_id) ->
        {:error, :not_unpacked}

      nil ->
        ensure_unpacked_gs1(box, serial)
    end
  end

  defp ensure_unpacked_gs1(box, serial) do
    product = box.batch.product

    case Manufacturing.fetch_unpacked_serials(
           box.organization_id,
           product.gtin,
           box.batch.batch_no,
           exclude_draft_claims: false
         ) do
      {:ok, serials} ->
        if serial in serials, do: :ok, else: {:error, :unknown_serial}

      {:error, _} ->
        {:error, :unavailable}
    end
  end

  defp typed_serial?(box, raw) do
    local =
      Repo.exists?(
        from s in Serial,
          where:
            s.manufacturer_batch_id == ^box.batch.id and s.serial == ^raw and
              s.status == "available" and
              is_nil(s.manufacturer_shipper_sscc_id)
      )

    local or
      case Manufacturing.fetch_unpacked_serials(
             box.organization_id,
             box.batch.product.gtin,
             box.batch.batch_no,
             exclude_draft_claims: false
           ) do
        {:ok, serials} -> raw in serials
        {:error, _} -> false
      end
  end

  defp ensure_shipper_room(box) do
    if over_capacity?(box, length(box.scans) + 1), do: {:error, :shipper_full}, else: :ok
  end

  defp shipper_over_capacity?(box, serials) do
    over_capacity?(box, length(serials))
  end

  defp over_capacity?(box, count) do
    case box.batch.packs_per_shipper do
      n when is_integer(n) and n > 0 -> count > n
      _ -> false
    end
  end

  defp insert_new_claim(organization_id, box, serial, source) do
    with :ok <- ensure_unpacked(organization_id, box, serial),
         :ok <- ensure_shipper_room(box) do
      insert_claim(box, serial, source)
    end
  end

  defp insert_claim(box, serial, source) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    result =
      %PackBoxScan{source: source}
      |> PackBoxScan.changeset(%{
        box_id: box.id,
        organization_id: box.organization_id,
        manufacturer_product_id: box.batch.manufacturer_product_id,
        serial: serial,
        claimed_at: now
      })
      |> Repo.insert()

    case result do
      {:ok, _scan} ->
        {:ok, :created, scan_payload(box, serial)}

      {:error, %Ecto.Changeset{} = changeset} ->
        if Keyword.has_key?(changeset.errors, :organization_id) or
             Keyword.has_key?(changeset.errors, :serial) do
          {:error, :already_claimed}
        else
          {:error, changeset}
        end
    end
  end

  defp scan_payload(box, serial) do
    %{
      serial: serial,
      gtin: box.batch.product.gtin,
      batch_no: box.batch.batch_no
    }
  end

  defp box_payload(%PackBox{status: "saved"} = box) do
    shipper = box.shipper_sscc
    batch = box.batch
    product = batch.product

    %{
      id: box.id,
      status: "saved",
      sscc: shipper && shipper.code,
      count: (shipper && shipper.count_of_trade_items) || length(box.scans),
      product_name: product.name,
      gtin: label_text(shipper && shipper.gtin) || product.gtin,
      batch_no: label_text(shipper && shipper.batch) || batch.batch_no,
      expiry_date: expiry((shipper && shipper.expiry_date) || batch.expiry_date),
      production_date: expiry((shipper && shipper.production_date) || batch.production_date),
      order_number: label_text(shipper && shipper.order_number) || label_text(batch.order_number),
      from_gln: label_text(shipper && shipper.from_gln) || label_text(box.from_gln),
      from_name: label_text(shipper && shipper.from_company_name) || label_text(box.from_name),
      from_address: label_text(shipper && shipper.from_address) || label_text(batch.from_address),
      to_gln: label_text(shipper && shipper.to_gln) || label_text(box.to_gln),
      to_name: label_text(shipper && shipper.to_company_name) || label_text(box.to_name),
      to_address: label_text(shipper && shipper.to_address) || label_text(batch.to_address)
    }
  end

  defp box_payload(%PackBox{} = box) do
    %{
      id: box.id,
      batch_id: to_string(box.manufacturer_batch_id),
      status: "draft",
      serials:
        box.scans
        |> Enum.sort_by(& &1.claimed_at, {:asc, DateTime})
        |> Enum.map(
          &%{
            serial: &1.serial,
            source: &1.source,
            claimed_at: DateTime.to_iso8601(&1.claimed_at)
          }
        )
    }
  end

  defp origin_party(organization_id, gln) when is_binary(gln) do
    case GlnLookup.resolve_origin(organization_id, gln) do
      {:ok, party} -> {party.company, party.address}
      _ -> destination_party(organization_id, gln)
    end
  end

  defp origin_party(_organization_id, _gln), do: {nil, nil}

  defp destination_party(organization_id, gln) when is_binary(gln) do
    case GlnLookup.resolve_destination(Organizations.gs1_api_key(organization_id), gln) do
      {:ok, party} ->
        {party.company, party.address}

      _ ->
        case GlnLookup.resolve_party(gln) do
          {:ok, party} -> {party.company, party.address}
          _ -> {nil, nil}
        end
    end
  end

  defp destination_party(_organization_id, _gln), do: {nil, nil}

  defp party_name(organization_id, gln, :from) do
    case GlnLookup.resolve_origin(organization_id, gln) do
      {:ok, party} -> party.company
      _ -> party_name(organization_id, gln, :to)
    end
  end

  defp party_name(_organization_id, gln, :to) do
    case GlnLookup.resolve_party(gln) do
      {:ok, party} -> party.company
      _ -> nil
    end
  end

  defp destination_payload(batch) do
    if Destination.address?(batch) do
      %{
        company_name: batch.to_company_name,
        address: batch.to_address,
        city: batch.to_city,
        country: batch.to_country,
        contact_name: batch.to_contact_name,
        contact_phone: batch.to_contact_phone
      }
    end
  end

  defp parties_changeset_error(changeset) do
    if Keyword.has_key?(changeset.errors, :from_gln) or
         Keyword.has_key?(changeset.errors, :to_gln) do
      if same_party_error?(changeset), do: {:error, :same_party}, else: {:error, :invalid_gln}
    else
      {:error, changeset}
    end
  end

  defp same_party_error?(changeset) do
    Enum.any?(changeset.errors, fn {_field, {message, _}} ->
      is_binary(message) and String.contains?(message, "different")
    end)
  end

  defp gln?(value), do: is_binary(value) and Regex.match?(~r/^\d{13}$/, value)

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(_value), do: ""

  defp expiry(%Date{} = date), do: Date.to_iso8601(date)
  defp expiry(_), do: nil

  defp label_text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp label_text(_value), do: nil

  defp parse_int(id) when is_integer(id), do: {:ok, id}

  defp parse_int(id) when is_binary(id) do
    case Integer.parse(id) do
      {int, ""} -> {:ok, int}
      _ -> :error
    end
  end

  defp parse_int(_id), do: :error

  defp parse_uuid(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> :error
    end
  end

  defp parse_uuid(_id), do: :error
end
