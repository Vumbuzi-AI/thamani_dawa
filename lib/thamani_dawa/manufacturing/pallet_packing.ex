defmodule ThamaniDawa.Manufacturing.PalletPacking do
  @moduledoc """
  Manufacturer packer pallet drafts: owned drafts, exclusive shipper claims,
  and Save that mints a pallet SSCC.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Distributor.MobileUser
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.AggregationSession
  alias ThamaniDawa.Manufacturing.AggregationSessionItem
  alias ThamaniDawa.Manufacturing.Destination
  alias ThamaniDawa.Manufacturing.PalletBox
  alias ThamaniDawa.Manufacturing.PalletBoxScan
  alias ThamaniDawa.Manufacturing.PalletSite
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawa.Manufacturing.ShipmentItem
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  @doc false
  def claim_shipper(%Scope{} = scope, organization_id, box_id, raw, owner)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet) do
      claim_shipper(organization_id, box_id, raw, owner)
    end
  end

  @doc false
  def release_shipper(%Scope{} = scope, organization_id, box_id, raw, owner)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet) do
      release_shipper(organization_id, box_id, raw, owner)
    end
  end

  @doc false
  def set_destination(%Scope{} = scope, organization_id, box_id, to_gln, owner)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet) do
      set_destination(organization_id, box_id, to_gln, owner)
    end
  end

  @doc "Points a fresh draft at a destination that already has pallets from this site, even with no ready shippers left."
  def reopen_destination(%Scope{} = scope, organization_id, box_id, to_gln, owner)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet) do
      edit_draft(organization_id, box_id, owner, fn box, site ->
        choose_destination(organization_id, box, site, trim(to_gln), :reopen)
      end)
    end
  end

  @doc false
  def clear_pallet(%Scope{} = scope, organization_id, box_id, owner)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet) do
      clear_pallet(organization_id, box_id, owner)
    end
  end

  @doc false
  def save_pallet(%Scope{} = scope, organization_id, box_id, idempotency_key, po, owner)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet) do
      save_pallet(organization_id, box_id, idempotency_key, po, owner)
    end
  end

  def open_pallet(organization_id, owner) do
    with {:ok, site} <- PalletSite.resolve(organization_id, owner) do
      case existing_draft(organization_id, owner, site) do
        %PalletBox{} = box -> {:ok, :existing, box_payload(preload_box(box))}
        nil -> insert_draft(organization_id, owner, site)
      end
    end
  end

  @doc "Starts a new draft pallet for a web user, leaving any other draft untouched."
  def start_pallet(organization_id, {:user, %User{}} = owner) do
    with {:ok, site} <- PalletSite.resolve(organization_id, owner) do
      insert_draft(organization_id, owner, site)
    end
  end

  @doc "A web user's unfinished pallets at their current site, most recently touched first."
  def list_drafts(organization_id, owner) do
    case PalletSite.resolve(organization_id, owner) do
      {:ok, site} ->
        query = owned_query(PalletBox, organization_id, owner, site)

        drafts =
          Repo.all(
            from b in query,
              where: b.status == "draft",
              left_join: s in assoc(b, :scans),
              group_by: b.id,
              order_by: [desc: b.updated_at, desc: b.inserted_at],
              select: %{
                id: b.id,
                to_gln: b.to_gln,
                customer_id: b.customer_id,
                shipper_count: count(s.id),
                updated_at: b.updated_at
              }
          )

        names = local_destination_names(drafts)
        customers = customer_names(organization_id, drafts)

        Enum.map(drafts, fn draft ->
          draft
          |> Map.put(:to_name, Map.get(names, draft.to_gln))
          |> Map.put(:customer_name, Map.get(customers, draft.customer_id))
        end)

      {:error, _reason} ->
        []
    end
  end

  @doc "Deletes an unfinished pallet and releases its shippers."
  def discard_draft(organization_id, box_id, owner) do
    edit_draft(organization_id, box_id, owner, fn box, _site ->
      Repo.delete_all(
        from s in PalletBoxScan,
          where: s.box_id == ^box.id and s.organization_id == ^organization_id
      )

      Repo.delete!(box)
    end)
  end

  def get_pallet_box(organization_id, box_id, owner) do
    with {:ok, site} <- PalletSite.resolve(organization_id, owner),
         {:ok, box} <- fetch_owned_box(organization_id, owner, site, box_id) do
      {:ok, box_payload(box)}
    end
  end

  @doc "Groups loose pallet-eligible shippers at the packer's site by destination."
  def list_destination_groups(organization_id, owner, search \\ "") do
    with {:ok, site} <- PalletSite.resolve(organization_id, owner) do
      organization_id
      |> list_eligible_shippers(%PalletBox{site_id: site.id})
      |> Enum.group_by(&Destination.key/1)
      |> Enum.map(&destination_group/1)
      |> filter_destination_groups(search)
      |> Enum.sort_by(&{-&1.shipper_count, String.downcase(&1.name || "")})
    else
      {:error, _reason} -> []
    end
  end

  @doc """
  Sealed, loose shippers of one batch (by GTIN and batch number) that the
  owner can put on a pallet from their site, grouped by destination. Each
  group is `%{key, name, gln, address, shippers}`; only shippers sharing a
  destination can go on the same pallet.
  """
  def list_batch_pallet_candidates(organization_id, owner, gtin, batch_no) do
    case PalletSite.resolve(organization_id, owner) do
      {:ok, site} ->
        organization_id
        |> list_eligible_shippers(%PalletBox{site_id: site.id})
        |> Enum.filter(&(&1.gtin == gtin and &1.batch == batch_no))
        |> Enum.group_by(&Destination.key/1)
        |> Enum.map(fn {key, [first | _] = shippers} ->
          %{
            key: inspect(key),
            name:
              first.to_company_name || first.to_gln || first.to_address || "Unknown destination",
            gln: first.to_gln,
            address: first.to_address,
            shippers: Enum.sort_by(shippers, & &1.code)
          }
        end)
        |> Enum.sort_by(&{-length(&1.shippers), String.downcase(&1.name)})

      {:error, _reason} ->
        []
    end
  end

  @doc """
  Builds and saves a pallet from the given shipper SSCC ids in one step:
  starts a draft, claims every shipper, then mints the pallet SSCC. If any
  step fails the draft is discarded and the shippers stay loose.
  """
  def build_pallet(%Scope{} = scope, organization_id, owner, shipper_ids, po)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet),
         [_ | _] <- shipper_ids || {:error, :empty_pallet},
         shippers when shippers != [] <- fetch_shippers(organization_id, shipper_ids),
         {:ok, _status, box} <- start_pallet(organization_id, owner) do
      result =
        with :ok <- claim_all(organization_id, box.id, shippers, owner) do
          save_pallet(organization_id, box.id, Ecto.UUID.generate(), po || "", owner)
        end

      case result do
        {:ok, saved} ->
          {:ok, saved}

        {:error, reason} ->
          discard_draft(organization_id, box.id, owner)
          {:error, reason}
      end
    else
      [] -> {:error, :empty_pallet}
      {:error, reason} -> {:error, reason}
    end
  end

  defp fetch_shippers(organization_id, ids) do
    Repo.all(from s in ShipperSscc, where: s.organization_id == ^organization_id and s.id in ^ids)
  end

  defp claim_all(organization_id, box_id, shippers, owner) do
    Enum.reduce_while(shippers, :ok, fn shipper, :ok ->
      case claim_shipper(organization_id, box_id, shipper.code, owner) do
        {:ok, _status, _scan} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  @doc "Chooses the destination of an empty draft before any shipper is added."
  def set_destination(organization_id, box_id, to_gln, owner) do
    edit_draft(organization_id, box_id, owner, fn box, site ->
      choose_destination(organization_id, box, site, trim(to_gln))
    end)
  end

  @doc "Releases every shipper on a draft and unlocks its destination."
  def clear_pallet(organization_id, box_id, owner) do
    edit_draft(organization_id, box_id, owner, fn box, _site ->
      Repo.delete_all(
        from s in PalletBoxScan,
          where: s.box_id == ^box.id and s.organization_id == ^organization_id
      )

      box |> PalletBox.changeset(%{to_gln: nil}) |> Repo.update!()
    end)
  end

  defp edit_draft(organization_id, box_id, owner, edit) do
    with {:ok, site} <- PalletSite.resolve(organization_id, owner) do
      run_draft_edit(organization_id, owner, site, box_id, edit)
    end
  end

  defp run_draft_edit(organization_id, owner, site, box_id, edit) do
    transaction = draft_edit_transaction(organization_id, owner, site, box_id, edit)

    case Repo.transaction(transaction) do
      {:ok, _box} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp draft_edit_transaction(organization_id, owner, site, box_id, edit) do
    fn ->
      case lock_owned_draft(organization_id, owner, site, box_id) do
        {:ok, box} -> edit.(box, site)
        {:error, reason} -> Repo.rollback(reason)
      end
    end
  end

  defp choose_destination(organization_id, box, site, to_gln, mode \\ :ready) do
    customer_id = customer_id_for_gln(organization_id, to_gln, site.id)

    cond do
      box.scans != [] ->
        Repo.rollback(:destination_locked)

      to_gln == "" ->
        Repo.rollback(:no_shippers_for_destination)

      mode == :reopen and
          Manufacturing.list_route_pallets(organization_id, site.gln, to_gln) != [] ->
        box |> PalletBox.changeset(%{to_gln: to_gln, customer_id: customer_id}) |> Repo.update!()

      not ready_for_destination?(organization_id, site, to_gln) ->
        Repo.rollback(:no_shippers_for_destination)

      true ->
        box |> PalletBox.changeset(%{to_gln: to_gln, customer_id: customer_id}) |> Repo.update!()
    end
  end

  @doc "Whether any shipper at the owner's site is still ready to palletize for this destination."
  def ready_shippers?(organization_id, owner, to_gln) do
    case PalletSite.resolve(organization_id, owner) do
      {:ok, site} -> ready_for_destination?(organization_id, site, trim(to_gln))
      _ -> false
    end
  end

  defp ready_for_destination?(organization_id, site, to_gln) do
    draft = %PalletBox{site_id: site.id, to_gln: to_gln}
    list_eligible_shippers(organization_id, draft) != []
  end

  def claim_shipper(organization_id, box_id, raw, owner) do
    with {:ok, site} <- PalletSite.resolve(organization_id, owner),
         {:ok, code} <- Manufacturing.parse_sscc(raw),
         {:ok, shipper} <- fetch_shipper(organization_id, code) do
      commit_claim(organization_id, box_id, shipper, owner, site)
    end
  end

  defp commit_claim(organization_id, box_id, shipper, owner, site) do
    claim = fn -> claim_in_transaction(organization_id, box_id, shipper, owner, site) end

    case Repo.transaction(claim) do
      {:ok, {status, scan}} -> {:ok, status, scan}
      {:error, reason} -> {:error, reason}
    end
  end

  defp claim_in_transaction(organization_id, box_id, shipper, owner, site) do
    case lock_owned_draft(organization_id, owner, site, box_id) do
      {:ok, box} -> do_claim_shipper(box, shipper, organization_id, site)
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  def release_shipper(organization_id, box_id, raw, owner) do
    with {:ok, site} <- PalletSite.resolve(organization_id, owner),
         {:ok, code} <- Manufacturing.parse_sscc(raw),
         {:ok, box} <- fetch_owned_box(organization_id, owner, site, box_id),
         :ok <- ensure_editable(box) do
      commit_release(organization_id, box, code, owner)
    end
  end

  defp ensure_editable(%{status: "draft"}), do: :ok
  defp ensure_editable(_box), do: {:error, :not_editable}

  defp commit_release(organization_id, box, code, owner) do
    release = fn -> release_in_transaction(organization_id, box, code, owner) end

    case Repo.transaction(release) do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp release_in_transaction(organization_id, box, code, owner) do
    box = lock_box(box)

    case Enum.find(box.scans, &(&1.shipper_sscc.code == code)) do
      nil -> Repo.rollback(:not_found)
      scan -> delete_claim(organization_id, box, scan, owner)
    end
  end

  defp delete_claim(organization_id, box, scan, owner) do
    {count, _} =
      Repo.delete_all(
        from s in PalletBoxScan,
          where: s.id == ^scan.id and s.organization_id == ^organization_id
      )

    if count != 1, do: Repo.rollback(:not_found)

    clear_last_destination(box, owner)
    :ok
  end

  defp clear_last_destination(_box, {:user, _user}), do: :ok

  defp clear_last_destination(box, {:mobile_user, _user}) do
    if length(box.scans) == 1 and present?(box.to_gln) do
      box
      |> PalletBox.changeset(%{to_gln: nil, customer_id: nil})
      |> Repo.update!()
    end
  end

  def suggested_po(%PalletBox{} = box) do
    box
    |> box_scans()
    |> Enum.map(& &1.shipper_sscc)
    |> Manufacturing.suggested_po()
  end

  def save_pallet(organization_id, box_id, idempotency_key, po, owner) do
    key = trim(idempotency_key)
    po = if trim(po) == "", do: nil, else: trim(po)

    cond do
      key == "" ->
        {:error, :bad_request}

      true ->
        with {:ok, site} <- PalletSite.resolve(organization_id, owner) do
          commit_save(organization_id, box_id, key, po, owner, site)
        end
    end
  end

  defp commit_save(organization_id, box_id, key, po, owner, site) do
    save = fn -> save_in_transaction(organization_id, box_id, key, po, owner, site) end

    case Repo.transaction(save) do
      {:ok, payload} -> {:ok, payload}
      {:error, reason} -> {:error, reason}
    end
  end

  defp save_in_transaction(organization_id, box_id, key, po, owner, site) do
    case lock_owned_box(organization_id, owner, site, box_id) do
      {:ok, box} ->
        case do_save_pallet(organization_id, box, key, po, site) do
          {:ok, payload} -> payload
          {:error, reason} -> Repo.rollback(reason)
        end

      {:error, reason} ->
        Repo.rollback(reason)
    end
  end

  def list_eligible_shippers(organization_id, %PalletBox{} = box) do
    case Repo.get_by(Site, id: box.site_id, organization_id: organization_id) do
      %Site{gln: gln} when is_binary(gln) ->
        list_from_origin(organization_id, box, String.trim(gln))

      _no_origin ->
        []
    end
  end

  defp list_from_origin(organization_id, box, origin_gln) do
    query =
      organization_id
      |> eligible_query()
      |> where([s], fragment("btrim(?)", s.from_gln) == ^origin_gln)

    case first_box_shipper(box) do
      %ShipperSscc{} = reference ->
        key = Destination.key(reference)
        query |> Repo.all() |> Enum.filter(&(Destination.key(&1) == key))

      nil ->
        if present?(box.to_gln) do
          Repo.all(from s in query, where: s.to_gln == ^box.to_gln)
        else
          Repo.all(
            from s in query,
              where:
                (not is_nil(s.to_gln) and s.to_gln != "") or
                  (not is_nil(s.to_address) and s.to_address != "")
          )
        end
    end
  end

  defp eligible_query(organization_id) do
    from s in ShipperSscc,
      where: s.organization_id == ^organization_id,
      where: s.status == "completed",
      where: is_nil(s.manufacturer_pallet_id),
      where: s.id not in subquery(shipped_shipper_ids(organization_id)),
      where: s.id not in subquery(draft_claim_ids(organization_id)),
      where: s.id not in subquery(session_claim_ids(organization_id)),
      where:
        s.count_of_trade_items > 0 or
          fragment("coalesce(cardinality(?), 0) > 0", s.packed_serials),
      order_by: [desc: s.inserted_at, desc: s.id]
  end

  defp destination_group({_key, [first | _] = shippers}) do
    %{
      gln: first.to_gln,
      name: first.to_company_name || first.to_gln || first.to_address,
      address: first.to_address,
      city: first.to_city,
      country: first.to_country,
      shipper_count: length(shippers),
      unit_count: Enum.sum(Enum.map(shippers, &(&1.count_of_trade_items || 0))),
      shippers:
        Enum.map(shippers, fn shipper ->
          %{
            id: shipper.id,
            sscc: shipper.code,
            gtin: shipper.gtin,
            batch: shipper.batch,
            order_number: shipper.order_number,
            unit_count: shipper.count_of_trade_items || 0
          }
        end)
    }
  end

  defp filter_destination_groups(groups, search) do
    term = search |> to_string() |> String.trim() |> String.downcase()

    if term == "" do
      groups
    else
      Enum.filter(groups, fn group ->
        Enum.any?([group.name, group.gln, group.address, group.city, group.country], fn value ->
          String.contains?(String.downcase(value || ""), term)
        end)
      end)
    end
  end

  defp shipped_shipper_ids(organization_id) do
    from i in ShipmentItem,
      join: shipment in Shipment,
      on: shipment.id == i.manufacturer_shipment_id,
      where: shipment.organization_id == ^organization_id,
      select: i.manufacturer_shipper_sscc_id
  end

  defp draft_claim_ids(organization_id) do
    from scan in PalletBoxScan,
      join: draft in PalletBox,
      on: draft.id == scan.box_id,
      where:
        scan.organization_id == ^organization_id and
          draft.organization_id == ^organization_id and
          draft.status == "draft",
      select: scan.manufacturer_shipper_sscc_id
  end

  defp session_claim_ids(organization_id) do
    from item in AggregationSessionItem,
      join: session in AggregationSession,
      on: session.id == item.manufacturer_aggregation_session_id,
      where:
        session.organization_id == ^organization_id and
          session.session_type == "pallet" and
          session.status not in ["completed", "cancelled"],
      select: item.manufacturer_shipper_sscc_id
  end

  defp do_save_pallet(_organization_id, %PalletBox{status: "saved"} = box, _key, _po, _site) do
    {:ok, box_payload(preload_box(box))}
  end

  defp do_save_pallet(organization_id, %PalletBox{status: "draft"} = box, key, po, site) do
    scans = box_scans(box)
    shippers = Enum.map(scans, & &1.shipper_sscc)

    cond do
      box.idempotency_key not in [nil, key] ->
        {:error, :idempotency_conflict}

      shippers == [] ->
        {:error, :empty_pallet}

      true ->
        with :ok <- recheck_eligibility(organization_id, box, shippers, site),
             {:ok, parties, params} <-
               Manufacturing.pallet_context(organization_id, shippers, %{order_number: po}),
             {:ok, code} <-
               Manufacturing.mint_pallet_sscc(
                 shippers,
                 params,
                 Organizations.gs1_api_key(organization_id)
               ),
             :ok <- Organizations.invalidate_serialisation_balance(organization_id) do
          persist_saved_pallet(organization_id, box, shippers, parties, code, key, po, site)
        end
    end
  end

  defp recheck_eligibility(organization_id, box, shippers, site) do
    shippers
    |> Enum.find_value(fn shipper ->
      case Manufacturing.pallet_shipper_eligibility(
             organization_id,
             shipper,
             origin_gln: site.gln,
             destination_gln: box.to_gln,
             destination_shipper: first_box_shipper(box),
             draft_id: box.id
           ) do
        :ok -> nil
        {:error, reason} -> {:error, reason}
      end
    end) ||
      :ok
  end

  defp persist_saved_pallet(organization_id, box, shippers, parties, code, key, po, site) do
    box =
      if box.idempotency_key == nil do
        box
        |> PalletBox.changeset(%{idempotency_key: key})
        |> Repo.update!()
      else
        box
      end

    now = DateTime.utc_now() |> DateTime.truncate(:second)

    case Manufacturing.persist_pallet_from_shippers(
           organization_id,
           shippers,
           parties,
           code,
           %{
             status: "completed",
             allocated_at: now,
             label_prepared_at: now,
             verified_at: now,
             completed_at: now,
             trackiq_status: "pending",
             customer_id:
               box.customer_id || customer_id_for_gln(organization_id, box.to_gln, site.id),
             business_location_gln: site.gln
           }
         ) do
      {:ok, pallet} ->
        box
        |> PalletBox.changeset(%{
          status: "saved",
          idempotency_key: box.idempotency_key,
          order_number: po,
          manufacturer_pallet_id: pallet.id
        })
        |> Repo.update!()
        |> preload_box()
        |> box_payload()
        |> then(&{:ok, &1})

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp insert_draft(organization_id, owner, site) do
    result =
      organization_id
      |> new_box(owner)
      |> Map.put(:site_id, site.id)
      |> PalletBox.changeset(%{})
      |> Repo.insert()

    case result do
      {:ok, box} ->
        {:ok, :created, box_payload(preload_box(box))}

      {:error, %Ecto.Changeset{} = changeset} ->
        if Keyword.has_key?(changeset.errors, owner_constraint_key(owner)) do
          box = existing_draft(organization_id, owner, site)
          {:ok, :existing, box_payload(preload_box(box))}
        else
          {:error, changeset}
        end
    end
  end

  defp new_box(organization_id, {:mobile_user, %MobileUser{} = user}) do
    %PalletBox{organization_id: organization_id, mobile_user_id: user.id}
  end

  defp new_box(organization_id, {:user, %User{} = user}) do
    %PalletBox{organization_id: organization_id, user_id: user.id}
  end

  defp owner_constraint_key({:mobile_user, _user}), do: :mobile_user_id
  defp owner_constraint_key({:user, _user}), do: :user_id

  defp existing_draft(organization_id, owner, site) do
    query = owned_query(PalletBox, organization_id, owner, site)

    Repo.one(
      from b in query,
        where: b.status == "draft",
        order_by: [desc: b.updated_at, desc: b.inserted_at],
        limit: 1
    )
  end

  defp fetch_owned_box(organization_id, owner, site, box_id) do
    case parse_uuid(box_id) do
      {:ok, id} ->
        base_query = owned_query(PalletBox, organization_id, owner, site)

        query =
          base_query
          |> where([b], b.id == ^id)
          |> preload(scans: :shipper_sscc, pallet: [])

        case Repo.one(query) do
          %PalletBox{} = box -> {:ok, box}
          nil -> {:error, :not_found}
        end

      :error ->
        {:error, :not_found}
    end
  end

  defp lock_owned_box(organization_id, owner, site, box_id) do
    case parse_uuid(box_id) do
      {:ok, id} ->
        base_query = owned_query(PalletBox, organization_id, owner, site)

        query =
          base_query
          |> where([b], b.id == ^id)
          |> lock("FOR UPDATE")
          |> preload(scans: :shipper_sscc, pallet: [])

        case Repo.one(query) do
          %PalletBox{} = box -> {:ok, box}
          nil -> {:error, :not_found}
        end

      :error ->
        {:error, :not_found}
    end
  end

  defp lock_owned_draft(organization_id, owner, site, box_id) do
    with {:ok, box} <- lock_owned_box(organization_id, owner, site, box_id) do
      if box.status == "draft", do: {:ok, box}, else: {:error, :not_editable}
    end
  end

  defp lock_box(%PalletBox{} = box) do
    locked =
      Repo.one!(
        from b in PalletBox,
          where: b.id == ^box.id and b.organization_id == ^box.organization_id,
          lock: "FOR UPDATE"
      )

    preload_box(locked)
  end

  defp owned_query(schema, organization_id, {:mobile_user, %MobileUser{} = user}, site) do
    from b in schema,
      where:
        b.organization_id == ^organization_id and b.mobile_user_id == ^user.id and
          b.site_id == ^site.id
  end

  defp owned_query(schema, organization_id, {:user, %User{} = user}, site) do
    from b in schema,
      where:
        b.organization_id == ^organization_id and b.user_id == ^user.id and
          b.site_id == ^site.id
  end

  defp preload_box(%PalletBox{} = box) do
    Repo.preload(box, [scans: :shipper_sscc, pallet: []], force: true)
  end

  defp fetch_shipper(organization_id, code) do
    case Repo.get_by(ShipperSscc, organization_id: organization_id, code: code) do
      %ShipperSscc{} = shipper -> {:ok, shipper}
      nil -> {:error, :unknown_shipper}
    end
  end

  defp do_claim_shipper(box, shipper, organization_id, site) do
    case Enum.find(box.scans, &(&1.manufacturer_shipper_sscc_id == shipper.id)) do
      %PalletBoxScan{} = scan ->
        {:repeat, scan_payload(shipper, scan.claimed_at)}

      nil ->
        case Manufacturing.pallet_shipper_eligibility(
               organization_id,
               shipper,
               origin_gln: site.gln,
               destination_gln: box.to_gln,
               destination_shipper: first_box_shipper(box),
               draft_id: box.id
             ) do
          :ok -> insert_claim(box, shipper)
          {:error, reason} -> Repo.rollback(reason)
        end
    end
  end

  defp insert_claim(box, shipper) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    result =
      %PalletBoxScan{}
      |> PalletBoxScan.changeset(%{
        box_id: box.id,
        organization_id: box.organization_id,
        manufacturer_shipper_sscc_id: shipper.id,
        claimed_at: now
      })
      |> Repo.insert()

    case result do
      {:ok, _scan} ->
        unless present?(box.to_gln) do
          box
          |> PalletBox.changeset(%{
            to_gln: shipper.to_gln,
            customer_id: customer_id_for_gln(box.organization_id, shipper.to_gln, box.site_id)
          })
          |> Repo.update!()
        end

        {:created, scan_payload(shipper, now)}

      {:error, %Ecto.Changeset{} = changeset} ->
        if Keyword.has_key?(changeset.errors, :manufacturer_shipper_sscc_id),
          do: Repo.rollback(:already_claimed),
          else: Repo.rollback(changeset)
    end
  end

  defp first_box_shipper(%PalletBox{id: nil}), do: nil

  defp first_box_shipper(%PalletBox{organization_id: nil, scans: %Ecto.Association.NotLoaded{}}),
    do: nil

  defp first_box_shipper(%PalletBox{} = box) do
    case box_scans(box) do
      [%{shipper_sscc: %ShipperSscc{} = shipper} | _] -> shipper
      _ -> nil
    end
  end

  defp box_scans(%PalletBox{} = box) do
    if Ecto.assoc_loaded?(box.scans) do
      Enum.sort_by(box.scans, & &1.claimed_at, {:asc, DateTime})
    else
      Repo.all(
        from scan in PalletBoxScan,
          where: scan.box_id == ^box.id and scan.organization_id == ^box.organization_id,
          preload: :shipper_sscc,
          order_by: [asc: scan.claimed_at, asc: scan.id]
      )
    end
  end

  defp scan_payload(shipper, claimed_at) do
    %{
      sscc: shipper.code,
      gtin: shipper.gtin,
      batch_no: shipper.batch,
      count: shipper.count_of_trade_items,
      claimed_at: DateTime.to_iso8601(claimed_at)
    }
  end

  defp box_payload(%PalletBox{status: "saved"} = box) do
    pallet = box.pallet

    %{
      id: box.id,
      status: "saved",
      sscc: pallet && pallet.code,
      shipper_count: length(box.scans),
      order_number: pallet && pallet.order_number,
      from_gln: pallet && pallet.from_gln,
      from_name: pallet && pallet.from_company_name,
      to_gln: pallet && pallet.to_gln,
      to_name: pallet && pallet.to_company_name
    }
  end

  defp box_payload(%PalletBox{} = box) do
    scans = box_scans(box)
    shippers = Enum.map(scans, & &1.shipper_sscc)
    site = Repo.preload(box, :site).site

    %{
      id: box.id,
      status: "draft",
      from_gln: site && site.gln,
      from_name: site && site.name,
      to_gln: box.to_gln,
      to_name: destination_name(box.to_gln),
      customer_id: box.customer_id,
      customer_name: customer_name(box.customer_id),
      suggested_po: Manufacturing.suggested_po(shippers),
      shippers:
        Enum.map(scans, fn scan ->
          scan_payload(scan.shipper_sscc, scan.claimed_at)
        end)
    }
  end

  defp local_destination_names(drafts) do
    glns =
      drafts
      |> Enum.map(& &1.to_gln)
      |> Enum.filter(&present?/1)
      |> Enum.uniq()

    if glns == [] do
      %{}
    else
      Site
      |> where([s], s.gln in ^glns and s.is_active == true)
      |> select([s], {s.gln, s.name})
      |> Repo.all()
      |> Map.new()
    end
  end

  defp customer_id_for_gln(organization_id, gln, site_id) when is_binary(gln) do
    case Customers.get_by_gln(organization_id, String.trim(gln), site_id) do
      nil -> nil
      customer -> customer.id
    end
  end

  defp customer_id_for_gln(_organization_id, _gln, _site_id), do: nil

  defp customer_name(nil), do: nil

  defp customer_name(customer_id) do
    case Repo.get(ThamaniDawa.Customers.Customer, customer_id) do
      nil -> nil
      customer -> customer.name
    end
  end

  defp customer_names(_organization_id, []), do: %{}

  defp customer_names(organization_id, drafts) do
    ids = drafts |> Enum.map(& &1.customer_id) |> Enum.reject(&is_nil/1)

    ThamaniDawa.Customers.Customer
    |> where([c], c.organization_id == ^organization_id and c.id in ^ids)
    |> select([c], {c.id, c.name})
    |> Repo.all()
    |> Map.new()
  end

  defp destination_name(gln) when is_binary(gln) and gln != "" do
    case GlnLookup.resolve_party(gln) do
      {:ok, party} -> party.company
      _ -> nil
    end
  end

  defp destination_name(_gln), do: nil

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false

  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(_value), do: ""

  defp parse_uuid(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> :error
    end
  end

  defp parse_uuid(_id), do: :error
end
