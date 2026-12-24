defmodule ThamaniDawa.Distributor do
  @moduledoc """
  The distributor shipment workflow (the ErpLive "Healthcare Distributor"
  flow).

  A distributor does not generate codes up front. Instead:

    1. A portal administrator creates a **draft** shipment: order number,
       origin GLN (one of the organization's own sites) and destination GLN
       (resolved live — another organization's site on this platform, or
       any GS1-registered company).
    2. A **mobile app user** finds the draft by order number, claims it,
       groups physical units into **shippers** (cases) by scanning their GS1
       DataMatrix codes, and **submits** it — which reserves every scanned
       serial so no other shipment can claim it. Every scanned unit must
       resolve to a received batch (`batch_id`); unknown serials can be
       recorded while packing but cannot be submitted.
    3. By default, the administrator reviews the shipment and either **approves** it —
       charging the serialisation allowance, issuing one SSCC per shipper,
       and depleting `remaining_quantity` on each scanned unit's batch —
       or **rejects** it with a reason, releasing the reserved units. A
       rejected shipment can be **reopened** as a draft and resubmitted.
       Approval asks the GS1 member API to mint one SSCC per shipper. An
       organization may instead enable automatic approval after mobile submit.

  Stock depletes from scanned units at approval (truth-based): items are
  grouped by `batch_id`, each batch is decremented by its scanned count, and
  a batch whose remaining quantity hits zero moves to `:dispatch`. There is
  no planned-vs-packed reconciliation and no picker-facing pick list.
  Future work: if order/PO expected lines exist, surface a planned-vs-packed
  variance, and/or expose a pick list on the mobile side to guide picking.

  The state machine is owned entirely by this module:

      draft --submit--> submitted --approve--> approved
                            |
                         reject (+ reason)
                            v
                         rejected --reopen--> draft

  Every transition row-locks the shipment, appends a `ShipmentEvent`, and
  broadcasts `{:distributor_shipment, event, shipment_id}` on `topic/1`.
  Mobile-side functions take the authenticated `%MobileUser{}` and scope
  everything through it, never through a client-supplied organization id.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Batches.StockSerial
  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.UserNotifier
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Batches
  alias ThamaniDawa.Batches.Batch

  alias ThamaniDawa.Distributor.{
    GlnLookup,
    MobileAuth,
    MobileUser,
    Packing,
    ProductLookup,
    SerialReservation,
    Shipment,
    ShipmentEvent,
    ShipmentItem,
    Shipper
  }

  alias ThamaniDawa.GS1.BatchNumber
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawa.Manufacturing.Destination
  alias ThamaniDawa.NumberFormat
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Repo

  @doc false
  def create_mobile_user(%Scope{} = scope, organization_id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :org_team_manage) do
      create_mobile_user(organization_id, attrs)
    end
  end

  @doc false
  def update_mobile_user(%Scope{} = scope, %MobileUser{} = mobile_user, attrs)
      when scope.organization_id == mobile_user.organization_id do
    with :ok <- Authorization.authorize(scope, :org_team_manage) do
      update_mobile_user(mobile_user, attrs)
    end
  end

  @doc false
  def resend_mobile_user_pin(%Scope{} = scope, %MobileUser{} = mobile_user)
      when scope.organization_id == mobile_user.organization_id do
    with :ok <- Authorization.authorize(scope, :org_team_manage) do
      resend_mobile_user_pin(mobile_user)
    end
  end

  @doc false
  def set_mobile_user_active(%Scope{} = scope, %MobileUser{} = mobile_user, active)
      when scope.organization_id == mobile_user.organization_id and is_boolean(active) do
    with :ok <- Authorization.authorize(scope, :org_team_manage) do
      set_mobile_user_active(mobile_user, active)
    end
  end

  @doc false
  def create_shipment(%Scope{} = scope, organization_id, user, attrs, participant_tier)
      when scope.organization_id == organization_id and
             participant_tier in ["distributor", "manufacturer"] do
    capability =
      if participant_tier == "manufacturer",
        do: :mfg_shipment_prepare,
        else: :dist_shipment_prepare

    with :ok <- Authorization.authorize(scope, capability) do
      create_shipment(organization_id, user, attrs, participant_tier)
    end
  end

  @doc false
  def approve_shipment(%Scope{} = scope, organization_id, user, id)
      when scope.organization_id == organization_id do
    capability =
      if :manufacturer in scope.operating_models,
        do: :mfg_shipment_dispatch,
        else: :dist_shipment_dispatch

    with :ok <- Authorization.authorize(scope, capability) do
      approve_shipment(organization_id, user, id)
    end
  end

  @doc false
  def ship_shipment(%Scope{} = scope, organization_id, user, id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_shipment_dispatch) do
      ship_shipment(organization_id, user, id)
    end
  end

  @doc false
  def update_shipment(%Scope{} = scope, organization_id, user, %Shipment{} = shipment, attrs)
      when scope.organization_id == organization_id and
             shipment.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_shipment_prepare) do
      update_shipment(organization_id, user, shipment, attrs)
    end
  end

  @doc false
  def reject_shipment(%Scope{} = scope, organization_id, user, id, reason)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_shipment_prepare) do
      reject_shipment(organization_id, user, id, reason)
    end
  end

  @doc false
  def remove_item(%Scope{} = scope, organization_id, user, shipment_id, item_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_shipment_prepare) do
      remove_item(organization_id, user, shipment_id, item_id)
    end
  end

  @doc """
  Removes an empty shipper (no scanned units) or an empty pallet (no shippers
  on it) from a shipment that is not approved. See `remove_empty_shipper/4`.
  """
  def remove_empty_shipper(%Scope{} = scope, organization_id, user, shipment_id, shipper_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_shipment_prepare) do
      remove_empty_shipper(organization_id, user, shipment_id, shipper_id)
    end
  end

  @doc """
  Deletes a shipment that has not started being picked: still a draft, with
  no items and no shippers packed. Anything further along returns
  `{:error, :already_picking}`.
  """
  def delete_shipment(%Scope{} = scope, organization_id, id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_shipment_prepare) do
      shipment = Repo.get_by!(Shipment, id: id, organization_id: organization_id)

      if deletable?(shipment) do
        with {:ok, shipment} <- Repo.delete(shipment) do
          broadcast(shipment, :deleted)
          {:ok, shipment}
        end
      else
        {:error, :already_picking}
      end
    end
  end

  @doc "True while a shipment is a draft with nothing picked or packed yet."
  def deletable?(%Shipment{status: "draft", id: id}) do
    not Repo.exists?(from i in ShipmentItem, where: i.shipment_id == ^id) and
      not Repo.exists?(from s in Shipper, where: s.shipment_id == ^id)
  end

  def deletable?(_shipment), do: false

  @page_size 20

  @doc "PubSub topic for an organization's shipment updates."
  def topic(organization_id), do: "distributor_shipments:#{organization_id}"

  def subscribe(organization_id),
    do: Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, topic(organization_id))

  defp broadcast(%Shipment{} = shipment, event) do
    ThamaniDawa.Partners.Webhooks.Publisher.distributor_shipment(shipment, event)

    Phoenix.PubSub.broadcast(
      ThamaniDawa.PubSub,
      topic(shipment.organization_id),
      {:distributor_shipment, event, shipment.id}
    )
  end

  def list_mobile_users(organization_id, opts \\ []) do
    organization_id
    |> then(fn org_id ->
      Repo.all(
        from m in MobileUser,
          where: m.organization_id == ^org_id,
          order_by: [asc: m.name]
      )
    end)
    |> filter_mobile_users_by_module(Keyword.get(opts, :module))
  end

  defp filter_mobile_users_by_module(users, nil), do: users

  defp filter_mobile_users_by_module(users, module)
       when module in [:manufacturer, :distributor] do
    Enum.filter(
      users,
      &Authorization.Catalog.mobile_user_matches_module?(&1.capabilities, module)
    )
  end

  def get_mobile_user!(organization_id, id),
    do: Repo.get_by!(MobileUser, id: id, organization_id: organization_id)

  def change_mobile_user(%MobileUser{} = mobile_user, attrs \\ %{}),
    do: MobileUser.changeset(mobile_user, attrs)

  @doc """
  Creates a mobile app user with a random 4-digit PIN. The PIN is stored
  as a bcrypt hash (for login) and Cloak-encrypted (for viewing in the
  portal), and emailed via `pin_notifier/0`.
  """
  def create_mobile_user(organization_id, attrs) do
    pin = MobileUser.generate_pin()

    changeset =
      %MobileUser{organization_id: organization_id}
      |> MobileUser.changeset(attrs)
      |> Ecto.Changeset.put_change(:pin_hash, Bcrypt.hash_pwd_salt(pin))
      |> Ecto.Changeset.put_change(:pin, pin)

    with {:ok, mobile_user} <- Repo.audited_insert(changeset) do
      deliver_pin(mobile_user, pin)
      {:ok, mobile_user}
    end
  end

  def update_mobile_user(%MobileUser{} = mobile_user, attrs) do
    changeset = MobileUser.changeset(mobile_user, attrs)
    previous_capabilities = mobile_user.capabilities

    with {:ok, updated} <- Repo.audited_update(changeset) do
      if Ecto.Changeset.get_change(changeset, :capabilities) != nil do
        MobileAuth.revoke_sessions(updated)

        Authorization.audit_mobile_capabilities(
          updated,
          previous_capabilities,
          updated.capabilities
        )
      end

      {:ok, updated}
    end
  end

  @doc """
  Issues a brand-new PIN, clears any
  lockout, revokes every session for the user, and emails the new PIN.
  """
  def resend_mobile_user_pin(%MobileUser{} = mobile_user) do
    pin = MobileUser.generate_pin()

    with {:ok, mobile_user} <-
           mobile_user |> MobileUser.pin_changeset(pin) |> Repo.audited_update() do
      MobileAuth.revoke_sessions(mobile_user)
      deliver_pin(mobile_user, pin)
      {:ok, mobile_user}
    end
  end

  @doc "Activates or deactivates a mobile user. Deactivating revokes their sessions."
  def set_mobile_user_active(%MobileUser{} = mobile_user, active) when is_boolean(active) do
    with {:ok, mobile_user} <-
           mobile_user |> Ecto.Changeset.change(active: active) |> Repo.audited_update() do
      unless active, do: MobileAuth.revoke_sessions(mobile_user)
      {:ok, mobile_user}
    end
  end

  @doc "Per-mobile-user shipment totals: `%{mobile_user_id => %{status => count, total: n}}`."
  def mobile_user_activity(organization_id) do
    rows =
      Repo.all(
        from s in Shipment,
          where: s.organization_id == ^organization_id,
          where: not is_nil(s.assigned_mobile_user_id),
          group_by: [s.assigned_mobile_user_id, s.status],
          select: {s.assigned_mobile_user_id, s.status, count(s.id)}
      )

    Enum.reduce(rows, %{}, fn {mobile_user_id, status, count}, acc ->
      Map.update(acc, mobile_user_id, %{status => count, total: count}, fn totals ->
        totals |> Map.put(status, count) |> Map.update!(:total, &(&1 + count))
      end)
    end)
  end

  defp deliver_pin(mobile_user, pin) do
    organization = Repo.get!(Organization, mobile_user.organization_id)
    pin_notifier().deliver_mobile_pin(mobile_user, organization.name, pin)
  end

  defp pin_notifier,
    do: Application.get_env(:thamani_dawa, :distributor_pin_notifier, UserNotifier)

  @doc "Approved shipments this organization can reference, newest first."
  def list_approved_shipments(organization_id) do
    Repo.all(
      from s in Shipment,
        where: s.organization_id == ^organization_id and s.status == "approved",
        order_by: [desc: s.updated_at, desc: s.id],
        select: %{id: s.id, order_number: s.order_number}
    )
  end

  @doc """
  Lists an organization's shipments. Options: `status`, `search` (free text
  across reference, order number, GLNs, company names and addresses, mobile
  user name, and scanned GTIN/batch/serial/SSCC), `mobile_user_id`,
  `date_from`/`date_to` (`Date`s, on creation date), and `page`.

  Returns `%{entries:, page_number:, total_pages:, total_entries:}`.
  """
  def list_shipments(organization_id, opts \\ %{}) do
    query =
      from(s in Shipment, as: :shipment, where: s.organization_id == ^organization_id)
      |> filter_participant_tier(opts[:participant_tier])
      |> filter_status(opts[:status])
      |> search(opts[:search])
      |> filter_mobile_user(opts[:mobile_user_id])
      |> filter_origin_site(opts[:origin_site_id])
      |> filter_date_from(opts[:date_from])
      |> filter_date_to(opts[:date_to])
      |> filter_destination(opts[:destination_gln])
      |> filter_approved_from(opts[:approved_from])
      |> filter_approved_to(opts[:approved_to])

    page_size = opts[:page_size] || @page_size
    total_entries = Repo.aggregate(query, :count, :id)
    total_pages = max(ceil(total_entries / page_size), 1)
    page_number = min(max(opts[:page] || 1, 1), total_pages)

    entries =
      Repo.all(
        from s in query,
          order_by: [desc: s.updated_at, desc: s.id],
          limit: ^page_size,
          offset: ^((page_number - 1) * page_size),
          preload: [
            :assigned_to,
            :submitted_by,
            :approved_by,
            :created_by,
            shippers: :items,
            events: :user
          ]
      )

    %{
      entries: entries,
      page_number: page_number,
      page_size: page_size,
      total_pages: total_pages,
      total_entries: total_entries
    }
  end

  @doc """
  Per-destination facts for peeks and the customers list, keyed by GLN:
  open orders (draft or submitted), total orders, the last approved
  shipment's reference and approval time, and the last order time.
  """
  def destination_summaries(organization_id, glns) do
    glns = glns |> Enum.reject(&is_nil/1) |> Enum.uniq()

    if glns == [] do
      %{}
    else
      count_rows =
        Repo.all(
          from s in Shipment,
            where: s.organization_id == ^organization_id and s.destination_gln in ^glns,
            group_by: s.destination_gln,
            select:
              {s.destination_gln,
               %{
                 open_orders: filter(count(s.id), s.status in ["draft", "submitted"]),
                 order_count: count(s.id),
                 last_order_at: max(s.inserted_at)
               }}
        )

      counts = Map.new(count_rows)

      shipment_rows =
        Repo.all(
          from s in Shipment,
            where:
              s.organization_id == ^organization_id and s.destination_gln in ^glns and
                s.status == "approved",
            distinct: s.destination_gln,
            order_by: [asc: s.destination_gln, desc: s.approved_at, desc: s.id],
            select:
              {s.destination_gln,
               %{
                 id: s.id,
                 order_number: s.order_number,
                 reference: s.reference,
                 approved_at: s.approved_at
               }}
        )

      last_shipments = Map.new(shipment_rows)

      Map.new(glns, fn gln ->
        base = Map.get(counts, gln, %{open_orders: 0, order_count: 0, last_order_at: nil})
        {gln, Map.put(base, :last_shipment, Map.get(last_shipments, gln))}
      end)
    end
  end

  @doc "Recent shipments to one destination GLN, newest first."
  def list_shipments_to(organization_id, gln, limit \\ 5) do
    Repo.all(
      from s in Shipment,
        where: s.organization_id == ^organization_id and s.destination_gln == ^gln,
        order_by: [desc: s.updated_at, desc: s.id],
        limit: ^limit,
        preload: [shippers: :items]
    )
  end

  @doc """
  Shipment counts per status for an organization.

  Pass `origin_site_id` as the second argument or inside an options map to match
  scoped lists (e.g. the active depot on Shipments).
  """
  def status_counts(organization_id, opts \\ %{})

  def status_counts(organization_id, origin_site_id) when not is_map(origin_site_id) do
    status_counts(organization_id, %{origin_site_id: origin_site_id})
  end

  def status_counts(organization_id, opts) when is_map(opts) do
    origin_site_id = opts[:origin_site_id] || opts["origin_site_id"]

    counts =
      from(s in Shipment,
        where: s.organization_id == ^organization_id,
        group_by: s.status,
        select: {s.status, count(s.id)}
      )
      |> filter_origin_site(origin_site_id)
      |> Repo.all()

    counts = Map.new(counts)
    Map.new(Shipment.statuses(), &{&1, Map.get(counts, &1, 0)})
  end

  @doc "How many approved shipments have already been dispatched."
  def dispatched_count(organization_id, origin_site_id \\ nil) do
    from(s in Shipment, where: s.organization_id == ^organization_id)
    |> filter_status("dispatched")
    |> filter_origin_site(origin_site_id)
    |> Repo.aggregate(:count, :id)
  end

  @doc """
  Free-text search over shipments, using `exists()` subqueries so a match on
  a scanned unit or shipper doesn't duplicate shipment rows.
  """
  def search(query, term) when term in [nil, ""], do: query

  def search(query, term) do
    pattern = "%" <> escape_like(String.trim(term)) <> "%"

    combined =
      dynamic(
        [shipment: s],
        ^shipment_field_match(pattern) or exists(mobile_user_match(pattern)) or
          exists(item_match(pattern)) or exists(shipper_match(pattern))
      )

    from [shipment: s] in query, where: ^combined
  end

  defp shipment_field_match(pattern) do
    dynamic(
      [shipment: s],
      ilike(s.reference, ^pattern) or ilike(s.order_number, ^pattern) or
        ilike(s.origin_gln, ^pattern) or ilike(s.destination_gln, ^pattern) or
        ilike(s.origin_company, ^pattern) or ilike(s.destination_company, ^pattern) or
        ilike(s.origin_address, ^pattern) or ilike(s.destination_address, ^pattern)
    )
  end

  defp mobile_user_match(pattern) do
    from m in MobileUser,
      where:
        (m.id == parent_as(:shipment).assigned_mobile_user_id or
           m.id == parent_as(:shipment).submitted_by_mobile_user_id) and
          ilike(m.name, ^pattern)
  end

  defp item_match(pattern) do
    from i in ShipmentItem,
      where:
        i.shipment_id == parent_as(:shipment).id and
          (ilike(i.gtin, ^pattern) or ilike(i.batch, ^pattern) or ilike(i.serial, ^pattern))
  end

  defp shipper_match(pattern) do
    from sh in Shipper,
      where: sh.shipment_id == parent_as(:shipment).id and ilike(sh.sscc, ^pattern)
  end

  # `approved` covers both of these; `shipped_at` tells them apart.
  defp filter_status(query, "awaiting_dispatch"),
    do: from(s in query, where: s.status == "approved" and is_nil(s.shipped_at))

  defp filter_status(query, "dispatched"),
    do: from(s in query, where: s.status == "approved" and not is_nil(s.shipped_at))

  defp filter_status(query, status) when status in ["draft", "submitted", "approved", "rejected"],
    do: from(s in query, where: s.status == ^status)

  defp filter_status(query, statuses) when is_list(statuses) and statuses != [],
    do: from(s in query, where: s.status in ^statuses)

  defp filter_status(query, _status), do: query

  defp filter_destination(query, gln) when is_binary(gln) and gln != "",
    do: from(s in query, where: s.destination_gln == ^gln)

  defp filter_destination(query, _gln), do: query

  defp filter_approved_from(query, %Date{} = date),
    do: from(s in query, where: s.approved_at >= ^eat_day_start(date))

  defp filter_approved_from(query, _date), do: query

  defp filter_approved_to(query, %Date{} = date),
    do: from(s in query, where: s.approved_at < ^eat_day_start(Date.add(date, 1)))

  defp filter_approved_to(query, _date), do: query

  defp eat_day_start(date),
    do: date |> DateTime.new!(~T[00:00:00], "Etc/UTC") |> DateTime.add(-3 * 3600)

  defp filter_participant_tier(query, tier) when tier in ["distributor", "manufacturer"],
    do: from(s in query, where: s.participant_tier == ^tier)

  defp filter_participant_tier(query, _tier), do: query

  defp filter_mobile_user(query, id) when is_integer(id),
    do:
      from(s in query,
        where: s.assigned_mobile_user_id == ^id or s.submitted_by_mobile_user_id == ^id
      )

  defp filter_mobile_user(query, _id), do: query

  defp filter_origin_site(query, site_id) when is_integer(site_id),
    do: from(s in query, where: s.origin_site_id == ^site_id)

  defp filter_origin_site(query, _site_id), do: query

  defp filter_date_from(query, %Date{} = date) do
    from_dt = DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
    from(s in query, where: s.inserted_at >= ^from_dt)
  end

  defp filter_date_from(query, _date), do: query

  defp filter_date_to(query, %Date{} = date) do
    to_dt = DateTime.new!(Date.add(date, 1), ~T[00:00:00], "Etc/UTC")
    from(s in query, where: s.inserted_at < ^to_dt)
  end

  defp filter_date_to(query, _date), do: query

  @doc "Gets an organization's shipment with shippers, items, actors, and events."
  def get_shipment!(organization_id, id) do
    Shipment
    |> Repo.get_by!(id: id, organization_id: organization_id)
    |> preload_shipment()
  end

  def get_shipment!(organization_id, id, participant_tier)
      when participant_tier in ["distributor", "manufacturer"] do
    Shipment
    |> Repo.get_by!(
      id: id,
      organization_id: organization_id,
      participant_tier: participant_tier
    )
    |> preload_shipment()
  end

  defp preload_shipment(shipment) do
    Repo.preload(
      shipment,
      [
        :assigned_to,
        :submitted_by,
        :created_by,
        :approved_by,
        :rejected_by,
        :shipped_by,
        shippers: [items: :scanned_by],
        events: [:user, :mobile_user]
      ],
      force: true
    )
  end

  def change_shipment(%Shipment{} = shipment, attrs \\ %{}),
    do: Shipment.changeset(shipment, attrs)

  @doc """
  Resolves a case for distributor receiving.

  Serials, products, and batches come from the GS1 member API
  (`get_sscc_contents`). When this platform also issued the SSCC, the local
  shipment is attached so origin and destination can still be prefilled —
  the contents call does not return GLNs.
  """
  def lookup_shipper_by_sscc(sscc, opts \\ []) when is_binary(sscc) and is_list(opts) do
    case MemberApi.sscc_contents(sscc, opts) do
      {:ok, body} ->
        {:ok, contents_to_shipper(sscc, body)}

      {:error, :not_found} ->
        {:error, :not_found}

      {:error, _reason} ->
        {:error, :unavailable}
    end
  end

  @doc """
  Creates a draft shipment, snapshotting the resolved origin site and
  destination customer onto the row.
  """
  def create_shipment(organization_id, user, attrs),
    do: create_shipment(organization_id, user, attrs, "distributor")

  def create_shipment(organization_id, user, attrs, participant_tier)
      when participant_tier in ["distributor", "manufacturer"] do
    changeset =
      %Shipment{
        organization_id: organization_id,
        status: "draft",
        participant_tier: participant_tier,
        created_by_id: user.id
      }
      |> Shipment.changeset(attrs)
      |> resolve_glns(organization_id)
      |> allocate_pick_list(organization_id)
      |> Ecto.Changeset.put_change(:reference, generate_reference())

    result =
      Repo.transaction(fn ->
        case Repo.audited_insert(changeset) do
          {:ok, shipment} ->
            log_event!(shipment, "created", user: user)
            shipment

          {:error, changeset} ->
            Repo.rollback(changeset)
        end
      end)

    tap_broadcast(result, "created")
  end

  @doc """
  Starts a return of stock to its supplier as a draft return shipment
  (`is_return: true`). Mobile users pack it like any shipment: received
  units that are still intact go back under their SSCC, loose units into a
  new shipper that gets an SSCC on approval. Approval sends the stock out
  with a `returned` shipping event.

  `attrs`: `"site_id"` (the warehouse it leaves from), `"reason"` (one of
  `Shipment.return_reasons/0`), `"order_number"` (the supplier's return
  authorisation), and either `"goods_receipt_id"` (the receipt being
  returned against, whose sender becomes the destination) or
  `"destination_gln"`. With a receipt, only units received on it can be
  packed. Errors: `:forbidden`, `:site_not_found`, `:receipt_not_found`,
  `:invalid_reason`, or a changeset.

  A packer uses `create_supplier_return/2`. That checks `dist_returns` on the
  mobile user and records the shipment event against them.
  """
  def create_supplier_return(%Scope{} = scope, organization_id, user, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_returns) do
      start_supplier_return(organization_id, user, attrs)
    end
  end

  def create_supplier_return(_scope, _organization_id, _user, _attrs), do: {:error, :forbidden}

  @doc """
  Starts the same supplier return as the portal form, for a packer who holds
  `dist_returns`.
  """
  def create_supplier_return(%MobileUser{} = mobile_user, attrs) do
    with :ok <- Authorization.authorize_packer(mobile_user, :dist_returns),
         true <-
           is_integer(mobile_user.site_id) and
             to_id(attrs["site_id"]) == mobile_user.site_id,
         :ok <- mobile_return_receipt_site(mobile_user, attrs["goods_receipt_id"]),
         {:ok, key} <- mobile_return_key(attrs) do
      fingerprint =
        :sha256
        |> :crypto.hash(
          :erlang.term_to_binary({
            mobile_user.site_id,
            to_id(attrs["goods_receipt_id"]),
            attrs["destination_gln"],
            attrs["reason"],
            attrs["order_number"]
          })
        )
        |> Base.encode16(case: :lower)

      Repo.with_audit_actor(mobile_user, fn ->
        Repo.transaction(fn ->
          lock = "supplier-return-create:#{mobile_user.organization_id}:#{key}"
          Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [lock])

          case Repo.get_by(Shipment,
                 organization_id: mobile_user.organization_id,
                 mobile_return_request_key: key
               ) do
            %Shipment{} = prior ->
              if prior.mobile_return_fingerprint == fingerprint and
                   prior.created_by_mobile_user_id == mobile_user.id,
                 do: prior,
                 else: Repo.rollback(:idempotency_conflict)

            nil ->
              attrs =
                attrs
                |> Map.put("_mobile_request_key", key)
                |> Map.put("_mobile_return_fingerprint", fingerprint)

              case start_supplier_return(mobile_user.organization_id, mobile_user, attrs) do
                {:ok, shipment} -> shipment
                {:error, reason} -> Repo.rollback(reason)
              end
          end
        end)
      end)
    else
      false -> {:error, :not_assigned}
      error -> error
    end
  end

  defp mobile_return_key(%{"request_key" => key}) when is_binary(key) do
    case Ecto.UUID.cast(key) do
      {:ok, uuid} -> {:ok, uuid}
      _ -> {:error, :bad_request}
    end
  end

  defp mobile_return_key(_), do: {:error, :bad_request}

  defp mobile_return_receipt_site(_mobile_user, id) when id in [nil, ""], do: :ok

  defp mobile_return_receipt_site(mobile_user, id) do
    batch_receipt? =
      Repo.exists?(
        from b in ThamaniDawa.Batches.Batch,
          join: r in ThamaniDawa.GoodsReceipts.GoodsReceipt,
          on: b.goods_receipt_id == r.id,
          where:
            r.id == ^to_id(id) and r.organization_id == ^mobile_user.organization_id and
              b.organization_id == ^mobile_user.organization_id and
              b.site_id == ^mobile_user.site_id
      )

    serial_receipt? =
      Repo.exists?(
        from s in ThamaniDawa.Batches.StockSerial,
          where:
            s.goods_receipt_id == ^to_id(id) and
              s.organization_id == ^mobile_user.organization_id and
              s.site_id == ^mobile_user.site_id
      )

    if batch_receipt? or serial_receipt?, do: :ok, else: {:error, :receipt_not_found}
  end

  defp start_supplier_return(organization_id, actor, attrs) do
    with {:ok, site} <- return_site(organization_id, attrs["site_id"]),
         {:ok, receipt} <- return_receipt(organization_id, attrs["goods_receipt_id"]),
         {:ok, reason} <- return_reason(attrs["reason"]) do
      shipment_attrs = %{
        "order_number" => attrs["order_number"],
        "origin_gln" => site.gln,
        "destination_gln" => blank_to(attrs["destination_gln"], receipt && receipt.origin_gln),
        "is_return" => true
      }

      changeset =
        %Shipment{
          organization_id: organization_id,
          status: "draft",
          participant_tier: "distributor",
          created_by_id: portal_user_id(actor),
          created_by_mobile_user_id: mobile_creator_id(actor),
          mobile_return_request_key: attrs["_mobile_request_key"],
          mobile_return_fingerprint: attrs["_mobile_return_fingerprint"],
          goods_receipt_id: receipt && receipt.id,
          return_reason: reason
        }
        |> Shipment.changeset(shipment_attrs)
        |> resolve_glns(organization_id)
        |> Ecto.Changeset.put_change(:reference, generate_reference())

      fn -> insert_return!(changeset, actor, reason) end
      |> Repo.transaction()
      |> tap_broadcast("created")
    end
  end

  defp portal_user_id(%MobileUser{}), do: nil
  defp portal_user_id(%{id: id}), do: id
  defp mobile_creator_id(%MobileUser{id: id}), do: id
  defp mobile_creator_id(_), do: nil

  defp insert_return!(changeset, actor, reason) do
    case Repo.audited_insert(changeset) do
      {:ok, shipment} ->
        log_event!(
          shipment,
          "created",
          event_actor(actor) ++ [details: %{return_reason: reason}]
        )

        shipment

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp event_actor(%MobileUser{} = mobile_user), do: [mobile_user: mobile_user]
  defp event_actor(user), do: [user: user]

  @doc "Approved and pending return shipments, newest first."
  def list_supplier_returns(organization_id) do
    Repo.all(
      from s in Shipment,
        where: s.organization_id == ^organization_id and s.is_return,
        order_by: [desc: s.inserted_at, desc: s.id],
        preload: [:goods_receipt, shippers: :items]
    )
  end

  defp return_site(organization_id, site_id) do
    with id when is_integer(id) <- to_id(site_id),
         %ThamaniDawa.Sites.Site{} = site <-
           Repo.get_by(ThamaniDawa.Sites.Site, id: id, organization_id: organization_id) do
      {:ok, site}
    else
      _ -> {:error, :site_not_found}
    end
  end

  defp return_receipt(_organization_id, value) when value in [nil, ""], do: {:ok, nil}

  defp return_receipt(organization_id, value) do
    with id when is_integer(id) <- to_id(value),
         %ThamaniDawa.GoodsReceipts.GoodsReceipt{} = receipt <-
           Repo.get_by(ThamaniDawa.GoodsReceipts.GoodsReceipt,
             id: id,
             organization_id: organization_id
           ) do
      {:ok, receipt}
    else
      _ -> {:error, :receipt_not_found}
    end
  end

  defp return_reason(reason) do
    if reason in Shipment.return_reasons(), do: {:ok, reason}, else: {:error, :invalid_reason}
  end

  defp blank_to(value, fallback) when value in [nil, ""], do: fallback
  defp blank_to(value, _fallback), do: value

  @doc """
  Fetches a shipment for editing on the web. Returns
  `{:error, :not_editable}` once it has left draft.
  """
  def fetch_editable_shipment(organization_id, id) do
    case Repo.get_by(Shipment, id: id, organization_id: organization_id) do
      nil -> {:error, :not_found}
      %Shipment{status: "draft"} = shipment -> {:ok, shipment}
      _shipment -> {:error, :not_editable}
    end
  end

  @doc "Updates a draft shipment's order number and GLNs."
  def update_shipment(organization_id, user, %Shipment{id: id}, attrs) do
    result =
      Repo.transaction(fn ->
        shipment = lock_shipment!(organization_id, id)
        if shipment.status != "draft", do: Repo.rollback(:not_editable)

        changeset =
          shipment
          |> Shipment.changeset(attrs)
          |> resolve_glns(organization_id)
          |> allocate_pick_list(organization_id)

        case Repo.audited_update(changeset) do
          {:ok, shipment} ->
            log_event!(shipment, "updated", user: user)
            shipment

          {:error, changeset} ->
            Repo.rollback(changeset)
        end
      end)

    tap_broadcast(result, "updated")
  end

  @doc """
  Stock the pick list of a shipment from `origin_gln` can draw on: see
  `Packing.pick_stock/3`. Empty when the origin isn't one of the
  organization's active sites.
  """
  def pick_stock(organization_id, origin_gln, shipment_id \\ nil) do
    case GlnLookup.resolve_origin(organization_id, origin_gln) do
      {:ok, %{site_id: site_id}} -> Packing.pick_stock(organization_id, site_id, shipment_id)
      _ -> []
    end
  end

  @doc """
  Splits `quantity` of `gtin` across `stock` rows (as from `pick_stock/3`)
  first-expiry-first-out, skipping expired batches. Returns
  `{:ok, [{batch_no, quantity}]}` or `{:error, available}` when there isn't
  enough. `taken` maps `{gtin, batch_no}` to packs already allocated.
  """
  def fefo_allocate(stock, gtin, quantity, taken \\ %{}) do
    today = Date.utc_today()

    batches =
      stock
      |> Enum.filter(&(&1.gtin == gtin and not expired?(&1, today)))
      |> Enum.sort_by(&{Date.to_iso8601(&1.expiry_date || ~D[9999-12-31]), &1.batch_no})
      |> Enum.map(&{&1.batch_no, &1.packs - Map.get(taken, {gtin, &1.batch_no}, 0)})
      |> Enum.filter(fn {_batch, free} -> free > 0 end)

    available = batches |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    if available < quantity do
      {:error, available}
    else
      {allocation, 0} =
        Enum.reduce_while(batches, {[], quantity}, fn
          _batch, {acc, 0} ->
            {:halt, {acc, 0}}

          {batch, free}, {acc, left} ->
            take = min(free, left)
            {:cont, {[{batch, take} | acc], left - take}}
        end)

      {:ok, Enum.reverse(allocation)}
    end
  end

  defp expired?(%{expiry_date: %Date{} = expiry}, today), do: Date.compare(expiry, today) == :lt
  defp expired?(_row, _today), do: false

  # Checks each pick line against stock at the origin site and expands
  # lines without a batch into FEFO batch lines. Only runs when the pick
  # list changed and the origin resolved to a site.
  defp allocate_pick_list(changeset, organization_id) do
    lines = Ecto.Changeset.get_change(changeset, :pick_list)
    site_id = Ecto.Changeset.get_field(changeset, :origin_site_id)

    cond do
      not is_list(lines) ->
        changeset

      not changeset.valid? or is_nil(site_id) ->
        changeset

      true ->
        stock = Packing.pick_stock(organization_id, site_id, changeset.data.id)
        kept = Enum.reject(lines, &(&1.action == :replace))

        {allocated, _taken} =
          Enum.flat_map_reduce(kept, %{}, &allocate_pick_line(&1, &2, stock))

        if Enum.all?(allocated, & &1.valid?) do
          lines =
            allocated
            |> Enum.map(&Ecto.Changeset.apply_changes/1)
            |> split_into_shippers(
              Ecto.Changeset.get_field(changeset, :split_mode),
              Ecto.Changeset.get_field(changeset, :split_value)
            )

          Ecto.Changeset.put_embed(changeset, :pick_list, lines)
        else
          changeset
          |> Ecto.Changeset.put_embed(:pick_list, allocated)
          |> Map.put(:valid?, false)
        end
    end
  end

  @doc """
  Assigns pick lines to shippers. `mode`:

    * `"keep"` (or nil): lines unchanged
    * `"none"`: no shipper numbers, the packer decides
    * `"per_shipper"`: fills Shipper 1, 2, … with `value` units each
    * `"shippers"`: spreads the total evenly over `value` shippers

  Lines are filled in order and split across shippers where they overflow.
  Works on `PickLine` structs or plain maps with `:quantity` and
  `:shipper_number`.
  """
  def split_into_shippers(lines, mode, value)

  def split_into_shippers(lines, "none", _value),
    do: Enum.map(lines, &%{&1 | shipper_number: nil})

  def split_into_shippers(lines, "per_shipper", value) when is_integer(value) and value > 0,
    do: fill_shippers(lines, value)

  def split_into_shippers(lines, "shippers", value) when is_integer(value) and value > 0 do
    total = lines |> Enum.map(& &1.quantity) |> Enum.sum()
    fill_shippers(lines, max(div(total + value - 1, value), 1))
  end

  def split_into_shippers(lines, _keep, _value), do: lines

  defp fill_shippers(lines, capacity) do
    {split, _state} =
      Enum.flat_map_reduce(lines, {1, capacity}, fn line, state ->
        fill_line(line, line.quantity, state, capacity, [])
      end)

    split
  end

  defp fill_line(_line, 0, state, _capacity, acc), do: {Enum.reverse(acc), state}

  defp fill_line(line, left, {number, 0}, capacity, acc),
    do: fill_line(line, left, {number + 1, capacity}, capacity, acc)

  defp fill_line(line, left, {number, room}, capacity, acc) do
    take = min(left, room)
    part = %{line | quantity: take, shipper_number: number}
    fill_line(line, left - take, {number, room - take}, capacity, [part | acc])
  end

  @doc """
  Previews a pick list for the form: each line's FEFO (or chosen batch)
  allocation against `stock` (from `pick_stock/3`), and the shippers the
  split produces. `lines` are maps or structs with `gtin`, `batch`,
  `quantity`. Returns
  `%{lines: [%{allocation: [%{batch_no, expiry_date, quantity}], error}],
     total: units, shippers: [%{number, units, items: [%{product_name, batch_no, quantity}]}]}`.
  """
  def plan_pick_list(stock, lines, mode, value) do
    {planned, _taken} =
      Enum.map_reduce(lines, %{}, fn line, taken -> plan_line(stock, line, taken) end)

    flat =
      for plan <- planned, part <- plan.allocation do
        %{
          product_name: plan.product_name,
          batch_no: part.batch_no,
          quantity: part.quantity,
          shipper_number: nil
        }
      end

    shippers =
      if mode in ["per_shipper", "shippers"] and is_integer(value) and value > 0 do
        flat
        |> split_into_shippers(mode, value)
        |> Enum.group_by(& &1.shipper_number)
        |> Enum.sort()
        |> Enum.map(fn {number, items} ->
          %{number: number, units: items |> Enum.map(& &1.quantity) |> Enum.sum(), items: items}
        end)
      else
        []
      end

    %{
      lines: planned,
      total: flat |> Enum.map(& &1.quantity) |> Enum.sum(),
      shippers: shippers
    }
  end

  defp plan_line(stock, line, taken) do
    gtin = line.gtin
    batch = line.batch
    quantity = line.quantity
    rows = Enum.filter(stock, &(&1.gtin == gtin))
    name = (List.first(rows) || %{})[:product_name] || gtin
    expiry = Map.new(rows, &{&1.batch_no, &1.expiry_date})
    empty = %{product_name: name, allocation: [], error: nil}

    cond do
      gtin in [nil, ""] or not is_integer(quantity) or quantity <= 0 ->
        {empty, taken}

      rows == [] ->
        {%{empty | error: "No stock at the origin site"}, taken}

      batch in [nil, ""] ->
        case fefo_allocate(stock, gtin, quantity, taken) do
          {:ok, allocation} ->
            parts =
              Enum.map(allocation, fn {b, q} ->
                %{batch_no: b, expiry_date: expiry[b], quantity: q}
              end)

            {%{empty | allocation: parts}, add_taken(taken, gtin, allocation)}

          {:error, available} ->
            {%{empty | error: "Only #{NumberFormat.number(available)} in date in stock"}, taken}
        end

      true ->
        row = Enum.find(rows, &(&1.batch_no == batch))
        free = if row, do: row.packs - Map.get(taken, {gtin, batch}, 0), else: 0

        if free >= quantity do
          part = %{batch_no: batch, expiry_date: expiry[batch], quantity: quantity}
          {%{empty | allocation: [part]}, add_taken(taken, gtin, [{batch, quantity}])}
        else
          {%{empty | error: "Only #{NumberFormat.number(max(free, 0))} left in batch #{batch}"},
           taken}
        end
    end
  end

  defp add_taken(taken, gtin, allocation) do
    Enum.reduce(allocation, taken, fn {batch, qty}, acc ->
      Map.update(acc, {gtin, batch}, qty, &(&1 + qty))
    end)
  end

  defp allocate_pick_line(%Ecto.Changeset{valid?: false} = line, taken, _stock),
    do: {[line], taken}

  defp allocate_pick_line(line, taken, stock) do
    gtin = Ecto.Changeset.get_field(line, :gtin)
    batch = Ecto.Changeset.get_field(line, :batch)
    quantity = Ecto.Changeset.get_field(line, :quantity)
    rows = Enum.filter(stock, &(&1.gtin == gtin))
    line = put_pick_name(line, rows)

    cond do
      rows == [] ->
        {[Ecto.Changeset.add_error(line, :gtin, "has no stock at the origin site")], taken}

      is_nil(batch) ->
        case fefo_allocate(stock, gtin, quantity, taken) do
          {:ok, allocation} ->
            lines =
              Enum.map(allocation, fn {batch_no, qty} ->
                Ecto.Changeset.change(line, batch: batch_no, quantity: qty)
              end)

            taken =
              Enum.reduce(allocation, taken, fn {batch_no, qty}, acc ->
                Map.update(acc, {gtin, batch_no}, qty, &(&1 + qty))
              end)

            {lines, taken}

          {:error, available} ->
            {[
               Ecto.Changeset.add_error(
                 line,
                 :quantity,
                 "only #{NumberFormat.number(available)} in date in stock"
               )
             ], taken}
        end

      true ->
        allocate_batch_line(line, taken, rows, gtin, batch, quantity)
    end
  end

  defp allocate_batch_line(line, taken, rows, gtin, batch, quantity) do
    used = Map.get(taken, {gtin, batch}, 0)

    case Enum.find(rows, &(&1.batch_no == batch)) do
      nil ->
        {[Ecto.Changeset.add_error(line, :batch, "has no stock at the origin site")], taken}

      row ->
        cond do
          expired?(row, Date.utc_today()) ->
            {[Ecto.Changeset.add_error(line, :batch, "has expired")], taken}

          row.packs - used < quantity ->
            {[
               Ecto.Changeset.add_error(
                 line,
                 :quantity,
                 "only #{row.packs - used} in batch #{batch}"
               )
             ], taken}

          true ->
            {[line], Map.put(taken, {gtin, batch}, used + quantity)}
        end
    end
  end

  defp put_pick_name(line, [row | _]) do
    if Ecto.Changeset.get_field(line, :product_name),
      do: line,
      else: Ecto.Changeset.put_change(line, :product_name, row.product_name)
  end

  defp put_pick_name(line, []), do: line

  defp resolve_glns(changeset, organization_id) do
    changeset
    |> resolve_gln(:origin, &GlnLookup.resolve_origin(organization_id, &1))
    |> resolve_gln(:destination, &GlnLookup.resolve_party/1)
  end

  defp resolve_gln(changeset, side, resolver) do
    gln_field = :"#{side}_gln"
    gln = Ecto.Changeset.get_field(changeset, gln_field)

    case gln && changeset.errors[gln_field] == nil && resolver.(gln) do
      {:ok, resolved} ->
        attrs = %{
          :"#{side}_company" => resolved.company,
          :"#{side}_address" => resolved.address
        }

        attrs =
          case Map.get(resolved, :po_box) do
            po_box when is_binary(po_box) and po_box != "" ->
              Map.put(attrs, :"#{side}_po_box", po_box)

            _missing_or_blank ->
              Map.put(attrs, :"#{side}_po_box", nil)
          end

        attrs =
          if side == :origin,
            do: Map.put(attrs, :origin_site_id, Map.get(resolved, :site_id)),
            else: Map.put(attrs, :destination_site_id, Map.get(resolved, :site_id))

        Ecto.Changeset.change(changeset, attrs)

      {:error, :not_found} ->
        message =
          if side == :origin,
            do: "is not one of your active sites",
            else: "could not be verified — check the GLN"

        Ecto.Changeset.add_error(changeset, gln_field, message)

      _ ->
        changeset
    end
  end

  defp generate_reference do
    suffix =
      6
      |> :crypto.strong_rand_bytes()
      |> Base.encode32(padding: false)
      |> binary_part(0, 8)

    "SHP-" <> suffix
  end

  @doc "The mobile user's own shipments (any status), newest first, paginated."
  def list_shipments_for_mobile_user(mobile_user, page \\ 1)

  def list_shipments_for_mobile_user(%MobileUser{} = mobile_user, page) when is_integer(page) do
    Repo.all(
      from s in Shipment,
        where: s.organization_id == ^mobile_user.organization_id,
        where:
          s.assigned_mobile_user_id == ^mobile_user.id or
            s.submitted_by_mobile_user_id == ^mobile_user.id,
        order_by: [desc: s.updated_at, desc: s.id],
        limit: ^@page_size,
        offset: ^((max(page, 1) - 1) * @page_size)
    )
  end

  def list_shipments_for_mobile_user(%MobileUser{} = mobile_user, opts) when is_map(opts) do
    {page, per_page} = mobile_pagination(opts)

    mobile_user
    |> mobile_shipments_query(opts["status"] || opts[:status])
    |> order_by([s], desc: s.updated_at, desc: s.id)
    |> limit(^per_page)
    |> offset(^((page - 1) * per_page))
    |> preload(shippers: :items)
    |> Repo.all()
  end

  def count_shipments_for_mobile_user(%MobileUser{} = mobile_user, opts \\ %{}) do
    mobile_user
    |> mobile_shipments_query(opts["status"] || opts[:status])
    |> Repo.aggregate(:count, :id)
  end

  @doc """
  Finds draft shipments by order number that the mobile user can work on:
  unclaimed, or already claimed by this same user.
  """
  def search_shipments_for_mobile_user(%MobileUser{} = mobile_user, order_number)
      when is_binary(order_number) or is_nil(order_number) do
    order_number = String.trim(order_number || "")

    query =
      from s in Shipment,
        where: s.organization_id == ^mobile_user.organization_id and s.status == "draft",
        where: ilike(s.order_number, ^("%" <> escape_like(order_number) <> "%")),
        where: is_nil(s.assigned_mobile_user_id) or s.assigned_mobile_user_id == ^mobile_user.id,
        order_by: [asc: s.order_number],
        limit: 20

    query
    |> maybe_filter_by_mobile_site(mobile_user)
    |> Repo.all()
  end

  def search_shipments_for_mobile_user(%MobileUser{} = mobile_user, opts) when is_map(opts) do
    {page, per_page} = mobile_pagination(opts)

    mobile_user
    |> mobile_search_query(opts["order_number"] || opts[:order_number])
    |> order_by([s], desc: s.updated_at, desc: s.id)
    |> limit(^per_page)
    |> offset(^((page - 1) * per_page))
    |> preload(shippers: :items)
    |> Repo.all()
  end

  def count_search_shipments_for_mobile_user(%MobileUser{} = mobile_user, opts \\ %{}) do
    mobile_user
    |> mobile_search_query(opts["order_number"] || opts[:order_number])
    |> Repo.aggregate(:count, :id)
  end

  defp mobile_shipments_query(mobile_user, "draft") do
    mobile_user
    |> mobile_draft_shipments_query()
    |> maybe_filter_by_mobile_site(mobile_user)
  end

  defp mobile_shipments_query(mobile_user, status) do
    from s in Shipment,
      where: s.organization_id == ^mobile_user.organization_id,
      where:
        s.assigned_mobile_user_id == ^mobile_user.id or
          s.submitted_by_mobile_user_id == ^mobile_user.id,
      where: ^mobile_status_filter(status)
  end

  defp mobile_draft_shipments_query(%MobileUser{} = mobile_user) do
    from s in Shipment,
      where: s.organization_id == ^mobile_user.organization_id,
      where: s.status == "draft",
      where: is_nil(s.assigned_mobile_user_id) or s.assigned_mobile_user_id == ^mobile_user.id
  end

  defp mobile_search_query(mobile_user, order_number) do
    order_number = String.trim(order_number || "")

    query =
      from s in Shipment,
        where: s.organization_id == ^mobile_user.organization_id and s.status == "draft",
        where: ilike(s.order_number, ^("%" <> escape_like(order_number) <> "%")),
        where: is_nil(s.assigned_mobile_user_id) or s.assigned_mobile_user_id == ^mobile_user.id

    maybe_filter_by_mobile_site(query, mobile_user)
  end

  defp maybe_filter_by_mobile_site(query, %MobileUser{site_id: nil}), do: query

  defp maybe_filter_by_mobile_site(query, %MobileUser{site_id: site_id}) do
    where(query, [s], s.origin_site_id == ^site_id)
  end

  defp mobile_status_filter(status) when status in ~w(draft submitted approved rejected),
    do: dynamic([s], s.status == ^status)

  defp mobile_status_filter(_status), do: dynamic(true)

  defp mobile_pagination(opts) do
    page = positive_integer(opts["page"] || opts[:page], 1)
    per_page = min(positive_integer(opts["per_page"] || opts[:per_page], 25), 100)
    {page, per_page}
  end

  defp positive_integer(value, default) do
    case Integer.parse(to_string(value || "")) do
      {integer, ""} when integer > 0 -> integer
      _ -> default
    end
  end

  @doc "Gets one of the mobile user's shipments with shippers and items."
  def get_shipment_for_mobile_user(%MobileUser{} = mobile_user, id) do
    query =
      from s in Shipment,
        where: s.id == ^id and s.organization_id == ^mobile_user.organization_id,
        where:
          s.assigned_mobile_user_id == ^mobile_user.id or
            s.submitted_by_mobile_user_id == ^mobile_user.id or
            (s.status == "draft" and is_nil(s.assigned_mobile_user_id)),
        preload: [shippers: :items]

    case Repo.one(query) do
      nil -> {:error, :not_found}
      shipment -> {:ok, shipment}
    end
  end

  @doc "Gets a shipment already selected or submitted by the mobile user."
  def get_selected_shipment_for_mobile_user(%MobileUser{} = mobile_user, id) do
    query =
      from s in Shipment,
        where: s.id == ^id and s.organization_id == ^mobile_user.organization_id,
        where:
          s.assigned_mobile_user_id == ^mobile_user.id or
            s.submitted_by_mobile_user_id == ^mobile_user.id,
        preload: [shippers: :items]

    case Repo.one(query) do
      nil -> {:error, :not_found}
      shipment -> {:ok, shipment}
    end
  end

  @doc """
  Claims a draft shipment for the mobile user. Returns `{:ok, shipment}` on
  a fresh claim, `{:unchanged, shipment}` if this user already holds it, or
  `{:error, :already_assigned | {:invalid_state, status} | :not_found}`.
  """
  def select_shipment(%MobileUser{} = mobile_user, id) do
    result =
      Repo.transaction(fn ->
        shipment = lock_mobile_shipment!(mobile_user, id)

        cond do
          shipment.assigned_mobile_user_id == mobile_user.id ->
            Repo.rollback({:unchanged, shipment})

          shipment.status != "draft" ->
            Repo.rollback({:invalid_state, shipment.status})

          not is_nil(shipment.assigned_mobile_user_id) ->
            Repo.rollback(:already_assigned)

          true ->
            shipment =
              shipment
              |> Ecto.Changeset.change(assigned_mobile_user_id: mobile_user.id)
              |> Repo.audited_update!()

            log_event!(shipment, "selected", mobile_user: mobile_user)
            shipment
        end
      end)

    case result do
      {:error, {:unchanged, shipment}} -> {:unchanged, shipment}
      result -> tap_broadcast(result, "selected")
    end
  end

  @doc "Gives up a held draft; its shippers and items are kept for the next user."
  def release_shipment(%MobileUser{} = mobile_user, id) do
    result =
      edit_draft(mobile_user, id, fn shipment ->
        shipment =
          shipment
          |> Ecto.Changeset.change(assigned_mobile_user_id: nil)
          |> Repo.audited_update!()

        log_event!(shipment, "released", mobile_user: mobile_user)
        shipment
      end)

    tap_broadcast(result, "released")
  end

  @doc """
  Creates one empty shipper for each pick-list `shipper_number` that does
  not already have a row, with `sequence` equal to that number. Calling it
  again changes nothing. Existing shippers are not renumbered.
  """
  def prepare_planned_shippers(%MobileUser{} = mobile_user, shipment_id) do
    edit_draft(mobile_user, shipment_id, fn shipment ->
      existing =
        from(s in Shipper, where: s.shipment_id == ^shipment.id, select: s.sequence)
        |> Repo.all()
        |> MapSet.new()

      (shipment.pick_list || [])
      |> Enum.map(& &1.shipper_number)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.reject(&MapSet.member?(existing, &1))
      |> Enum.each(fn number ->
        Repo.audited_insert!(%Shipper{
          organization_id: shipment.organization_id,
          shipment_id: shipment.id,
          sequence: number,
          name: "Shipper #{number}",
          kind: "new_shipper"
        })
      end)

      shipment
    end)
  end

  @doc "Adds the next shipper (\"Shipper N\") to a held draft shipment."
  def create_shipper(%MobileUser{} = mobile_user, shipment_id, attrs) do
    edit_draft(mobile_user, shipment_id, fn shipment ->
      sequence = next_shipper_sequence(shipment)

      Repo.audited_insert!(%Shipper{
        organization_id: shipment.organization_id,
        shipment_id: shipment.id,
        sequence: sequence,
        name: shipper_name(attrs, sequence),
        material_description: shipper_material_description(attrs)
      })
    end)
  end

  @doc "Renames a shipper on a held draft shipment."
  def update_shipper(%MobileUser{} = mobile_user, shipper_id, attrs) do
    with {:ok, shipper} <- fetch_mobile_shipper(mobile_user, shipper_id) do
      edit_draft(mobile_user, shipper.shipment_id, fn _shipment ->
        shipper
        |> Ecto.Changeset.change(
          name: shipper_name(attrs, shipper.sequence),
          material_description: shipper_material_description(attrs, shipper.material_description)
        )
        |> Repo.audited_update!()
      end)
    end
  end

  @doc "Removes a shipper (and its scanned items) from a held draft shipment."
  def delete_shipper(%MobileUser{} = mobile_user, shipper_id) do
    with {:ok, shipper} <- fetch_mobile_shipper(mobile_user, shipper_id) do
      edit_draft(mobile_user, shipper.shipment_id, fn _shipment -> Repo.delete!(shipper) end)
    end
  end

  @doc """
  Adds a received pallet or shipper to a held draft with every unit it still
  holds, as `pack_unit/4` does on the portal (`pack_as` is `"as_received"`
  or `"new_pallet"`). It ships under a new SSCC issued on approval. The unit must be at the
  shipment's origin site and not opened. Errors: `:unit_not_found`,
  `:unit_opened`, `:unit_shipped`, `:unit_empty`, `:already_in_shipment`,
  `:duplicate_scan` and `:serial_already_shipped`.
  """
  def add_unit(%MobileUser{} = mobile_user, shipment_id, sscc, pack_as \\ "as_received")
      when is_binary(sscc) and pack_as in ["as_received", "new_pallet"] do
    sscc = sscc |> String.trim() |> strip_sscc_ai()

    edit_draft(mobile_user, shipment_id, fn shipment ->
      case Packing.whole_unit(shipment.organization_id, shipment.origin_site_id, sscc) do
        {:ok, unit, serials} -> pack_whole_unit!(mobile_user.id, shipment, unit, serials, pack_as)
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp add_whole_unit!(scanner_id, shipment, unit, serials, parent_id \\ nil) do
    if Packing.unit_in_shipment?(shipment, unit), do: Repo.rollback(:already_in_shipment)
    serials |> Enum.map(& &1.batch_no) |> Enum.uniq() |> Enum.each(&ensure_batch_number!/1)

    Enum.each(serials, fn serial ->
      parsed = %{gtin: serial.gtin, serial: serial.serial}
      ensure_not_scanned!(shipment, parsed)
      ensure_not_committed!(shipment, parsed)
    end)

    kind = Packing.whole_kind(unit)
    sequence = next_shipper_sequence(shipment)

    shipper =
      Repo.audited_insert!(%Shipper{
        organization_id: shipment.organization_id,
        shipment_id: shipment.id,
        sequence: sequence,
        kind: kind,
        source_logistic_unit_id: unit.id,
        parent_shipper_id: parent_id,
        name: if(kind == "existing_pallet", do: "Pallet", else: "Shipper") <> " from #{unit.sscc}"
      })

    scanned_at = now()

    Enum.each(serials, fn serial ->
      Repo.audited_insert!(%ShipmentItem{
        organization_id: shipment.organization_id,
        shipment_id: shipment.id,
        shipper_id: shipper.id,
        raw_data_matrix: Packing.element_string(serial),
        gtin: serial.gtin,
        batch: serial.batch_no,
        serial: serial.serial,
        production_date: serial.production_date,
        expiry_date: serial.expiry_date,
        product_id: serial.product_id,
        batch_id: serial.batch_id,
        product_name: serial.product_name,
        product_source: "stock",
        validation_status: "ok",
        scanned_by_mobile_user_id: scanner_id,
        scanned_at: scanned_at
      })
    end)

    Repo.preload(shipper, :items)
  end

  @doc false
  def pack_unit(%Scope{} = scope, organization_id, shipment_id, sscc, pack_as)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      pack_unit(organization_id, shipment_id, sscc, pack_as)
    end
  end

  @doc """
  Adds a received pallet or shipper to a draft from the portal. `pack_as`
  is `"as_received"` (same contents, new SSCC) or `"new_pallet"` (onto the
  shipment's open new pallet, started if there is none; a received pallet
  goes on as its shippers). Every unit gets a new SSCC on approval.
  """
  def pack_unit(organization_id, shipment_id, sscc, pack_as)
      when pack_as in ["as_received", "new_pallet"] and is_binary(sscc) do
    sscc = sscc |> String.trim() |> strip_sscc_ai()

    result =
      edit_portal_draft(organization_id, shipment_id, fn shipment ->
        case Packing.whole_unit(organization_id, shipment.origin_site_id, sscc) do
          {:ok, unit, serials} -> pack_whole_unit!(nil, shipment, unit, serials, pack_as)
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    tap_broadcast(result, "updated")
  end

  def pack_unit(_organization_id, _shipment_id, _sscc, _pack_as), do: {:error, :invalid_pack_as}

  @doc false
  def pack_unit_on_pallet(%Scope{} = scope, organization_id, shipment_id, sscc, target)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_aggregate_pallet) do
      pack_unit_on_pallet(organization_id, shipment_id, sscc, target)
    end
  end

  @doc """
  Adds a received pallet or shipper onto one of the draft's new pallets:
  `target` is a new pallet's shipper id, or `:new` to start one. A received
  pallet goes on as its shippers. Returns `{:ok, pallet}`.
  """
  def pack_unit_on_pallet(organization_id, shipment_id, sscc, target) when is_binary(sscc) do
    sscc = sscc |> String.trim() |> strip_sscc_ai()

    result =
      edit_portal_draft(organization_id, shipment_id, fn shipment ->
        case Packing.whole_unit(organization_id, shipment.origin_site_id, sscc) do
          {:ok, unit, serials} ->
            if Packing.unit_in_shipment?(shipment, unit), do: Repo.rollback(:already_in_shipment)
            pallet = target_pallet!(shipment, target)
            place_on_pallet!(nil, shipment, unit, serials, pallet)
            pallet

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)

    tap_broadcast(result, "updated")
  end

  defp target_pallet!(shipment, :new) do
    Repo.audited_insert!(%Shipper{
      organization_id: shipment.organization_id,
      shipment_id: shipment.id,
      sequence: next_shipper_sequence(shipment),
      kind: "new_pallet",
      name: "Pallet #{next_shipper_sequence(shipment)}"
    })
  end

  defp target_pallet!(shipment, pallet_id) do
    case Repo.get_by(Shipper, id: to_id(pallet_id), shipment_id: shipment.id, kind: "new_pallet") do
      nil -> Repo.rollback(:invalid_target)
      pallet -> pallet
    end
  end

  @doc """
  What a received SSCC at the draft's origin site would bring in, for the
  packing choice: `{:ok, %{sscc, kind, units, shippers}}` or the errors of
  `Packing.whole_unit/3`.
  """
  def packable_unit(organization_id, shipment_id, sscc) when is_binary(sscc) do
    shipment = Repo.get_by!(Shipment, id: shipment_id, organization_id: organization_id)
    sscc = sscc |> String.trim() |> strip_sscc_ai()

    with {:ok, unit, serials} <-
           Packing.whole_unit(organization_id, shipment.origin_site_id, sscc) do
      {:ok,
       %{
         sscc: unit.sscc,
         kind: unit.kind,
         units: length(serials),
         shippers: length(Packing.child_units(unit)),
         products: serials |> Enum.map(& &1.product_name) |> Enum.uniq() |> Enum.reject(&is_nil/1)
       }}
    end
  end

  defp strip_sscc_ai("00" <> rest) when byte_size(rest) == 18, do: rest
  defp strip_sscc_ai(sscc), do: sscc

  defp pack_whole_unit!(scanner_id, shipment, unit, serials, "as_received"),
    do: add_whole_unit!(scanner_id, shipment, unit, serials)

  defp pack_whole_unit!(scanner_id, shipment, unit, serials, "new_pallet") do
    if Packing.unit_in_shipment?(shipment, unit), do: Repo.rollback(:already_in_shipment)
    place_on_pallet!(scanner_id, shipment, unit, serials, open_new_pallet!(shipment))
  end

  defp place_on_pallet!(scanner_id, shipment, unit, serials, pallet) do
    case Packing.whole_kind(unit) do
      "existing_shipper" ->
        add_whole_unit!(scanner_id, shipment, unit, serials, pallet.id)

      "existing_pallet" ->
        children = Packing.child_units(unit)
        if children == [], do: Repo.rollback(:pallet_has_no_shippers)

        Enum.each(children, fn child ->
          case Packing.whole_unit(shipment.organization_id, shipment.origin_site_id, child.sscc) do
            {:ok, child, child_serials} ->
              add_whole_unit!(scanner_id, shipment, child, child_serials, pallet.id)

            {:error, _reason} ->
              :ok
          end
        end)

        pallet
    end
  end

  defp open_new_pallet!(shipment) do
    case Repo.one(
           from sh in Shipper,
             where: sh.shipment_id == ^shipment.id and sh.kind == "new_pallet",
             order_by: [desc: sh.sequence],
             limit: 1
         ) do
      %Shipper{} = pallet ->
        pallet

      nil ->
        sequence = next_shipper_sequence(shipment)

        Repo.audited_insert!(%Shipper{
          organization_id: shipment.organization_id,
          shipment_id: shipment.id,
          sequence: sequence,
          kind: "new_pallet",
          name: "Pallet #{sequence}"
        })
    end
  end

  @doc false
  def break_bulk_lookup(%Scope{} = scope, organization_id, shipment_id, code)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      break_bulk_lookup(organization_id, shipment_id, code)
    end
  end

  @doc """
  Finds the in-stock pack a scanned SGTIN code names at the shipment's
  origin site, for break bulk. Errors: `:not_in_stock`, `:already_in_shipment`,
  `:serial_already_shipped` and `{:invalid_scan, reason}`.
  """
  def break_bulk_lookup(organization_id, shipment_id, code) when is_binary(code) do
    shipment = Repo.get_by!(Shipment, id: shipment_id, organization_id: organization_id)

    with {:ok, parsed} <- parse_data_matrix(String.trim(code)),
         {:ok, pack} <- Packing.stock_pack(organization_id, shipment.origin_site_id, parsed),
         :ok <- pack_free?(shipment, pack) do
      {:ok, Map.put(pack, :source_in_stock, Packing.in_stock_count(pack.logistic_unit_id))}
    end
  end

  defp pack_free?(shipment, pack) do
    cond do
      Repo.exists?(
        from i in ShipmentItem,
          where: i.shipment_id == ^shipment.id and i.gtin == ^pack.gtin,
          where: i.serial == ^pack.serial
      ) ->
        {:error, :already_in_shipment}

      Repo.exists?(
        from r in SerialReservation,
          where: r.barcode == ^pack.gtin and r.serial == ^pack.serial,
          where: r.shipment_id != ^shipment.id
      ) ->
        {:error, :serial_already_shipped}

      true ->
        :ok
    end
  end

  @doc false
  def create_break_bulk_shipper(%Scope{} = scope, organization_id, shipment_id, packs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      create_break_bulk_shipper(organization_id, shipment_id, packs)
    end
  end

  @doc """
  Puts scanned packs (`[%{gtin, serial}]`, any product, batch or source
  shipper) into a new shipper on a draft. Each pack is checked again
  inside the transaction. The shipper gets its SSCC on approval.
  """
  def create_break_bulk_shipper(organization_id, shipment_id, packs) when is_list(packs) do
    result =
      edit_portal_draft(organization_id, shipment_id, fn shipment ->
        if packs == [], do: Repo.rollback(:no_packs)

        serials =
          packs
          |> Enum.uniq_by(&{&1.gtin, &1.serial})
          |> Enum.map(fn pack ->
            case Packing.stock_pack(organization_id, shipment.origin_site_id, pack) do
              {:ok, serial} -> serial
              {:error, reason} -> Repo.rollback({reason, pack.serial})
            end
          end)

        sequence = next_shipper_sequence(shipment)

        shipper =
          Repo.audited_insert!(%Shipper{
            organization_id: shipment.organization_id,
            shipment_id: shipment.id,
            sequence: sequence,
            kind: "new_shipper",
            name: "Shipper #{sequence}"
          })

        scanned_at = now()

        Enum.each(serials, fn serial ->
          parsed = %{gtin: serial.gtin, serial: serial.serial}
          ensure_not_scanned!(shipment, parsed)
          ensure_not_committed!(shipment, parsed)
          insert_stock_item!(nil, shipment, shipper, serial, scanned_at)
        end)

        Repo.preload(shipper, :items)
      end)

    tap_broadcast(result, "updated")
  end

  defp insert_stock_item!(scanner_id, shipment, shipper, serial, scanned_at) do
    ensure_batch_number!(serial.batch_no)

    Repo.audited_insert!(%ShipmentItem{
      organization_id: shipment.organization_id,
      shipment_id: shipment.id,
      shipper_id: shipper.id,
      raw_data_matrix: Packing.element_string(serial),
      gtin: serial.gtin,
      batch: serial.batch_no,
      serial: serial.serial,
      production_date: serial.production_date,
      expiry_date: serial.expiry_date,
      product_id: serial.product_id,
      batch_id: serial.batch_id,
      product_name: serial.product_name,
      product_source: "stock",
      validation_status: "ok",
      scanned_by_mobile_user_id: scanner_id,
      scanned_at: scanned_at
    })
  end

  @doc false
  def search_pack_products(%Scope{} = scope, organization_id, shipment_id, term)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      shipment = Repo.get_by!(Shipment, id: shipment_id, organization_id: organization_id)
      {:ok, Packing.search_products(shipment, term)}
    end
  end

  @doc "Received pallets and shippers with free stock at the shipment's origin site."
  def pack_received_units(%Scope{} = scope, organization_id, shipment_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      shipment = Repo.get_by!(Shipment, id: shipment_id, organization_id: organization_id)
      {:ok, Packing.received_units(shipment)}
    end
  end

  @doc false
  def pack_product_stock(%Scope{} = scope, organization_id, shipment_id, product_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      shipment = Repo.get_by!(Shipment, id: shipment_id, organization_id: organization_id)
      {:ok, Packing.product_stock(shipment, product_id)}
    end
  end

  @doc false
  def find_pack_product_by_gtin(%Scope{} = scope, organization_id, shipment_id, gtin)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      shipment = Repo.get_by!(Shipment, id: shipment_id, organization_id: organization_id)

      case Packing.product_by_gtin(shipment, gtin) do
        nil -> {:error, :product_not_in_stock}
        product -> {:ok, product}
      end
    end
  end

  @doc false
  def find_pack_by_serial(%Scope{} = scope, organization_id, shipment_id, serial)
      when scope.organization_id == organization_id and is_binary(serial) do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      shipment = Repo.get_by!(Shipment, id: shipment_id, organization_id: organization_id)

      from(s in StockSerial,
        join: b in assoc(s, :batch),
        left_join: p in assoc(b, :product),
        left_join: u in assoc(s, :logistic_unit),
        where: s.organization_id == ^organization_id and s.site_id == ^shipment.origin_site_id,
        where: s.serial == ^String.trim(serial) and s.status in [:in_stock, :unseen],
        select: %{
          gtin: s.gtin,
          serial: s.serial,
          product_name: p.generic_name,
          batch_no: b.batch_no,
          source_sscc: u.sscc
        },
        limit: 2
      )
      |> Repo.all()
      |> case do
        [pack] -> {:ok, pack}
        [] -> {:error, :not_found}
        _many -> {:error, :ambiguous_serial}
      end
    end
  end

  @doc false
  def add_scanned_pack(%Scope{} = scope, organization_id, shipment_id, code, target)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      add_scanned_pack(organization_id, shipment_id, code, target)
    end
  end

  @doc """
  Puts one scanned pack (a GS1 DataMatrix with GTIN and serial) into the
  draft's break-bulk shipper `target` (see `add_packs/5`). Returns
  `{:ok, %{serial, shipper}}`. Errors: those of `break_bulk_lookup/3`.
  """
  def add_scanned_pack(organization_id, shipment_id, code, target \\ :latest)
      when is_binary(code) do
    with {:ok, pack} <- break_bulk_lookup(organization_id, shipment_id, code) do
      result =
        edit_portal_draft(organization_id, shipment_id, fn shipment ->
          serial =
            case Packing.stock_pack(organization_id, shipment.origin_site_id, pack) do
              {:ok, serial} -> serial
              {:error, reason} -> Repo.rollback(reason)
            end

          parsed = %{gtin: serial.gtin, serial: serial.serial}
          ensure_not_scanned!(shipment, parsed)
          ensure_not_committed!(shipment, parsed)
          shipper = break_bulk_target!(shipment, target)
          insert_stock_item!(nil, shipment, shipper, serial, now())
          %{serial: serial, shipper: shipper}
        end)

      tap_broadcast(result, "updated")
    end
  end

  @doc false
  def add_packs(%Scope{} = scope, organization_id, shipment_id, source, count, target)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      add_packs(organization_id, shipment_id, source, count, target)
    end
  end

  @doc """
  Break bulk by selection: takes `count` free packs of a batch out of one
  received unit (`logistic_unit_id`, nil for packs in no unit) into the
  draft's break-bulk shipper `target`: a new shipper's id, `:latest` (the
  newest, started if there is none) or `{:new, pallet_id | nil}` to start
  one, optionally on a new pallet. Returns `{:ok, shipper}`. Errors:
  `:not_enough_packs`, `:invalid_target` and the draft errors.
  """
  def add_packs(organization_id, shipment_id, source, count, target \\ :latest)

  def add_packs(organization_id, shipment_id, %{batch_id: batch_id} = source, count, target)
      when is_integer(count) and count > 0 do
    result =
      edit_portal_draft(organization_id, shipment_id, fn shipment ->
        serials =
          Packing.free_packs(shipment, batch_id, Map.get(source, :logistic_unit_id), count)

        if length(serials) < count do
          if Packing.short_unit?(Map.get(source, :logistic_unit_id)),
            do: Repo.rollback(:unit_short),
            else: Repo.rollback(:not_enough_packs)
        end

        shipper = break_bulk_target!(shipment, target)
        scanned_at = now()

        Enum.each(serials, fn serial ->
          parsed = %{gtin: serial.gtin, serial: serial.serial}
          ensure_not_scanned!(shipment, parsed)
          ensure_not_committed!(shipment, parsed)
          insert_stock_item!(nil, shipment, shipper, serial, scanned_at)
        end)

        Repo.preload(shipper, :items, force: true)
      end)

    tap_broadcast(result, "updated")
  end

  def add_packs(_organization_id, _shipment_id, _source, _count, _target),
    do: {:error, :invalid_count}

  defp break_bulk_target!(shipment, :latest), do: open_break_bulk_shipper!(shipment)

  defp break_bulk_target!(shipment, {:new, pallet_id}) do
    parent_id =
      case pallet_id do
        nil -> nil
        id -> target_pallet!(shipment, id).id
      end

    sequence = next_shipper_sequence(shipment)

    Repo.audited_insert!(%Shipper{
      organization_id: shipment.organization_id,
      shipment_id: shipment.id,
      sequence: sequence,
      kind: "new_shipper",
      name: "Shipper #{sequence}",
      parent_shipper_id: parent_id
    })
  end

  defp break_bulk_target!(shipment, shipper_id) do
    case Repo.get_by(Shipper,
           id: to_id(shipper_id),
           shipment_id: shipment.id,
           kind: "new_shipper"
         ) do
      nil -> Repo.rollback(:invalid_target)
      shipper -> shipper
    end
  end

  defp open_break_bulk_shipper!(shipment) do
    case Repo.one(
           from sh in Shipper,
             where: sh.shipment_id == ^shipment.id and sh.kind == "new_shipper",
             where: is_nil(sh.parent_shipper_id),
             order_by: [desc: sh.sequence],
             limit: 1
         ) do
      %Shipper{} = shipper ->
        shipper

      nil ->
        sequence = next_shipper_sequence(shipment)

        Repo.audited_insert!(%Shipper{
          organization_id: shipment.organization_id,
          shipment_id: shipment.id,
          sequence: sequence,
          kind: "new_shipper",
          name: "Shipper #{sequence}"
        })
    end
  end

  @doc false
  def remove_packed_unit(%Scope{} = scope, organization_id, shipment_id, shipper_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      remove_packed_unit(organization_id, shipment_id, shipper_id)
    end
  end

  @doc "Takes a packed unit (and, for a new pallet, what is on it) out of a draft."
  def remove_packed_unit(organization_id, shipment_id, shipper_id) do
    result =
      edit_portal_draft(organization_id, shipment_id, fn shipment ->
        shipper = Repo.get_by(Shipper, id: shipper_id, shipment_id: shipment.id)
        if is_nil(shipper), do: Repo.rollback(:not_found)

        Repo.delete_all(from sh in Shipper, where: sh.parent_shipper_id == ^shipper.id)
        Repo.delete!(shipper)
        prune_empty!(shipment)
        shipper
      end)

    tap_broadcast(result, "updated")
  end

  @doc false
  def remove_packs(%Scope{} = scope, organization_id, shipment_id, item_ids)
      when scope.organization_id == organization_id and is_list(item_ids) do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      result =
        edit_portal_draft(organization_id, shipment_id, fn shipment ->
          ids = item_ids |> Enum.map(&to_id/1) |> Enum.uniq()
          if ids == [] or Enum.any?(ids, &is_nil/1), do: Repo.rollback(:no_packs)

          {count, _} =
            Repo.delete_all(
              from i in ShipmentItem,
                where: i.shipment_id == ^shipment.id and i.id in ^ids,
                where:
                  i.shipper_id in subquery(
                    from sh in Shipper,
                      where: sh.shipment_id == ^shipment.id and sh.kind == "new_shipper",
                      select: sh.id
                  )
            )

          if count != length(ids), do: Repo.rollback(:invalid_pack)
          prune_empty!(shipment)
          count
        end)

      tap_broadcast(result, "updated")
    end
  end

  @doc false
  def move_shippers_to_pallet(%Scope{} = scope, organization_id, shipment_id, shipper_ids, target)
      when scope.organization_id == organization_id and is_list(shipper_ids) do
    with :ok <- Authorization.authorize(scope, :dist_aggregate_pallet) do
      result =
        edit_portal_draft(organization_id, shipment_id, fn shipment ->
          ids = shipper_ids |> Enum.map(&to_id/1) |> Enum.uniq()
          if ids == [] or Enum.any?(ids, &is_nil/1), do: Repo.rollback(:no_shippers)

          count =
            Repo.aggregate(
              from(sh in Shipper,
                where: sh.shipment_id == ^shipment.id and sh.id in ^ids,
                where: sh.kind in ["new_shipper", "existing_shipper"],
                where: is_nil(sh.parent_shipper_id)
              ),
              :count
            )

          if count != length(ids), do: Repo.rollback(:invalid_shipper)
          pallet = target_pallet!(shipment, target)

          Repo.update_all(from(sh in Shipper, where: sh.id in ^ids),
            set: [parent_shipper_id: pallet.id, updated_at: now()]
          )

          prune_empty!(shipment)
          pallet
        end)

      tap_broadcast(result, "updated")
    end
  end

  @doc false
  def take_off_pallet(%Scope{} = scope, organization_id, shipment_id, shipper_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_aggregate_pallet) do
      result =
        edit_portal_draft(organization_id, shipment_id, fn shipment ->
          shipper = Repo.get_by(Shipper, id: to_id(shipper_id), shipment_id: shipment.id)

          if is_nil(shipper) or is_nil(shipper.parent_shipper_id),
            do: Repo.rollback(:invalid_shipper)

          shipper =
            shipper
            |> Ecto.Changeset.change(parent_shipper_id: nil)
            |> Repo.audited_update!()

          prune_empty!(shipment)
          shipper
        end)

      tap_broadcast(result, "updated")
    end
  end

  @doc false
  def move_packs(%Scope{} = scope, organization_id, shipment_id, item_ids, target)
      when scope.organization_id == organization_id and is_list(item_ids) do
    with :ok <- Authorization.authorize(scope, :dist_pack_shipper) do
      move_packs(organization_id, shipment_id, item_ids, target)
    end
  end

  @doc """
  Moves loose packs between the draft's break-bulk shippers. `target` is a
  break-bulk shipper's id or `:new` to start one. Shippers left empty are
  removed. Returns `{:ok, shipper}`. Errors: `:no_packs`, `:invalid_pack`
  and `:invalid_target`.
  """
  def move_packs(organization_id, shipment_id, item_ids, target) do
    result =
      edit_portal_draft(organization_id, shipment_id, fn shipment ->
        ids = item_ids |> Enum.map(&to_id/1) |> Enum.uniq()
        if ids == [] or Enum.any?(ids, &is_nil/1), do: Repo.rollback(:no_packs)

        count =
          Repo.aggregate(
            from(i in ShipmentItem,
              join: sh in Shipper,
              on: sh.id == i.shipper_id,
              where: i.shipment_id == ^shipment.id and i.id in ^ids,
              where: sh.kind == "new_shipper"
            ),
            :count
          )

        if count != length(ids), do: Repo.rollback(:invalid_pack)
        shipper = break_bulk_target!(shipment, if(target == :new, do: {:new, nil}, else: target))

        Repo.update_all(from(i in ShipmentItem, where: i.id in ^ids),
          set: [shipper_id: shipper.id, updated_at: now()]
        )

        prune_empty!(shipment)
        shipper
      end)

    tap_broadcast(result, "updated")
  end

  defp prune_empty!(shipment) do
    Repo.delete_all(
      from sh in Shipper,
        as: :shipper,
        where: sh.shipment_id == ^shipment.id and sh.kind == "new_shipper",
        where: not exists(from i in ShipmentItem, where: i.shipper_id == parent_as(:shipper).id)
    )

    Repo.delete_all(
      from sh in Shipper,
        as: :pallet,
        where: sh.shipment_id == ^shipment.id and sh.kind == "new_pallet",
        where: not exists(from c in Shipper, where: c.parent_shipper_id == parent_as(:pallet).id)
    )

    :ok
  end

  @doc false
  def submit_packed_shipment(%Scope{} = scope, organization_id, user, shipment_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_shipment_dispatch) do
      submit_packed_shipment(organization_id, user, shipment_id)
    end
  end

  @doc "Submits a draft packed on the portal for approval, as `submit_shipment/2` does for mobile."
  def submit_packed_shipment(organization_id, user, shipment_id) do
    result =
      edit_portal_draft(organization_id, shipment_id, fn shipment ->
        shipment = preload_shipment(shipment)

        case validate_shipment(shipment) do
          [] -> :ok
          problems -> Repo.rollback({:invalid, problems})
        end

        with {:error, reason} <- check_batch_numbers(shipment), do: Repo.rollback(reason)

        reserve_serials!(shipment)

        shipment =
          shipment
          |> Ecto.Changeset.change(
            status: "submitted",
            submitted_at: now(),
            rejection_reason: nil,
            rejected_at: nil,
            rejected_by_id: nil
          )
          |> Repo.audited_update!()

        log_event!(shipment, "submitted", user: user)
        shipment
      end)

    tap_broadcast(result, "submitted")
  end

  defp maybe_auto_approve_mobile_shipment({:ok, shipment} = submitted, mobile_user) do
    auto_approve? =
      Repo.one(
        from organization in Organization,
          where: organization.id == ^shipment.organization_id,
          select: organization.auto_approve_distributor_shipments
      )

    if auto_approve? do
      case approve_shipment_as(shipment.organization_id, [mobile_user: mobile_user], shipment.id) do
        {:ok, approved} -> {:ok, approved}
        _error -> submitted
      end
    else
      submitted
    end
  end

  defp maybe_auto_approve_mobile_shipment(result, _mobile_user), do: result

  defp edit_portal_draft(organization_id, shipment_id, fun) do
    Repo.transaction(fn ->
      shipment = lock_shipment!(organization_id, shipment_id)

      cond do
        shipment.status != "draft" -> Repo.rollback({:invalid_state, shipment.status})
        shipment.assigned_mobile_user_id -> Repo.rollback(:held_by_mobile)
        true -> :ok
      end

      result = fun.(shipment)

      shipment
      |> Ecto.Changeset.change(updated_at: now())
      |> Repo.audited_update!()

      result
    end)
  end

  @doc """
  Wraps shippers of a held draft onto a new pallet, which gets its own SSCC
  on approval. Only shippers (new or received) that are not already on a
  pallet can be wrapped. Errors: `:no_shippers` and `:invalid_shipper`.
  """
  def wrap_in_pallet(%MobileUser{} = mobile_user, shipment_id, shipper_ids, attrs \\ %{})
      when is_list(shipper_ids) do
    edit_draft(mobile_user, shipment_id, &wrap_shippers!(&1, shipper_ids, attrs))
  end

  @doc false
  def wrap_shippers_on_pallet(%Scope{} = scope, organization_id, shipment_id, shipper_ids)
      when scope.organization_id == organization_id and is_list(shipper_ids) do
    with :ok <- Authorization.authorize(scope, :dist_aggregate_pallet) do
      result =
        edit_portal_draft(organization_id, shipment_id, &wrap_shippers!(&1, shipper_ids, %{}))

      tap_broadcast(result, "updated")
    end
  end

  @doc false
  def unwrap_shipment_pallet(%Scope{} = scope, organization_id, shipment_id, pallet_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :dist_aggregate_pallet) do
      result =
        edit_portal_draft(organization_id, shipment_id, fn shipment ->
          case Repo.get_by(Shipper,
                 id: to_id(pallet_id),
                 shipment_id: shipment.id,
                 kind: "new_pallet"
               ) do
            nil ->
              Repo.rollback(:invalid_shipper)

            pallet ->
              Repo.update_all(from(sh in Shipper, where: sh.parent_shipper_id == ^pallet.id),
                set: [parent_shipper_id: nil, updated_at: now()]
              )

              Repo.delete!(pallet)
          end
        end)

      tap_broadcast(result, "updated")
    end
  end

  defp wrap_shippers!(shipment, shipper_ids, attrs) do
    ids = shipper_ids |> Enum.map(&to_id/1) |> Enum.uniq()
    if ids == [] or Enum.any?(ids, &is_nil/1), do: Repo.rollback(:no_shippers)

    shippers =
      Repo.all(
        from sh in Shipper,
          where: sh.shipment_id == ^shipment.id and sh.id in ^ids,
          where: sh.kind in ["new_shipper", "existing_shipper"],
          where: is_nil(sh.parent_shipper_id)
      )

    if length(shippers) != length(ids), do: Repo.rollback(:invalid_shipper)

    sequence = next_shipper_sequence(shipment)

    pallet =
      Repo.audited_insert!(%Shipper{
        organization_id: shipment.organization_id,
        shipment_id: shipment.id,
        sequence: sequence,
        kind: "new_pallet",
        name: shipper_name(attrs, sequence, "Pallet"),
        material_description: shipper_material_description(attrs)
      })

    Repo.update_all(from(sh in Shipper, where: sh.id in ^ids),
      set: [parent_shipper_id: pallet.id, updated_at: now()]
    )

    Repo.preload(pallet, :children)
  end

  @doc "Takes a new pallet apart again; its shippers stay in the shipment."
  def unwrap_pallet(%MobileUser{} = mobile_user, pallet_id) do
    with {:ok, pallet} <- fetch_mobile_shipper(mobile_user, pallet_id),
         :ok <- ensure_kind(pallet, "new_pallet") do
      edit_draft(mobile_user, pallet.shipment_id, fn _shipment -> Repo.delete!(pallet) end)
    end
  end

  @doc """
  Puts more shippers of a held draft onto one of its new pallets. Only
  shippers (new or received) not already on a pallet can be added. Errors:
  `:no_shippers` and `:invalid_shipper`.
  """
  def add_to_pallet(%MobileUser{} = mobile_user, pallet_id, shipper_ids)
      when is_list(shipper_ids) do
    with {:ok, pallet} <- fetch_mobile_shipper(mobile_user, pallet_id),
         :ok <- ensure_kind(pallet, "new_pallet") do
      edit_draft(mobile_user, pallet.shipment_id, &put_on_pallet!(&1, pallet, shipper_ids))
    end
  end

  defp put_on_pallet!(shipment, pallet, shipper_ids) do
    ids = shipper_ids |> Enum.map(&to_id/1) |> Enum.uniq()
    if ids == [] or Enum.any?(ids, &is_nil/1), do: Repo.rollback(:no_shippers)

    {count, _} =
      Repo.update_all(
        from(sh in Shipper,
          where: sh.shipment_id == ^shipment.id and sh.id in ^ids,
          where: sh.kind in ["new_shipper", "existing_shipper"],
          where: is_nil(sh.parent_shipper_id)
        ),
        set: [parent_shipper_id: pallet.id, updated_at: now()]
      )

    if count != length(ids), do: Repo.rollback(:invalid_shipper)
    Repo.preload(pallet, :children, force: true)
  end

  @doc """
  Takes one shipper off its new pallet; it stays in the shipment. A pallet
  left empty is removed. Errors: `:invalid_shipper`.
  """
  def remove_from_pallet(%MobileUser{} = mobile_user, shipper_id) do
    with {:ok, shipper} <- fetch_mobile_shipper(mobile_user, shipper_id) do
      edit_draft(mobile_user, shipper.shipment_id, &take_off_pallet!(&1, shipper))
    end
  end

  defp take_off_pallet!(_shipment, %Shipper{parent_shipper_id: nil}),
    do: Repo.rollback(:invalid_shipper)

  defp take_off_pallet!(shipment, shipper) do
    shipper =
      shipper
      |> Ecto.Changeset.change(parent_shipper_id: nil)
      |> Repo.audited_update!()

    prune_empty!(shipment)
    shipper
  end

  defp ensure_kind(%Shipper{kind: kind}, kind), do: :ok
  defp ensure_kind(_shipper, _kind), do: {:error, :invalid_shipper}

  defp next_shipper_sequence(shipment) do
    Repo.one(
      from sh in Shipper,
        where: sh.shipment_id == ^shipment.id,
        select: coalesce(max(sh.sequence), 0)
    ) + 1
  end

  defp to_id(value) when is_integer(value), do: value

  defp to_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {id, ""} -> id
      _ -> nil
    end
  end

  defp to_id(_value), do: nil

  defp shipper_name(attrs, sequence, label \\ "Shipper") do
    case String.trim(
           to_string(
             attrs["temporary_label"] || attrs[:temporary_label] || attrs["name"] || attrs[:name] ||
               ""
           )
         ) do
      "" -> "#{label} #{sequence}"
      name -> name
    end
  end

  defp shipper_material_description(attrs, fallback \\ nil) do
    case Map.get(attrs, "material_description", Map.get(attrs, :material_description, fallback)) do
      value when is_binary(value) -> String.trim(value)
      value -> value
    end
  end

  @doc """
  Records one scanned unit into a shipper. `attrs["raw_data_matrix"]` is the
  authoritative GS1 payload; if the app also sends its own parsed `gtin`,
  `batch`, `serial`, `production_date` or `expiry_date`, they must agree with
  the server's parse or the scan is rejected (`:parsed_mismatch`).

  Product details are resolved before the draft is locked (see
  `ProductLookup`). When the shipper's sequence has pick-list lines,
  `attrs["line"]` must name the line being packed (`gtin` and `batch`).
  The scan is rejected unless it is that product and the line is still
  short. The unit is then checked for duplicates in this shipment and for
  serials committed to another submitted/approved shipment, and stored
  with a `validation_status` against the organization's received batches.
  """
  def scan_item(%MobileUser{} = mobile_user, shipper_id, attrs) do
    with {:ok, shipper} <- fetch_mobile_shipper(mobile_user, shipper_id),
         {:ok, parsed} <- parse_data_matrix(attrs["raw_data_matrix"] || attrs[:raw_data_matrix]),
         :ok <- compare_client_reading(parsed, attrs),
         {:ok, product} <- lookup_product(mobile_user.organization_id, parsed.gtin) do
      edit_draft(mobile_user, shipper.shipment_id, fn shipment ->
        record_scan(mobile_user, shipment, shipper.id, parsed, product, attrs)
      end)
    end
  end

  defp record_scan(mobile_user, shipment, shipper_id, parsed, product, attrs) do
    shipper = Repo.get_by(Shipper, id: shipper_id, shipment_id: shipment.id)
    if is_nil(shipper), do: Repo.rollback(:not_found)
    if shipper.kind != "new_shipper", do: Repo.rollback(:whole_unit)

    ensure_planned_line!(shipment, shipper, parsed, attrs)
    ensure_not_scanned!(shipment, parsed)
    ensure_not_committed!(shipment, parsed)

    insert_item!(
      mobile_user,
      shipment,
      shipper,
      parsed,
      product,
      attrs["raw_data_matrix"] || attrs[:raw_data_matrix]
    )
  end

  defp ensure_planned_line!(shipment, shipper, parsed, attrs) do
    lines =
      (shipment.pick_list || [])
      |> Enum.filter(&(&1.shipper_number == shipper.sequence))

    if lines == [] do
      :ok
    else
      case requested_line(attrs) do
        nil ->
          Repo.rollback(:line_required)

        requested ->
          case Enum.find(lines, &line_selected?(&1, requested)) do
            nil ->
              Repo.rollback(:wrong_line)

            line ->
              cond do
                not scan_matches_line?(parsed, line) -> Repo.rollback(:wrong_line)
                line_packed_count(shipper, line) >= line.quantity -> Repo.rollback(:line_full)
                true -> :ok
              end
          end
      end
    end
  end

  defp requested_line(attrs) do
    line = attrs["line"] || attrs[:line]

    case line do
      %{} = line ->
        gtin = line["gtin"] || line[:gtin]

        if gtin in [nil, ""] do
          nil
        else
          %{gtin: to_string(gtin), batch: blank_line_batch(line["batch"] || line[:batch])}
        end

      _ ->
        nil
    end
  end

  defp blank_line_batch(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_line_batch(value), do: value

  defp line_selected?(line, requested) do
    same_gtin?(line.gtin, requested.gtin) and
      (is_nil(line.batch) or line.batch == requested.batch)
  end

  defp scan_matches_line?(parsed, line) do
    same_gtin?(parsed.gtin, line.gtin) and
      (is_nil(line.batch) or parsed.batch_no == line.batch)
  end

  defp same_gtin?(left, right) do
    case {ThamaniDawa.Gtin.normalize(to_string(left || "")),
          ThamaniDawa.Gtin.normalize(to_string(right || ""))} do
      {{:ok, a}, {:ok, b}} -> a == b
      _ -> to_string(left || "") == to_string(right || "")
    end
  end

  defp line_packed_count(shipper, line) do
    from(i in ShipmentItem, where: i.shipper_id == ^shipper.id, select: {i.gtin, i.batch})
    |> Repo.all()
    |> Enum.count(fn {gtin, batch} ->
      same_gtin?(gtin, line.gtin) and (is_nil(line.batch) or batch == line.batch)
    end)
  end

  defp parse_data_matrix(raw) when is_binary(raw) and raw != "" do
    case GS1Decoder.parse(raw) do
      {:ok, %{gtin: nil}} -> {:error, {:invalid_scan, :missing_gtin}}
      {:ok, %{serial: nil}} -> {:error, {:invalid_scan, :missing_serial}}
      {:ok, parsed} -> {:ok, parsed}
      {:error, reason} -> {:error, {:invalid_scan, {:unreadable, reason}}}
    end
  end

  defp parse_data_matrix(_raw), do: {:error, {:invalid_scan, :missing_data_matrix}}

  @client_fields [
    {"gtin", :gtin},
    {"batch", :batch_no},
    {"serial", :serial},
    {"production_date", :production_date},
    {"expiry_date", :expiry_date}
  ]

  @doc false
  def compare_client_reading(parsed, attrs) do
    mismatched =
      Enum.filter(@client_fields, fn {param, field} ->
        case attrs[param] do
          value when value in [nil, ""] -> false
          value -> normalize_reading(value, field) != Map.get(parsed, field)
        end
      end)

    if mismatched == [], do: :ok, else: {:error, :parsed_mismatch}
  end

  defp normalize_reading(value, field) when field in [:production_date, :expiry_date] do
    value = to_string(value)

    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> parse_yymmdd(value)
    end
  end

  defp normalize_reading(value, :gtin) do
    case ThamaniDawa.Gtin.normalize(to_string(value)) do
      {:ok, gtin} -> gtin
      _ -> value
    end
  end

  defp normalize_reading(value, _field), do: value |> to_string() |> String.trim()

  defp parse_yymmdd(<<yy::binary-size(2), mm::binary-size(2), dd::binary-size(2)>> = value) do
    with {year, ""} <- Integer.parse(yy),
         {month, ""} <- Integer.parse(mm),
         {day, ""} <- Integer.parse(dd),
         {:ok, date} <- Date.new(2000 + year, month, max(day, 1)) do
      if day == 0, do: Date.end_of_month(date), else: date
    else
      _ -> value
    end
  end

  defp parse_yymmdd(value), do: value

  defp lookup_product(organization_id, gtin) do
    case ProductLookup.lookup(organization_id, gtin) do
      {:ok, product} -> {:ok, product}
      {:error, :gtin_not_found} -> {:error, {:invalid_scan, :gtin_not_found, gtin}}
    end
  end

  defp ensure_not_scanned!(shipment, parsed) do
    if Repo.exists?(
         from i in ShipmentItem,
           where: i.shipment_id == ^shipment.id,
           where: i.gtin == ^parsed.gtin and i.serial == ^parsed.serial
       ),
       do: Repo.rollback(:duplicate_scan)
  end

  defp ensure_not_committed!(shipment, parsed) do
    if Repo.exists?(
         from r in SerialReservation,
           where: r.barcode == ^parsed.gtin and r.serial == ^parsed.serial,
           where: r.shipment_id != ^shipment.id
       ),
       do: Repo.rollback(:serial_already_shipped)
  end

  defp insert_item!(mobile_user, shipment, shipper, parsed, product, raw) do
    {validation_status, batch} = known_unit_status(shipment.organization_id, parsed)

    Repo.audited_insert!(%ShipmentItem{
      organization_id: shipment.organization_id,
      shipment_id: shipment.id,
      shipper_id: shipper.id,
      raw_data_matrix: raw,
      gtin: parsed.gtin,
      batch: parsed.batch_no,
      serial: parsed.serial,
      production_date: parsed.production_date || (batch && batch.manufacture_date),
      expiry_date: parsed.expiry_date,
      product_id: product.product_id || (batch && batch.product_id),
      batch_id: batch && batch.id,
      product_name: product.product_name,
      product_source: product.source,
      validation_status: validation_status,
      scanned_by_mobile_user_id: mobile_user.id,
      scanned_at: now()
    })
  end

  @doc """
  Checks a scanned unit against the organization's received batches:
  `"ok"` when a received batch carries the GTIN + serial with matching
  batch number and dates, `"data_mismatch"` when the serial is known but
  its details differ, and `"unknown_serial"` otherwise.
  """
  def known_unit_status(organization_id, parsed) do
    batches =
      Repo.all(
        from b in Batch,
          where: b.organization_id == ^organization_id,
          where:
            b.gtin == ^parsed.gtin and
              (b.serial == ^parsed.serial or ^parsed.serial in b.serials),
          where: not is_nil(b.received_at),
          order_by: [asc: b.id]
      )

    case batches do
      [] ->
        {"unknown_serial", nil}

      [first | _] ->
        case Enum.find(batches, &unit_matches_batch?(&1, parsed)) do
          nil -> {"data_mismatch", first}
          batch -> {"ok", batch}
        end
    end
  end

  defp unit_matches_batch?(batch, parsed) do
    batch.batch_no == parsed.batch_no and batch.expiry_date == parsed.expiry_date and
      (is_nil(parsed.production_date) or is_nil(batch.manufacture_date) or
         batch.manufacture_date == parsed.production_date)
  end

  @doc "Removes a scanned unit from a held draft shipment."
  def delete_item(%MobileUser{} = mobile_user, item_id) do
    with {:ok, item} <- fetch_mobile_item(mobile_user, item_id),
         :ok <- loose_item(item) do
      edit_draft(mobile_user, item.shipment_id, fn _shipment -> Repo.delete!(item) end)
    end
  end

  @doc "Moves a scanned unit to another shipper of the same shipment."
  def move_item(%MobileUser{} = mobile_user, item_id, target_shipper_id) do
    with {:ok, item} <- fetch_mobile_item(mobile_user, item_id),
         :ok <- loose_item(item) do
      edit_draft(mobile_user, item.shipment_id, fn shipment ->
        move_item_to_shipper(item, target_shipper_id, shipment.id)
      end)
    end
  end

  defp loose_item(item) do
    case Repo.get(Shipper, item.shipper_id) do
      %Shipper{kind: "new_shipper"} -> :ok
      _whole -> {:error, :whole_unit}
    end
  end

  defp move_item_to_shipper(item, target_shipper_id, shipment_id) do
    case Repo.get_by(Shipper,
           id: target_shipper_id,
           shipment_id: shipment_id,
           kind: "new_shipper"
         ) do
      nil ->
        Repo.rollback(:invalid_shipper)

      target ->
        item |> Ecto.Changeset.change(shipper_id: target.id) |> Repo.audited_update!()
    end
  end

  @doc """
  Submits a held draft for approval: validates it, reserves every scanned
  serial, and moves it to `"submitted"`. Fails with
  `{:error, {:invalid, problems}}` when validation fails, including a
  `:serial_conflict` if another shipment won a race on any unit, and
  `:unknown_unit` if a scanned serial is not on a received batch.
  """
  def submit_shipment(%MobileUser{} = mobile_user, id) do
    result =
      edit_draft(mobile_user, id, fn shipment ->
        shipment = preload_shipment(shipment)

        case validate_shipment(shipment) do
          [] -> :ok
          problems -> Repo.rollback({:invalid, problems})
        end

        reserve_serials!(shipment)

        shipment =
          shipment
          |> Ecto.Changeset.change(
            status: "submitted",
            submitted_by_mobile_user_id: mobile_user.id,
            submitted_at: now(),
            rejection_reason: nil,
            rejected_at: nil,
            rejected_by_id: nil
          )
          |> Repo.audited_update!()

        log_event!(shipment, "submitted", mobile_user: mobile_user)
        shipment
      end)

    result
    |> tap_broadcast("submitted")
    |> maybe_auto_approve_mobile_shipment(mobile_user)
  end

  defp reserve_serials!(shipment) do
    items = Enum.flat_map(shipment.shippers, & &1.items)
    timestamp = now()

    entries =
      Enum.map(items, fn item ->
        %{
          organization_id: shipment.organization_id,
          shipment_id: shipment.id,
          barcode: item.gtin,
          serial: item.serial,
          inserted_at: timestamp,
          updated_at: timestamp
        }
      end)

    Repo.insert_all(SerialReservation, entries,
      on_conflict: :nothing,
      conflict_target: [:barcode, :serial]
    )

    if owned_reservation_count(shipment.id) != length(items) do
      Repo.rollback({:invalid, [problem(:serial_conflict, conflict_message())]})
    end
  end

  defp owned_reservation_count(shipment_id) do
    Repo.aggregate(
      from(r in SerialReservation, where: r.shipment_id == ^shipment_id),
      :count,
      :id
    )
  end

  defp conflict_message,
    do: "One or more scanned units are already part of another submitted or approved shipment."

  @doc "Returns a rejected shipment to draft so it can be corrected and resubmitted."
  def reopen_shipment(%MobileUser{} = mobile_user, id) do
    result =
      Repo.transaction(fn ->
        shipment = lock_mobile_shipment!(mobile_user, id)
        if shipment.status != "rejected", do: Repo.rollback({:invalid_state, shipment.status})

        shipment =
          shipment
          |> Ecto.Changeset.change(status: "draft", assigned_mobile_user_id: mobile_user.id)
          |> Repo.audited_update!()

        log_event!(shipment, "reopened", mobile_user: mobile_user)
        shipment
      end)

    tap_broadcast(result, "reopened")
  end

  @doc """
  Validates a shipment (preloaded with shippers and items) for submission
  or approval. Returns a list of `%{code:, message:}` problems; empty means
  valid.
  """
  def validate_shipment(%Shipment{} = shipment) do
    organization_id = shipment.organization_id

    [
      gln_problem(
        :origin_not_found,
        GlnLookup.resolve_origin(organization_id, shipment.origin_gln)
      ),
      gln_problem(:destination_not_found, GlnLookup.resolve_party(shipment.destination_gln)),
      shipment.origin_gln == shipment.destination_gln &&
        problem(:same_gln, "Origin and destination GLNs must be different."),
      blank?(shipment.order_number) && problem(:missing_order_number, "Order number is missing."),
      shipment.shippers == [] && problem(:no_shippers, "Add at least one shipper.")
    ]
    |> Enum.concat(empty_shipper_problems(shipment))
    |> Enum.concat(return_source_problems(shipment))
    |> Enum.concat(unknown_unit_problems(shipment))
    |> Enum.concat(conflict_problems(shipment))
    |> Enum.concat(pick_list_problems(shipment))
    |> Enum.filter(& &1)
  end

  @doc """
  Compares a shipment's packed units (preloaded shippers and items) with its
  pick list. Each line counts the units with its GTIN, its batch when one is
  set, inside shipper number `shipper_number` (the shipper's sequence) when
  one is set. Returns:

      %{
        has_pick_list: boolean,
        complete: boolean,
        lines: [%{gtin, batch, product_name, shipper_number, quantity, packed,
                  status: "complete" | "short" | "over"}],
        unexpected: [%{gtin, batch, product_name, count}]
      }

  `unexpected` groups packed units that no line covers. With no pick list,
  `complete` is true and both lists are empty.
  """
  def pick_list_check(%Shipment{} = shipment) do
    lines = shipment.pick_list || []

    packed =
      for %Shipper{} = shipper <- loaded_list(shipment.shippers),
          item <- loaded_list(shipper.items),
          do: {shipper.sequence, item}

    if lines == [] do
      %{has_pick_list: false, complete: true, lines: [], unexpected: []}
    else
      line_results =
        Enum.map(lines, fn line ->
          count = Enum.count(packed, &pick_match?(line, &1))

          %{
            gtin: line.gtin,
            batch: line.batch,
            product_name: line.product_name,
            shipper_number: line.shipper_number,
            quantity: line.quantity,
            packed: count,
            status: pick_status(count, line.quantity)
          }
        end)

      unexpected =
        packed
        |> Enum.reject(fn unit -> Enum.any?(lines, &pick_match?(&1, unit)) end)
        |> Enum.group_by(fn {_seq, item} -> {item.gtin, item.batch} end)
        |> Enum.map(fn {{gtin, batch}, units} ->
          {_seq, item} = hd(units)
          %{gtin: gtin, batch: batch, product_name: item.product_name, count: length(units)}
        end)
        |> Enum.sort_by(&{&1.gtin, &1.batch || ""})

      %{
        has_pick_list: true,
        complete: unexpected == [] and Enum.all?(line_results, &(&1.status == "complete")),
        lines: line_results,
        unexpected: unexpected
      }
    end
  end

  defp pick_match?(line, {sequence, item}) do
    item.gtin == line.gtin and
      (is_nil(line.batch) or item.batch == line.batch) and
      (is_nil(line.shipper_number) or sequence == line.shipper_number)
  end

  defp pick_status(count, quantity) when count == quantity, do: "complete"
  defp pick_status(count, quantity) when count < quantity, do: "short"
  defp pick_status(_count, _quantity), do: "over"

  defp loaded_list(list) when is_list(list), do: list
  defp loaded_list(_not_loaded), do: []

  defp pick_list_problems(shipment) do
    check = pick_list_check(shipment)

    line_problems =
      check.lines
      |> Enum.reject(&(&1.status == "complete"))
      |> Enum.map(fn line ->
        problem(
          :pick_list_mismatch,
          "Pick list: #{pick_line_label(line)} — packed #{line.packed} of #{line.quantity}."
        )
      end)

    unexpected_problems =
      Enum.map(check.unexpected, fn extra ->
        problem(
          :not_on_pick_list,
          "#{NumberFormat.number(extra.count)} #{if extra.count == 1, do: "unit", else: "units"} of " <>
            "#{extra.product_name || extra.gtin}#{if extra.batch, do: " (batch #{extra.batch})"} " <>
            "#{if extra.count == 1, do: "is", else: "are"} not on the pick list."
        )
      end)

    line_problems ++ unexpected_problems
  end

  defp pick_line_label(line) do
    [
      line.product_name || "GTIN #{line.gtin}",
      line.batch && "batch #{line.batch}",
      line.shipper_number && "in Shipper #{line.shipper_number}"
    ]
    |> Enum.reject(&(&1 in [nil, false]))
    |> Enum.join(", ")
  end

  defp gln_problem(:origin_not_found, {:error, :not_found}),
    do: problem(:origin_not_found, "The origin GLN is not one of your active sites.")

  defp gln_problem(:destination_not_found, {:error, :not_found}),
    do: problem(:destination_not_found, "The destination GLN could not be verified.")

  defp gln_problem(_code, {:ok, _resolved}), do: nil

  defp empty_shipper_problems(shipment) do
    pallet_ids = shipment.shippers |> Enum.map(& &1.parent_shipper_id) |> Enum.reject(&is_nil/1)

    Enum.flat_map(shipment.shippers, fn
      %Shipper{kind: "new_pallet", id: id} = pallet ->
        if id in pallet_ids,
          do: [],
          else: [problem(:empty_pallet, "#{pallet.name} has no shippers on it.")]

      %Shipper{items: []} = shipper ->
        [problem(:empty_shipper, "#{shipper.name} has no scanned units.")]

      _shipper ->
        []
    end)
  end

  defp return_source_problems(%Shipment{goods_receipt_id: nil}), do: []

  defp return_source_problems(%Shipment{goods_receipt_id: receipt_id} = shipment) do
    shipment.shippers
    |> Enum.flat_map(& &1.items)
    |> Enum.reject(fn item ->
      Repo.exists?(
        from s in ThamaniDawa.Batches.StockSerial,
          where: s.organization_id == ^shipment.organization_id,
          where: s.gtin == ^item.gtin and s.serial == ^item.serial,
          where: s.goods_receipt_id == ^receipt_id
      )
    end)
    |> Enum.map(fn item ->
      problem(
        :not_from_receipt,
        "Unit #{item.gtin} / #{item.serial} wasn't received on the receipt being returned."
      )
    end)
  end

  defp unknown_unit_problems(shipment) do
    shipment.shippers
    |> Enum.flat_map(& &1.items)
    |> Enum.filter(&is_nil(&1.batch_id))
    |> Enum.map(fn item ->
      problem(
        :unknown_unit,
        "Unit #{item.gtin} / #{item.serial} is not on any received batch."
      )
    end)
  end

  defp conflict_problems(shipment) do
    items = Enum.flat_map(shipment.shippers, & &1.items)

    conflicts =
      Enum.filter(items, fn item ->
        Repo.exists?(
          from r in SerialReservation,
            where: r.barcode == ^item.gtin and r.serial == ^item.serial,
            where: r.shipment_id != ^shipment.id
        )
      end)

    Enum.map(conflicts, fn item ->
      problem(
        :serial_conflict,
        "Unit #{item.gtin} / #{item.serial} is already in another submitted or approved shipment."
      )
    end)
  end

  defp problem(code, message), do: %{code: code, message: message}

  @doc """
  Approves a submitted shipment in three steps, so no GS1 call runs inside a
  database transaction:

    1. Claim: re-validate, confirm every unit still holds its reservation,
       check the GS1 balance for the SSCCs still to mint, and mark the
       shipment as being approved (`approval_started_at`). A second approval
       started meanwhile gets `:approval_in_progress`.
    2. Mint: one SSCC per new shipper, then one per new pallet. Each SSCC is
       saved as soon as GS1 returns it, so a retry after a failure mints only
       what is still missing. Received units keep their original SSCC.
    3. Finish: snapshot contents, make the reservations permanent, deplete
       the batches, move the serials out of stock, mark received units
       shipped or opened, keep what was opened for the unpacking events and
       set `"approved"`. Nothing is reported to PPB until `ship_shipment/3`.

  A failure releases the claim. Approving an approved shipment returns
  `{:already_approved, shipment}`. Errors: `{:invalid_state, status}`,
  `{:invalid, problems}`, `:reservation_missing`, `:approval_in_progress`,
  `:insufficient_stock`, `{:gs1, reason}` or `{:billing, reason}`.
  """
  def approve_shipment(organization_id, user, id) do
    approve_shipment_as(organization_id, [user: user], id)
  end

  defp approve_shipment_as(organization_id, actor, id) do
    with {:ok, shipment} <- claim_approval(organization_id, id),
         :ok <- release_on_error(check_batch_numbers(shipment), shipment),
         :ok <- release_on_error(mint_ssccs(shipment), shipment),
         {:ok, shipment} <-
           release_on_error(finish_approval(organization_id, actor, id), shipment) do
      broadcast(shipment, "approved")
      {:ok, shipment}
    else
      {:error, {:already_approved, shipment}} -> {:already_approved, shipment}
      error -> error
    end
  end

  @doc """
  Puts shippers of an approved shipment that has not shipped yet onto a new
  pallet and has GS1 issue its pallet SSCC. Shipper SSCCs GS1 will not
  aggregate are reissued first, so their labels must be printed again; the
  result says which (`{:ok, %{pallet: pallet, reissued: [shipper_id]}}`).
  Errors: `:no_shippers`, `:invalid_shipper`, `:not_approved`,
  `:already_shipped`, `{:billing, reason}` and `{:gs1, reason}`.
  """
  def palletise_approved(%Scope{} = scope, organization_id, user, shipment_id, shipper_ids)
      when scope.organization_id == organization_id and is_list(shipper_ids) do
    with :ok <- Authorization.authorize(scope, :dist_aggregate_pallet) do
      palletise_approved_as(organization_id, [user: user], shipment_id, shipper_ids)
    end
  end

  def palletise_approved(_scope, _organization_id, _user, _shipment_id, _shipper_ids),
    do: {:error, :forbidden}

  def palletise_approved(%MobileUser{} = mobile_user, shipment_id, shipper_ids)
      when is_list(shipper_ids) do
    palletise_approved_as(
      mobile_user.organization_id,
      [mobile_user: mobile_user],
      shipment_id,
      shipper_ids
    )
  end

  defp palletise_approved_as(organization_id, actor, shipment_id, shipper_ids) do
    with {:ok, {shipment, pallet}} <-
           open_approved_pallet(organization_id, shipment_id, shipper_ids) do
      before = Map.new(pallet_children(shipment, pallet), &{&1.id, &1.sscc})
      api_token = Organizations.gs1_api_key(organization_id)

      case issue_pallet(shipment, pallet, api_token, _replace_foreign? = true) do
        {:ok, sscc} ->
          finish_approved_pallet(shipment, pallet, sscc, before, actor)

        {:error, reason} ->
          discard_pallet!(pallet)
          broadcast(shipment, "updated")
          {:error, {:gs1, reason}}
      end
    end
  end

  defp finish_approved_pallet(shipment, pallet, sscc, before, actor) do
    Organizations.invalidate_serialisation_balance(shipment.organization_id)
    save_sscc!(pallet, sscc)
    shipment = preload_shipment(Repo.reload!(shipment))
    pallet = Enum.find(shipment.shippers, &(&1.id == pallet.id))
    children = pallet_children(shipment, pallet)
    items = Enum.flat_map(children, & &1.items)

    pallet
    |> Ecto.Changeset.change(shipper_contents(%{pallet | items: items}))
    |> Repo.audited_update!()

    reissued = for c <- children, before[c.id] != c.sscc, do: c.id

    log_event!(
      shipment,
      "palletised",
      actor ++ [details: %{"pallet_sscc" => sscc, "shippers" => length(children)}]
    )

    broadcast(shipment, "updated")
    {:ok, %{pallet: Repo.reload!(pallet), reissued: reissued}}
  end

  defp open_approved_pallet(organization_id, shipment_id, shipper_ids) do
    Repo.transaction(fn ->
      shipment = lock_shipment!(organization_id, shipment_id)

      cond do
        shipment.status != "approved" -> Repo.rollback(:not_approved)
        shipment.shipped_at -> Repo.rollback(:already_shipped)
        blank?(shipment.destination_gln) -> Repo.rollback(:destination_gln_required)
        true -> :ok
      end

      ids = shipper_ids |> Enum.map(&to_id/1) |> Enum.uniq()
      if ids == [] or Enum.any?(ids, &is_nil/1), do: Repo.rollback(:no_shippers)

      count =
        Repo.aggregate(
          from(sh in Shipper,
            where: sh.shipment_id == ^shipment.id and sh.id in ^ids,
            where: sh.kind in ["new_shipper", "existing_shipper"],
            where: is_nil(sh.parent_shipper_id) and not is_nil(sh.sscc)
          ),
          :count
        )

      if count != length(ids), do: Repo.rollback(:invalid_shipper)

      with {:error, error} <- check_balance(organization_id, 1), do: Repo.rollback(error)

      sequence = next_shipper_sequence(shipment)

      pallet =
        Repo.audited_insert!(%Shipper{
          organization_id: organization_id,
          shipment_id: shipment.id,
          sequence: sequence,
          kind: "new_pallet",
          name: "Pallet #{sequence}"
        })

      Repo.update_all(from(sh in Shipper, where: sh.id in ^ids),
        set: [parent_shipper_id: pallet.id, updated_at: now()]
      )

      {preload_shipment(shipment), pallet}
    end)
  end

  defp discard_pallet!(pallet) do
    Repo.transaction(fn ->
      Repo.update_all(from(sh in Shipper, where: sh.parent_shipper_id == ^pallet.id),
        set: [parent_shipper_id: nil, updated_at: now()]
      )

      Repo.delete_all(from(sh in Shipper, where: sh.id == ^pallet.id))
    end)
  end

  @claim_ttl_seconds 120

  defp claim_approval(organization_id, id) do
    Repo.transaction(fn ->
      shipment = lock_shipment!(organization_id, id)
      ensure_approvable!(shipment)

      if claimed?(shipment), do: Repo.rollback(:approval_in_progress)

      shipment = preload_shipment(shipment)
      ensure_shipment_valid!(shipment)
      ensure_reserved!(shipment)

      case ThamaniDawa.Epcis.company_prefix(shipment.organization_id) do
        {:ok, _prefix} -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end

      to_mint = Enum.count(shipment.shippers, &(Shipper.needs_new_sscc?(&1) and is_nil(&1.sscc)))

      case check_balance(shipment.organization_id, to_mint) do
        :ok -> :ok
        {:error, error} -> Repo.rollback(error)
      end

      shipment
      |> Ecto.Changeset.change(approval_started_at: now())
      |> Repo.update!()
      |> preload_shipment()
    end)
  end

  defp claimed?(%Shipment{approval_started_at: nil}), do: false

  defp claimed?(%Shipment{approval_started_at: started}),
    do: DateTime.diff(now(), started) < @claim_ttl_seconds

  defp release_on_error(:ok, _shipment), do: :ok
  defp release_on_error({:ok, _} = ok, _shipment), do: ok
  defp release_on_error({:error, {:already_approved, _}} = error, _shipment), do: error

  defp release_on_error(error, shipment) do
    Repo.update_all(
      from(s in Shipment, where: s.id == ^shipment.id and s.status == "submitted"),
      set: [approval_started_at: nil]
    )

    error
  end

  defp check_batch_numbers(shipment) do
    shipment.shippers
    |> Enum.flat_map(& &1.items)
    |> Enum.map(& &1.batch)
    |> BatchNumber.rejected()
    |> case do
      [] -> :ok
      batches -> {:error, {:batch_not_accepted, batches}}
    end
  end

  defp ensure_batch_number!(batch_no) do
    unless BatchNumber.valid?(batch_no), do: Repo.rollback({:batch_not_accepted, [batch_no]})
  end

  defp mint_ssccs(shipment) do
    api_token = Organizations.gs1_api_key(shipment.organization_id)
    shippers = Enum.reject(shipment.shippers, &(&1.kind == "new_pallet"))

    with :ok <- mint_each(shipment, shippers, api_token) do
      shipment = preload_shipment(shipment)
      mint_each(shipment, Enum.filter(shipment.shippers, &(&1.kind == "new_pallet")), api_token)
    end
  end

  defp mint_each(shipment, shippers, api_token) do
    Enum.reduce_while(shippers, :ok, fn
      %Shipper{sscc: sscc}, :ok when is_binary(sscc) ->
        {:cont, :ok}

      shipper, :ok ->
        case mint_sscc(shipment, shipper, api_token) do
          {:ok, sscc} ->
            Organizations.invalidate_serialisation_balance(shipment.organization_id)
            save_sscc!(shipper, sscc)
            {:cont, :ok}

          {:error, reason} ->
            {:halt, {:error, {:gs1, reason}}}
        end
    end)
  end

  defp mint_sscc(shipment, %Shipper{kind: "new_pallet"} = pallet, api_token) do
    issue_pallet(shipment, pallet, api_token, _replace_foreign? = true)
  end

  # A pallet can only be built from shipper SSCCs GS1 has registered with
  # create_shipper_sscc. create_sscc allocates a label code GS1 will not
  # aggregate, which is what "aren't on your account" means.
  defp mint_sscc(shipment, shipper, api_token) do
    if pallet_child?(shipment, shipper) do
      mint_registered_shipper(shipment, shipper, api_token)
    else
      MemberApi.create_sscc(sscc_request(shipment, shipper),
        api_token: api_token,
        token_site: distributor_site(shipment)
      )
    end
  end

  defp issue_pallet(shipment, pallet, api_token, replace_foreign?) do
    children = pallet_children(shipment, pallet)

    case MemberApi.create_pallet_sscc(%{"ssccs" => Enum.map(children, & &1.sscc)},
           api_token: api_token,
           token_site: distributor_site(shipment)
         ) do
      {:error, {:invalid, message}} when replace_foreign? ->
        case replace_unregistered(shipment, children, message, api_token) do
          {:ok, shipment} -> issue_pallet(shipment, pallet, api_token, false)
          :unchanged -> {:error, {:invalid, message}}
          {:error, reason} -> {:error, reason}
        end

      result ->
        result
    end
  end

  defp replace_unregistered(shipment, children, message, api_token) do
    targets =
      children
      |> Enum.filter(&(&1.sscc in foreign_ssccs(message)))

    if targets == [] do
      :unchanged
    else
      remint_registered(shipment, targets, api_token)
    end
  end

  defp remint_registered(shipment, shippers, api_token) do
    result =
      Enum.reduce_while(shippers, :ok, fn shipper, :ok ->
        case mint_registered_shipper(shipment, shipper, api_token) do
          {:ok, sscc} ->
            Organizations.invalidate_serialisation_balance(shipment.organization_id)
            replace_sscc!(shipper, sscc)
            {:cont, :ok}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
      end)

    case result do
      :ok -> {:ok, preload_shipment(shipment)}
      error -> error
    end
  end

  defp mint_registered_shipper(shipment, shipper, api_token) do
    params = shipper_sscc_request(shipment, shipper)

    if params["serials"] in [nil, []] do
      {:error, {:invalid, "This shipper has no units, so it cannot be registered for a pallet."}}
    else
      case MemberApi.create_shipper_sscc(params,
             api_token: api_token,
             token_site: distributor_site(shipment)
           ) do
        {:error, {:invalid, message}} = error ->
          if unknown_destination_gln?(message),
            do: register_by_address(shipment, params, api_token, error),
            else: error

        result ->
          result
      end
    end
  end

  # create_shipper_sscc looks the destination GLN up at GS1. A GLN this
  # platform resolved locally can still be unknown there. The same call
  # accepts a postal address instead, and the rejection happens before GS1
  # charges a serial or unpacks the units, so the retry is safe.
  defp unknown_destination_gln?(message) when is_binary(message) do
    String.contains?(String.downcase(message), "to.gln not found")
  end

  defp unknown_destination_gln?(_message), do: false

  defp register_by_address(shipment, params, api_token, error) do
    case address_destination(shipment) do
      nil ->
        error

      to ->
        MemberApi.create_shipper_sscc(Map.put(params, "to", to),
          api_token: api_token,
          token_site: distributor_site(shipment)
        )
    end
  end

  # GS1 charges a shipment's codes at distributor rates, to its origin site.
  defp distributor_site(shipment),
    do: %{site_role: "distributor", site_gln: shipment.origin_gln}

  defp pallet_child?(shipment, %Shipper{parent_shipper_id: parent_id})
       when is_integer(parent_id) do
    Enum.any?(shipment.shippers, &(&1.id == parent_id and &1.kind == "new_pallet"))
  end

  defp pallet_child?(_shipment, _shipper), do: false

  defp pallet_children(shipment, pallet) do
    Enum.filter(shipment.shippers, &(&1.parent_shipper_id == pallet.id))
  end

  defp foreign_ssccs(message) do
    if String.contains?(String.downcase(message), "aren't on your account") do
      case String.split(message, ":", parts: 2) do
        [_, codes] ->
          codes |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

        _ ->
          []
      end
    else
      []
    end
  end

  defp shipper_sscc_request(shipment, shipper) do
    %{
      "serials" => shipper.items |> Enum.map(& &1.serial) |> Enum.reject(&(&1 in [nil, ""])),
      "from" => %{"gln" => shipment.origin_gln},
      "to" => Destination.gs1_to(Destination.from_shipment(shipment)),
      "order_number" => shipment.order_number || shipment.reference,
      "material_description" =>
        shipper.material_description || Enum.find_value(shipper.items, & &1.product_name)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new()
  end

  # GS1's address form needs a company, a street and a city. Shipments store
  # the town in the address line ("Kimathi Street, Nairobi CBD") when the
  # destination was picked by GLN, so the last comma-separated part is the city.
  defp address_destination(shipment) do
    company = present_text(shipment.destination_company)
    {street, city} = street_and_city(shipment)

    if company && street && city do
      %{
        "company_name" => company,
        "address" => street,
        "city" => city,
        "country" => destination_country(shipment.destination_country)
      }
    end
  end

  defp street_and_city(shipment) do
    street = present_text(shipment.destination_address)
    city = present_text(shipment.destination_city)

    cond do
      street && city && String.length(street) <= 120 && String.length(city) <= 60 ->
        {street, city}

      street && is_nil(city) ->
        split_locality(street)

      true ->
        {nil, nil}
    end
  end

  defp split_locality(address) do
    case address |> String.reverse() |> String.split(",", parts: 2) do
      [city, street] ->
        street = street |> String.reverse() |> String.trim()
        city = city |> String.reverse() |> String.trim()

        if street != "" and city != "" and String.length(street) <= 120 and
             String.length(city) <= 60,
           do: {street, city},
           else: {nil, nil}

      _ ->
        {nil, nil}
    end
  end

  defp destination_country(country) do
    code = country |> to_string() |> String.trim() |> String.upcase()
    if String.match?(code, ~r/\A[A-Z]{2}\z/), do: code, else: "KE"
  end

  defp present_text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp present_text(_value), do: nil

  defp save_sscc!(shipper, sscc), do: write_sscc!(shipper, sscc, _only_blank? = true)

  defp replace_sscc!(shipper, sscc), do: write_sscc!(shipper, sscc, _only_blank? = false)

  defp write_sscc!(shipper, sscc, only_blank?) do
    query = from(sh in Shipper, where: sh.id == ^shipper.id)
    query = if only_blank?, do: from(sh in query, where: is_nil(sh.sscc)), else: query

    Repo.update_all(query, set: [sscc: sscc, sscc_assigned_at: now(), updated_at: now()])
  end

  defp finish_approval(organization_id, actor, id) do
    Repo.transaction(fn ->
      shipment = lock_shipment!(organization_id, id)
      ensure_approvable!(shipment)

      shipment = preload_shipment(shipment)

      if Enum.any?(shipment.shippers, &(Shipper.needs_new_sscc?(&1) and is_nil(&1.sscc))),
        do: Repo.rollback({:gs1, :sscc_missing})

      ensure_reserved!(shipment)
      snapshot_contents!(shipment)
      commit_reservations!(shipment)
      dispatch_reserved_batches!(shipment)
      opened = Packing.settle!(shipment)

      shipment =
        shipment
        |> Ecto.Changeset.change(
          status: "approved",
          approved_at: now(),
          approved_by_id: actor[:user] && actor[:user].id,
          approval_started_at: nil,
          pending_unpack: Enum.map(opened, &pending_unpack_entry/1)
        )
        |> Repo.audited_update!()

      log_event!(shipment, "approved", actor)
      shipment
    end)
  end

  defp pending_unpack_entry(%{unit: unit, children: children, sscc_children: sscc_children}) do
    %{
      "unit_id" => unit.id,
      "sscc" => unit.sscc,
      "children" => Enum.map(children, &%{"gtin" => &1.gtin, "serial" => &1.serial}),
      "sscc_children" => sscc_children
    }
  end

  defp opened_from_pending(entries) do
    Enum.map(entries || [], fn entry ->
      %{
        unit: %{id: entry["unit_id"], sscc: entry["sscc"]},
        children: Enum.map(entry["children"] || [], &%{gtin: &1["gtin"], serial: &1["serial"]}),
        sscc_children: entry["sscc_children"] || []
      }
    end)
  end

  @doc """
  Marks an approved shipment as shipped out. This is when its unpacking,
  packing and shipping events are recorded for PPB, with the shipping event
  dated now. Errors: `:not_approved`, `:already_shipped`, or a reporting
  error from `ThamaniDawa.Epcis`.
  """
  def ship_shipment(organization_id, user, id) do
    fn ->
      shipment = lock_shipment!(organization_id, id)

      cond do
        shipment.status != "approved" -> Repo.rollback(:not_approved)
        shipment.shipped_at -> Repo.rollback(:already_shipped)
        true -> :ok
      end

      opened = opened_from_pending(shipment.pending_unpack)

      shipment =
        shipment
        |> Ecto.Changeset.change(shipped_at: now(), shipped_by_id: user.id, pending_unpack: [])
        |> Repo.audited_update!()

      shipment = finish_shipment_approval(shipment, opened)
      log_event!(shipment, "shipped", user: user)

      ThamaniDawa.Notifications.event(organization_id, "shipment_dispatched", %{
        "distributor_shipment_id" => shipment.id
      })

      preload_shipment(shipment)
    end
    |> Repo.transaction()
    |> case do
      {:ok, shipment} ->
        broadcast(shipment, "shipped")
        {:ok, shipment}

      error ->
        error
    end
  end

  defp snapshot_contents!(shipment) do
    Enum.each(shipment.shippers, fn shipper ->
      items =
        if shipper.kind == "new_pallet",
          do:
            shipment.shippers
            |> Enum.filter(&(&1.parent_shipper_id == shipper.id))
            |> Enum.flat_map(& &1.items),
          else: shipper.items

      shipper
      |> Ecto.Changeset.change(shipper_contents(%{shipper | items: items}))
      |> Repo.audited_update!()
    end)
  end

  defp ensure_approvable!(shipment) do
    case shipment.status do
      "approved" -> Repo.rollback({:already_approved, shipment})
      "submitted" -> :ok
      status -> Repo.rollback({:invalid_state, status})
    end
  end

  defp ensure_shipment_valid!(shipment) do
    case validate_shipment(shipment) do
      [] -> :ok
      problems -> Repo.rollback({:invalid, problems})
    end
  end

  defp finish_shipment_approval(shipment, opened) do
    case ThamaniDawa.Epcis.record_shipment_approval(shipment, opened) do
      {:ok, _events} -> shipment
      {:error, reason} -> Repo.rollback(reason)
      other -> Repo.rollback(other)
    end
  end

  @doc false
  def prepare_partner_shipment!(integration, site, order, partner_id, parcels) do
    shipment =
      Repo.audited_insert!(%Shipment{
        organization_id: integration.organization_id,
        partner_shipment_id: partner_id,
        reference: "P-" <> partner_id,
        order_number: order.external_order_id,
        status: "submitted",
        origin_site_id: site.id,
        origin_gln: site.gln,
        origin_company: site.name,
        origin_address: site.address,
        destination_gln: order.destination_gln,
        submitted_at: now()
      })

    shippers =
      Enum.map(parcels, fn {parcel, sequence} ->
        shipper =
          Repo.audited_insert!(%Shipper{
            organization_id: shipment.organization_id,
            shipment_id: shipment.id,
            sequence: sequence,
            name: parcel["external_parcel_id"]
          })

        items =
          Enum.map(parcel["items"], &insert_partner_item!(shipment, shipper, &1))

        %{shipper | items: items}
      end)

    reserve_serials!(%{shipment | shippers: shippers})
    log_event!(shipment, "submitted", details: %{partner_integration_id: integration.id})
    shippers
  end

  defp insert_partner_item!(shipment, shipper, item) do
    %{"gtin" => gtin, "serial" => serial} = item

    batch =
      partner_stock_batch(shipment.organization_id, shipment.origin_site_id, item) ||
        Repo.rollback(
          {:validation, "parcels", "An item is not in available serialized stock at this site."}
        )

    unless partner_batch_matches?(batch, item) do
      Repo.rollback({:validation, "parcels", "Scanned batch details do not match stock."})
    end

    Repo.audited_insert!(%ShipmentItem{
      organization_id: shipment.organization_id,
      shipment_id: shipment.id,
      shipper_id: shipper.id,
      raw_data_matrix: item["scan"] || "(01)" <> gtin <> "(21)" <> serial,
      gtin: gtin,
      batch: batch.batch_no,
      serial: serial,
      production_date: batch.manufacture_date,
      expiry_date: batch.expiry_date,
      product_id: batch.product_id,
      batch_id: batch.id,
      product_source: "catalogue",
      validation_status: "ok",
      scanned_at: now()
    })
  end

  @doc false
  def preview_partner_stock(organization_id, site_id, parcels) do
    items = Enum.flat_map(parcels, & &1["items"])

    if Enum.all?(items, fn item ->
         case partner_stock_batch(organization_id, site_id, item) do
           nil ->
             false

           batch ->
             partner_batch_matches?(batch, item) and
               not Repo.exists?(
                 from r in SerialReservation,
                   where: r.barcode == ^item["gtin"] and r.serial == ^item["serial"]
               )
         end
       end) do
      :ok
    else
      {:error,
       {:validation, "parcels",
        "One or more items are unavailable, already reserved or do not match stock."}}
    end
  end

  defp partner_stock_batch(organization_id, site_id, %{"gtin" => gtin, "serial" => serial}) do
    Repo.one(
      from b in Batch,
        where: b.organization_id == ^organization_id and b.site_id == ^site_id,
        where: b.gtin == ^gtin and (b.serial == ^serial or ^serial in b.serials),
        where: b.status == :active and b.zone in [:receiving, :storage],
        where: b.remaining_quantity > 0 and not is_nil(b.received_at),
        where: is_nil(b.expiry_date) or b.expiry_date >= ^ThamaniDawa.BusinessDate.today(),
        order_by: b.id,
        limit: 1
    )
  end

  defp partner_batch_matches?(batch, item) do
    stock_details = %{
      "batch" => batch.batch_no,
      "production_date" => iso_date(batch.manufacture_date),
      "expiry_date" => iso_date(batch.expiry_date)
    }

    Enum.all?(stock_details, fn {key, value} -> is_nil(item[key]) or item[key] == value end)
  end

  @doc false
  def partner_sscc_request(shipment, shipper), do: sscc_request(shipment, shipper)

  @doc """
  Withdraws a partner-owned shipment before dispatch: releases its serial
  reservations and closes it. The domain workflow has no cancelled status,
  so it is closed as `rejected` with the reason recorded. Must run inside
  the caller's transaction.
  """
  def cancel_partner_shipment!(integration, partner_id, reason) do
    shipment =
      Repo.one!(
        from s in Shipment,
          where:
            s.organization_id == ^integration.organization_id and
              s.partner_shipment_id == ^partner_id,
          lock: "FOR UPDATE"
      )

    if shipment.status != "submitted", do: Repo.rollback(:state_conflict)

    Repo.delete_all(from r in SerialReservation, where: r.shipment_id == ^shipment.id)

    shipment =
      shipment
      |> Ecto.Changeset.change(status: "rejected", rejection_reason: reason, rejected_at: now())
      |> Repo.audited_update!()

    log_event!(shipment, "rejected",
      details: %{reason: reason, partner_integration_id: integration.id}
    )

    broadcast(shipment, "rejected")
    shipment
  end

  @doc false
  def dispatch_partner_shipment!(integration, partner_id, event_time) do
    shipment =
      from(s in Shipment,
        where:
          s.organization_id == ^integration.organization_id and
            s.partner_shipment_id == ^partner_id,
        lock: "FOR UPDATE"
      )
      |> Repo.one!()
      |> preload_shipment()

    ensure_approvable!(shipment)
    ensure_reserved!(shipment)
    ensure_partner_stock!(shipment)
    commit_reservations!(shipment)
    dispatch_reserved_batches!(shipment)

    shipment =
      shipment
      |> Ecto.Changeset.change(
        status: "approved",
        approved_at: DateTime.truncate(event_time, :second),
        shipped_at: DateTime.truncate(event_time, :second)
      )
      |> Repo.audited_update!()

    log_event!(shipment, "approved", details: %{partner_integration_id: integration.id})

    case ThamaniDawa.Epcis.record_partner_distributor_dispatch(shipment, event_time) do
      {:ok, _events} ->
        ThamaniDawa.Notifications.event(shipment.organization_id, "shipment_dispatched", %{
          "distributor_shipment_id" => shipment.id
        })

        shipment

      {:error, _reason} ->
        Repo.rollback(:reporting_unbuildable)
    end
  end

  defp ensure_partner_stock!(shipment) do
    batch_ids =
      shipment.shippers
      |> Enum.flat_map(& &1.items)
      |> Enum.map(& &1.batch_id)
      |> Enum.uniq()

    available =
      Repo.all(
        from b in Batch,
          where: b.id in ^batch_ids,
          where:
            b.organization_id == ^shipment.organization_id and
              b.site_id == ^shipment.origin_site_id,
          where: b.status == :active and b.zone in [:receiving, :storage],
          where: is_nil(b.expiry_date) or b.expiry_date >= ^Date.utc_today(),
          order_by: b.id,
          lock: "FOR UPDATE",
          select: b.id
      )

    if length(available) != length(batch_ids), do: Repo.rollback(:insufficient_stock)
  end

  defp ensure_reserved!(shipment) do
    item_count = shipment.shippers |> Enum.flat_map(& &1.items) |> length()
    if owned_reservation_count(shipment.id) != item_count, do: Repo.rollback(:reservation_missing)
  end

  defp sscc_request(shipment, %{items: items} = shipper) do
    batch_info =
      items
      |> Enum.map(fn item ->
        %{
          "gtin" => item.gtin,
          "batch" => item.batch,
          "production_date" => iso_date(item.production_date),
          "expiry_date" => iso_date(item.expiry_date)
        }
      end)
      |> Enum.uniq()

    %{
      "batch_info" => batch_info,
      "address" => %{
        "from_address" => address_line(shipment.origin_address, shipment.origin_company),
        "to_address" =>
          address_line(
            ThamaniDawa.Manufacturing.Destination.address_line(
              ThamaniDawa.Manufacturing.Destination.from_shipment(shipment)
            ) || shipment.destination_address,
            shipment.destination_company
          )
      },
      "facility_gln" => shipment.origin_gln,
      "order_number" => shipment.order_number || shipment.reference,
      "count_of_trade_items" => length(items),
      "material_description" =>
        shipper.material_description || Enum.find_value(items, & &1.product_name)
    }
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  defp contents_to_shipper(sscc, body) do
    products = body["products"] || []
    items = Enum.flat_map(products, &content_items/1)
    local = sscc |> local_shipper() |> preload_local_shipment()

    %{
      sscc: sscc,
      items: items,
      shipment: local && local.shipment,
      gtin: nil,
      batch: nil,
      production_date: nil,
      expiry_date: nil,
      product_name: nil,
      unit_count: nil
    }
    |> maybe_prefill_unserialized(products, items)
  end

  defp local_shipper(sscc), do: Repo.get_by(Shipper, sscc: sscc)
  defp preload_local_shipment(nil), do: nil
  defp preload_local_shipment(shipper), do: Repo.preload(shipper, shipment: [])

  defp maybe_prefill_unserialized(shipper, _products, items) when items != [], do: shipper

  defp maybe_prefill_unserialized(shipper, products, []) do
    case products do
      [product] ->
        case product["batches"] do
          [batch] ->
            %{
              shipper
              | gtin: product["gtin"],
                batch: batch["batch"],
                production_date: parse_date(batch["production_date"]),
                expiry_date: parse_date(batch["expiry_date"]),
                product_name: product["name"]
            }

          _ ->
            shipper
        end

      _ ->
        shipper
    end
  end

  defp content_items(product) do
    gtin = product["gtin"]
    name = product["name"]

    Enum.flat_map(product["batches"] || [], &content_batch_items(&1, gtin, name))
  end

  defp content_batch_items(batch, gtin, name) do
    production_date = parse_date(batch["production_date"])
    expiry_date = parse_date(batch["expiry_date"])

    Enum.flat_map(batch["serials"] || [], fn serial ->
      content_serial_item(serial, gtin, batch["batch"], production_date, expiry_date, name)
    end)
  end

  defp content_serial_item(serial, gtin, batch, production_date, expiry_date, name) do
    case serial["serial"] do
      value when is_binary(value) and value != "" ->
        [
          %{
            gtin: gtin,
            batch: batch,
            production_date: production_date,
            expiry_date: expiry_date,
            serial: value,
            product_name: name
          }
        ]

      _ ->
        []
    end
  end

  defp address_line(address, company) do
    cond do
      is_binary(address) and String.trim(address) != "" -> String.trim(address)
      is_binary(company) and String.trim(company) != "" -> String.trim(company)
      true -> "N/A"
    end
  end

  defp iso_date(%Date{} = date), do: Date.to_iso8601(date)
  defp iso_date(_date), do: nil

  defp parse_date(%Date{} = date), do: date

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_date(_value), do: nil

  # GS1 enforces and charges the allowance as each SSCC is created. Checking
  # first avoids issuing only some of a shipment's SSCCs; if the balance can't
  # be read, GS1 still has the final say.
  defp check_balance(organization_id, count) do
    case Organizations.serialisation_balance(organization_id,
           receive_timeout: 5_000,
           retry: false
         ) do
      {:ok, %{status: "no_active_plan"}} ->
        {:error, {:billing, :no_active_plan}}

      {:ok, %{available: available}} when is_integer(available) and available < count ->
        {:error, {:billing, :insufficient_allowance}}

      _ ->
        :ok
    end
  end

  @doc false
  def shipper_contents(%Shipper{items: items}) do
    combinations =
      items
      |> Enum.map(&{&1.gtin, &1.batch, &1.production_date, &1.expiry_date})
      |> Enum.uniq()

    case combinations do
      [{gtin, batch, production_date, expiry_date}] ->
        %{
          gtin: gtin,
          batch: batch,
          production_date: production_date,
          expiry_date: expiry_date,
          product_name: items |> hd() |> Map.get(:product_name),
          unit_count: length(items)
        }

      _mixed ->
        %{
          gtin: nil,
          batch: nil,
          production_date: nil,
          expiry_date: nil,
          product_name: nil,
          unit_count: length(items)
        }
    end
  end

  defp commit_reservations!(shipment) do
    Repo.update_all(
      from(r in SerialReservation, where: r.shipment_id == ^shipment.id),
      set: [committed_at: now()]
    )
  end

  defp dispatch_reserved_batches!(shipment) do
    items = Enum.flat_map(shipment.shippers, & &1.items)

    if Enum.any?(items, &is_nil(&1.batch_id)), do: Repo.rollback(:unknown_unit)

    items
    |> Enum.group_by(& &1.batch_id)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.each(fn {batch_id, grouped} ->
      dispatch_scanned_batch!(batch_id, length(grouped))
    end)
  end

  defp dispatch_scanned_batch!(batch_id, count) do
    batch =
      Repo.one(from b in Batch, where: b.id == ^batch_id, lock: "FOR UPDATE") ||
        Repo.rollback(:unknown_unit)

    case Batches.decrement_remaining_quantity(batch, count) do
      {:ok, %{remaining_quantity: 0} = updated} ->
        updated
        |> Ecto.Changeset.change(zone: :dispatch)
        |> Repo.audited_update!()

      {:ok, updated} ->
        updated

      {:error, _changeset} ->
        Repo.rollback(:insufficient_stock)
    end
  end

  @doc """
  Rejects a submitted shipment with a reason, releasing all of its serial
  reservations so the units can go into other shipments.
  """
  def reject_shipment(organization_id, user, id, reason) do
    reason = String.trim(reason || "")

    if reason == "" do
      {:error, :reason_required}
    else
      result = Repo.transaction(fn -> do_reject_shipment(organization_id, id, reason, user) end)
      tap_broadcast(result, "rejected")
    end
  end

  defp do_reject_shipment(organization_id, id, reason, user) do
    shipment = lock_shipment!(organization_id, id)
    if shipment.status != "submitted", do: Repo.rollback({:invalid_state, shipment.status})
    if claimed?(shipment), do: Repo.rollback(:approval_in_progress)

    Repo.delete_all(from r in SerialReservation, where: r.shipment_id == ^shipment.id)

    shipment =
      shipment
      |> Ecto.Changeset.change(
        status: "rejected",
        rejection_reason: reason,
        rejected_at: now(),
        rejected_by_id: user.id
      )
      |> Repo.audited_update!()

    log_event!(shipment, "rejected", user: user, details: %{reason: reason})
    shipment
  end

  @doc """
  Removes one scanned unit (and its reservation) from a shipment under
  review. Blocked once the shipment is approved.
  """
  def remove_item(organization_id, user, shipment_id, item_id) do
    result =
      Repo.transaction(fn ->
        shipment = lock_shipment!(organization_id, shipment_id)
        if shipment.status == "approved", do: Repo.rollback(:already_approved)
        if claimed?(shipment), do: Repo.rollback(:approval_in_progress)

        item =
          Repo.get_by(ShipmentItem, id: item_id, shipment_id: shipment.id) ||
            Repo.rollback(:not_found)

        Repo.delete_all(
          from r in SerialReservation,
            where: r.shipment_id == ^shipment.id,
            where: r.barcode == ^item.gtin and r.serial == ^item.serial
        )

        Repo.delete!(item)

        log_event!(shipment, "item_removed",
          user: user,
          details: %{gtin: item.gtin, serial: item.serial}
        )

        shipment
      end)

    tap_broadcast(result, "updated")
  end

  @doc """
  Removes an empty shipper or pallet from a shipment under preparation or
  review. Errors: `:already_approved`, `:approval_in_progress`, `:not_found`,
  `:shipper_not_empty` (it still holds units or shippers) and
  `:shipper_has_sscc` (GS1 already issued it an SSCC).
  """
  def remove_empty_shipper(organization_id, user, shipment_id, shipper_id) do
    result =
      Repo.transaction(fn ->
        shipment = lock_shipment!(organization_id, shipment_id)
        if shipment.status == "approved", do: Repo.rollback(:already_approved)
        if claimed?(shipment), do: Repo.rollback(:approval_in_progress)

        shipper =
          Repo.get_by(Shipper, id: shipper_id, shipment_id: shipment.id) ||
            Repo.rollback(:not_found)

        if shipper.sscc, do: Repo.rollback(:shipper_has_sscc)

        if Repo.exists?(from i in ShipmentItem, where: i.shipper_id == ^shipper.id) or
             Repo.exists?(from s in Shipper, where: s.parent_shipper_id == ^shipper.id),
           do: Repo.rollback(:shipper_not_empty)

        Repo.delete!(shipper)

        log_event!(shipment, "shipper_removed",
          user: user,
          details: %{name: shipper.name || "Shipper #{shipper.sequence}"}
        )

        shipment
      end)

    tap_broadcast(result, "updated")
  end

  @doc "True when a shipper holds no scanned units and, for a pallet, no shippers."
  def empty_shipper?(%Shipment{shippers: shippers}, %Shipper{} = shipper) do
    shipper.items == [] and not Enum.any?(shippers, &(&1.parent_shipper_id == shipper.id))
  end

  defp edit_draft(%MobileUser{} = mobile_user, shipment_id, fun) do
    Repo.transaction(fn ->
      shipment = lock_mobile_shipment!(mobile_user, shipment_id)

      cond do
        shipment.status != "draft" -> Repo.rollback({:invalid_state, shipment.status})
        shipment.assigned_mobile_user_id != mobile_user.id -> Repo.rollback(:not_assigned)
        true -> :ok
      end

      result = fun.(shipment)

      shipment
      |> Ecto.Changeset.change(updated_at: now())
      |> Repo.audited_update!()

      result
    end)
  end

  defp fetch_mobile_shipper(mobile_user, shipper_id) do
    case Repo.get_by(Shipper, id: shipper_id, organization_id: mobile_user.organization_id) do
      nil -> {:error, :not_found}
      shipper -> {:ok, shipper}
    end
  end

  defp fetch_mobile_item(mobile_user, item_id) do
    case Repo.get_by(ShipmentItem, id: item_id, organization_id: mobile_user.organization_id) do
      nil -> {:error, :not_found}
      item -> {:ok, item}
    end
  end

  defp lock_shipment!(organization_id, id) do
    Repo.one(
      from s in Shipment,
        where:
          s.id == ^id and s.organization_id == ^organization_id and is_nil(s.partner_shipment_id),
        lock: "FOR UPDATE"
    ) || Repo.rollback(:not_found)
  end

  defp lock_mobile_shipment!(%MobileUser{organization_id: organization_id}, id),
    do: lock_shipment!(organization_id, id)

  defp log_event!(shipment, event, opts) do
    user = opts[:user]
    mobile_user = opts[:mobile_user]

    Repo.insert!(%ShipmentEvent{
      organization_id: shipment.organization_id,
      shipment_id: shipment.id,
      event: event,
      user_id: user && user.id,
      mobile_user_id: mobile_user && mobile_user.id,
      details: opts[:details] || %{}
    })
  end

  defp tap_broadcast({:ok, %Shipment{} = shipment} = result, event) do
    broadcast(shipment, event)
    result
  end

  defp tap_broadcast(result, _event), do: result

  defp escape_like(term),
    do: Regex.replace(~r/[\\%_]/, term, fn char -> "\\" <> char end)

  defp blank?(value), do: is_nil(value) or String.trim(value) == ""

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
