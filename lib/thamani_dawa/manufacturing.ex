defmodule ThamaniDawa.Manufacturing do
  @moduledoc """
  Manufacturer operations: GTIN product catalogue, batches, serialised
  DataMatrix codes, and the pallet/shipper SSCC hierarchy packed around
  them. Mirrors the shape of `gs1_admin`'s `ErpLive.Mo` context but every
  table carries `organization_id` directly, matching this app's tenancy
  convention, rather than only the top-level GTIN/pallet/SSCC rows.

  Serial and SSCC codes are minted by the real GS1 member API
  (`ThamaniDawa.GS1.MemberApi`) and persisted here — this context never
  generates a GS1 identifier itself.
  """

  import Ecto.Query, warn: false

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Accounts.User
  alias ThamaniDawa.AuditLog
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.BusinessDate
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Epcis
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Epcis.SubmissionWorker
  alias ThamaniDawa.GoodsReceipts.GoodsReceipt
  alias ThamaniDawa.GS1.MemberApi
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawa.Manufacturing.Aggregation
  alias ThamaniDawa.Manufacturing.AggregationItem
  alias ThamaniDawa.Manufacturing.AggregationSession
  alias ThamaniDawa.Manufacturing.AggregationSessionItem
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawa.Manufacturing.Destination
  alias ThamaniDawa.Manufacturing.GenerationOperation
  alias ThamaniDawa.Manufacturing.PackBox
  alias ThamaniDawa.Manufacturing.PackBoxScan
  alias ThamaniDawa.Manufacturing.Pallet
  alias ThamaniDawa.Manufacturing.PalletBox
  alias ThamaniDawa.Manufacturing.PalletBoxScan
  alias ThamaniDawa.Manufacturing.Product
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Manufacturing.SerialDeclaration
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawa.Manufacturing.ShipmentDestinationChange
  alias ThamaniDawa.Manufacturing.ShipmentItem
  alias ThamaniDawa.Manufacturing.ShipperRepack
  alias ThamaniDawa.Manufacturing.ShipperSscc
  alias ThamaniDawa.Manufacturing.SsccBatch
  alias ThamaniDawa.NumberFormat
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.Organization
  alias ThamaniDawa.Partners.Webhooks.Publisher

  require Logger
  alias ThamaniDawa.RegistryCache
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites.Site

  @doc false
  def create_product(%Scope{} = scope, organization_id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_serials_generate) do
      create_product(organization_id, attrs)
    end
  end

  @doc false
  def declare_serials(
        %Scope{} = scope,
        organization_id,
        user,
        batch_id,
        kind,
        serials,
        opts
      )
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_reconcile) do
      declare_serials(organization_id, user, batch_id, kind, serials, opts)
    end
  end

  @doc false
  def create_batch(%Scope{} = scope, organization_id, product_id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_serials_generate) do
      create_batch(organization_id, product_id, attrs)
    end
  end

  @doc false
  def find_or_create_batch(%Scope{} = scope, organization_id, product_id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper) do
      find_or_create_batch(organization_id, product_id, attrs)
    end
  end

  @doc false
  def create_manual_serial(%Scope{} = scope, organization_id, batch, sscc, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper) do
      create_manual_serial(organization_id, batch, sscc, attrs)
    end
  end

  @doc false
  def create_sscc(
        %Scope{} = scope,
        organization_id,
        product,
        batches,
        member_params,
        opts
      )
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shippers_generate) do
      create_sscc(organization_id, product, batches, member_params, opts)
    end
  end

  @doc false
  def pack_serials_into_shipper(
        %Scope{} = scope,
        organization_id,
        product,
        batch,
        serials,
        attrs,
        opts
      )
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper) do
      pack_serials_into_shipper(organization_id, product, batch, serials, attrs, opts)
    end
  end

  @doc """
  Unpacks selected serials from a minted manufacturer shipper into a new SSCC
  via GS1, then records the unpack and pack events for PPB.
  """
  def repack_shipper(%Scope{} = scope, source_id, serials, reason) do
    ShipperRepack.run(scope, source_id, serials, reason)
  end

  @doc """
  Moves every serial in a minted shipper into a new SSCC with a new origin
  and destination GLN. The old shipper stays on record, empty. `parties`
  holds `from_gln` and `to_gln` (plus optional company names and addresses).
  """
  def relocate_shipper(%Scope{} = scope, source_id, parties, reason) do
    ShipperRepack.run(scope, source_id, [], reason, parties: parties)
  end

  @doc false
  def add_batch_to_sscc(%Scope{} = scope, organization_id, sscc_id, batch_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper) do
      add_batch_to_sscc(organization_id, sscc_id, batch_id)
    end
  end

  @doc false
  def approve_aggregation(%Scope{} = scope, organization_id, user, id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper) do
      approve_aggregation(organization_id, user, id)
    end
  end

  @doc false
  def reject_aggregation(%Scope{} = scope, organization_id, user, id, reason)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_aggregate_shipper) do
      reject_aggregation(organization_id, user, id, reason)
    end
  end

  @doc false
  def create_shipment(%Scope{} = scope, organization_id, user, attrs, selections)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_prepare) do
      create_shipment(organization_id, user, attrs, selections)
    end
  end

  @doc false
  def create_shipment_from_pallet(
        %Scope{} = scope,
        organization_id,
        user,
        pallet_id,
        order_number
      )
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_prepare) do
      create_shipment_from_pallet(organization_id, user, pallet_id, order_number)
    end
  end

  @doc false
  def update_shipment_units(%Scope{} = scope, organization_id, id, selections)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_prepare) do
      update_shipment_units(organization_id, id, selections)
    end
  end

  @doc false
  def update_shipment_details(%Scope{} = scope, organization_id, id, attrs, selections)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_prepare) do
      update_shipment_details(organization_id, id, attrs, selections)
    end
  end

  @doc false
  def change_shipment_destination(%Scope{} = scope, organization_id, user, id, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_prepare) do
      change_shipment_destination(organization_id, user, id, attrs)
    end
  end

  @doc false
  def cancel_shipment(%Scope{} = scope, organization_id, user, id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_prepare) do
      cancel_shipment(organization_id, user, id)
    end
  end

  @doc false
  def submit_shipment(%Scope{} = scope, organization_id, id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_prepare) do
      submit_shipment(organization_id, id)
    end
  end

  @doc false
  def approve_shipment(%Scope{} = scope, organization_id, user, id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_dispatch) do
      approve_shipment(organization_id, user, id)
    end
  end

  @doc false
  def dispatch_unit(%Scope{} = scope, organization_id, user, unit, attrs)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_shipment_dispatch) do
      dispatch_unit(organization_id, user, unit, attrs)
    end
  end

  @doc "PubSub topic for an organization's manufacturer shipment updates."
  def topic(organization_id), do: "manufacturer_shipments:#{organization_id}"

  def subscribe(organization_id),
    do: Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, topic(organization_id))

  @doc "PubSub topic for shipments arriving at an organization."
  def incoming_topic(organization_id), do: "manufacturer_incoming:#{organization_id}"

  def subscribe_incoming(organization_id),
    do: Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, incoming_topic(organization_id))

  @product_page_size 10
  # GS1 reads can take a couple of seconds; a page refresh a few moments
  # later should not re-hit the member API. Generation updates invalidate
  # these entries explicitly.
  @gs1_read_ttl_ms :timer.seconds(60)

  # Products

  @doc "Lists an organization's manufactured products, most recently added first."
  def list_products(organization_id) do
    Repo.all(
      from p in Product,
        where: p.organization_id == ^organization_id,
        order_by: [desc: p.inserted_at, desc: p.id]
    )
  end

  @doc """
  Lists an organization's products with their SSCC and serial counts, for
  the Products page's stats table.
  """
  def list_products_with_counts(organization_id) do
    sscc_counts =
      from s in ShipperSscc,
        where: s.gtin == parent_as(:product).gtin and s.organization_id == ^organization_id,
        select: count(s.id)

    serial_counts =
      from s in Serial,
        where: s.manufacturer_product_id == parent_as(:product).id,
        select: count(s.id)

    Repo.all(
      from p in Product,
        as: :product,
        where: p.organization_id == ^organization_id,
        order_by: [desc: p.inserted_at, desc: p.id],
        select: %{
          product: p,
          sscc_count: subquery(sscc_counts),
          serial_count: subquery(serial_counts)
        }
    )
  end

  def paginate_products_with_counts(organization_id, opts \\ []) do
    page = max(Keyword.get(opts, :page, 1), 1)
    page_size = Keyword.get(opts, :page_size, @product_page_size)
    search = opts |> Keyword.get(:search, "") |> to_string() |> String.trim()

    base_query = from p in Product, where: p.organization_id == ^organization_id

    base_query =
      if search == "" do
        base_query
      else
        pattern = "%#{search}%"

        where(
          base_query,
          [p],
          ilike(p.gtin, ^pattern) or ilike(p.name, ^pattern) or
            ilike(coalesce(p.brand_owner, ""), ^pattern) or
            ilike(coalesce(p.description, ""), ^pattern)
        )
      end

    total_entries = Repo.aggregate(base_query, :count)
    total_pages = max(ceil(total_entries / page_size), 1)
    page = min(page, total_pages)

    sscc_counts =
      from s in ShipperSscc,
        where: s.gtin == parent_as(:product).gtin and s.organization_id == ^organization_id,
        select: count(s.id)

    serial_counts =
      from s in Serial,
        where: s.manufacturer_product_id == parent_as(:product).id,
        select: count(s.id)

    entries =
      Repo.all(
        from p in base_query,
          as: :product,
          order_by: [desc: p.inserted_at, desc: p.id],
          limit: ^page_size,
          offset: ^((page - 1) * page_size),
          select: %{
            product: p,
            sscc_count: subquery(sscc_counts),
            serial_count: subquery(serial_counts)
          }
      )

    %{
      entries: entries,
      page_number: page,
      page_size: page_size,
      total_entries: total_entries,
      total_pages: total_pages
    }
  end

  @doc """
  Fetches the Products page catalogue from the GS1 member JSON API.

  GS1 is the source of truth for which products are visible; local-only
  products are never included. Reads stay cheap: GTINs new to GS1 are
  adopted locally and a changed GS1 status is mirrored, but names and
  descriptions only refresh on an explicit `sync_products/1`. Returns
  `{:ok, entries, skipped}` where `skipped` lists GS1 products that could
  not be stored locally, with reasons.
  """
  def list_gs1_products(organization_id) do
    with {:ok, products} <- fetch_gs1_products(organization_id) do
      products = valid_api_products(products)
      {local_by_gtin, skipped} = reconcile_products(organization_id, products, :read)

      {:ok, Enum.flat_map(products, &api_product_entry(&1, local_by_gtin)), skipped}
    end
  end

  defp valid_api_products(products) do
    products
    |> Enum.filter(&(is_binary(&1["gtin"]) and &1["gtin"] != ""))
    |> Enum.uniq_by(& &1["gtin"])
  end

  defp fetch_gs1_products(organization_id) do
    RegistryCache.fetch(
      {:gs1_products, organization_id},
      fn ->
        MemberApi.list_products(%{}, api_token: Organizations.gs1_api_key(organization_id))
      end,
      &RegistryCache.default_cacheable?/1,
      ttl_ms: @gs1_read_ttl_ms
    )
  end

  defp api_product_entry(api_product, local_by_gtin) do
    case local_by_gtin[api_product["gtin"]] do
      nil ->
        []

      product ->
        [
          %{
            product: product,
            serial_count: api_count(api_product["serial_count"])
          }
        ]
    end
  end

  @doc "Fetches a product scoped to the organization."
  def get_product!(organization_id, id) do
    Repo.get_by!(Product, id: id, organization_id: organization_id)
  end

  @doc "Fetches a product by its GTIN, scoped to the organization."
  def get_product_by_gtin!(organization_id, gtin) do
    Repo.get_by!(Product, gtin: gtin, organization_id: organization_id)
  end

  @doc "Total serials and SSCCs generated across an organization's products."
  def generation_counts(organization_id) do
    %{
      serials: count(Serial, organization_id),
      ssccs: count(ShipperSscc, organization_id)
    }
  end

  @doc """
  Returns GS1's current serial and SSCC counts keyed by GTIN.

  These totals include identifiers issued outside this application, so callers
  should prefer them over local counts whenever the member API is available.
  """
  def remote_product_counts(organization_id, opts \\ []) do
    fetch =
      if opts == [] do
        fetch_gs1_products(organization_id)
      else
        opts = Keyword.put_new(opts, :api_token, Organizations.gs1_api_key(organization_id))
        MemberApi.list_products(%{}, opts)
      end

    with {:ok, products} <- fetch do
      counts = Enum.reduce(products, %{}, &put_remote_product_count/2)
      {:ok, counts}
    end
  end

  defp put_remote_product_count(product, acc) do
    case Map.get(product, "gtin") do
      gtin when is_binary(gtin) and gtin != "" ->
        Map.put(acc, gtin, %{
          serial_count: api_count(product["serial_count"]),
          sscc_count: api_count(product["sscc_count"])
        })

      _other ->
        acc
    end
  end

  defp api_count(value) when is_integer(value) and value >= 0, do: value

  defp api_count(value) when is_binary(value) do
    case Integer.parse(value) do
      {count, ""} when count >= 0 -> count
      _other -> 0
    end
  end

  defp api_count(_value), do: 0

  @doc "Changeset for building or editing a product form."
  def change_product(product \\ %Product{}, attrs \\ %{}) do
    Product.changeset(product, attrs)
  end

  @doc "Creates a manufactured product."
  def create_product(organization_id, attrs) do
    %Product{organization_id: organization_id}
    |> Product.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Updates a manufactured product."
  def update_product(%Product{} = product, attrs) do
    product
    |> Product.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Syncs this organization's product catalogue from the GS1 member API
  (`GET /HBS/products`), upserting by GTIN. Manual add + bulk import still
  work alongside this — a product created by hand is simply adopted (its
  name/description/status refreshed) the first time a sync sees its GTIN.
  """
  def sync_products(%Scope{} = scope, organization_id)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :integrations_manage) do
      sync_products(organization_id, [])
    end
  end

  def sync_products(organization_id, opts) do
    opts = Keyword.put_new(opts, :api_token, Organizations.gs1_api_key(organization_id))

    case MemberApi.list_products(%{}, opts) do
      {:ok, products} when is_list(products) ->
        missing_gtin =
          products
          |> Enum.reject(&(is_binary(&1["gtin"]) and &1["gtin"] != ""))
          |> Enum.map(&skipped_product(&1, ["GTIN is missing"]))

        products = valid_api_products(products)
        {_local_by_gtin, skipped} = reconcile_products(organization_id, products, :sync)
        RegistryCache.delete({:gs1_products, organization_id})

        {:ok, %{synced: length(products) - length(skipped), skipped: missing_gtin ++ skipped}}

      {:error, _reason} = error ->
        error
    end
  end

  def sync_products(organization_id), do: sync_products(organization_id, [])

  defp reconcile_products(organization_id, products, mode) do
    gtins = Enum.map(products, & &1["gtin"])

    local_by_gtin =
      from(p in Product, where: p.organization_id == ^organization_id and p.gtin in ^gtins)
      |> Repo.all()
      |> Map.new(&{&1.gtin, &1})

    {local_by_gtin, skipped} =
      Enum.reduce(products, {local_by_gtin, []}, fn attrs, {local, skipped} ->
        case reconcile_product(organization_id, local[attrs["gtin"]], attrs, mode) do
          {:ok, product} -> {Map.put(local, product.gtin, product), skipped}
          {:error, reasons} -> {local, [skipped_product(attrs, reasons) | skipped]}
        end
      end)

    {local_by_gtin, Enum.reverse(skipped)}
  end

  defp reconcile_product(organization_id, nil, attrs, _mode) do
    changeset = Product.changeset(%Product{organization_id: organization_id}, attrs)

    case Repo.insert(changeset, on_conflict: :nothing, conflict_target: [:organization_id, :gtin]) do
      {:ok, %Product{id: id} = product} when not is_nil(id) ->
        {:ok, product}

      {:ok, _conflict} ->
        {:ok,
         Repo.get_by!(Product, organization_id: organization_id, gtin: changeset.changes.gtin)}

      {:error, changeset} ->
        skip_on_error({:error, changeset})
    end
  end

  defp reconcile_product(_organization_id, %Product{} = product, attrs, :sync),
    do: product |> update_product(attrs) |> skip_on_error()

  defp reconcile_product(_organization_id, %Product{} = product, %{"status" => status}, :read)
       when is_binary(status) and status != product.status,
       do: product |> update_product(%{"status" => status}) |> skip_on_error()

  defp reconcile_product(_organization_id, %Product{} = product, _attrs, :read),
    do: {:ok, product}

  defp skip_on_error({:ok, product}), do: {:ok, product}
  defp skip_on_error({:error, changeset}), do: {:error, skip_reasons(changeset)}

  defp skipped_product(attrs, reasons) do
    %{gtin: attrs["gtin"], name: attrs["name"], reasons: reasons}
  end

  defp skip_reasons(%Ecto.Changeset{} = changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {message, opts} ->
      Enum.reduce(opts, message, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
    |> Enum.flat_map(fn {field, messages} ->
      Enum.map(messages, &"#{Phoenix.Naming.humanize(field)} #{&1}")
    end)
  end

  # Batches

  @doc "Lists a product's batches with their serial counts, most recent first."
  def list_batches(organization_id, product_id) do
    Repo.all(batches_with_serial_counts(organization_id, product_id))
  end

  @doc "One page of a product's batches with their serial counts, newest first."
  def paginate_batches(organization_id, product_id, page) do
    organization_id
    |> batches_with_serial_counts(product_id)
    |> Repo.paginate(page: page)
  end

  defp batches_with_serial_counts(organization_id, product_id) do
    counts =
      from s in Serial,
        join: b in Batch,
        on: b.id == s.manufacturer_batch_id,
        where: b.organization_id == ^organization_id and b.manufacturer_product_id == ^product_id,
        group_by: s.manufacturer_batch_id,
        select: %{batch_id: s.manufacturer_batch_id, serials: count(s.id)}

    from b in Batch,
      left_join: c in subquery(counts),
      on: c.batch_id == b.id,
      where: b.organization_id == ^organization_id and b.manufacturer_product_id == ^product_id,
      order_by: [desc: b.inserted_at, desc: b.id],
      select: {b, type(coalesce(c.serials, 0), :integer)}
  end

  @doc "Fetches a batch scoped to the organization."
  def get_batch!(organization_id, id) do
    Repo.get_by!(Batch, id: id, organization_id: organization_id)
  end

  @doc "Finds a locally managed manufacturer batch by product and lot number."
  def get_batch_by_product_and_no(organization_id, product_id, batch_no) do
    Repo.get_by(Batch,
      organization_id: organization_id,
      manufacturer_product_id: product_id,
      batch_no: batch_no
    )
  end

  @doc "Batches tied to manufacturer EPCIS events, with product names, newest first."
  def list_batches_for_epcis(organization_id, batch_ids) when is_list(batch_ids) do
    Repo.all(
      from b in Batch,
        join: p in Product,
        on: p.id == b.manufacturer_product_id,
        where: b.organization_id == ^organization_id and b.id in ^batch_ids,
        order_by: [desc: b.inserted_at, desc: b.id],
        select: %{
          id: b.id,
          batch_no: b.batch_no,
          product_name: p.name,
          gtin: p.gtin,
          batch: b
        }
    )
  end

  @doc """
  Derives a batch's reconciliation figures from persisted serials, shippers and
  sessions. Accepts a `Batch` struct or a batch id scoped to `organization_id`.
  """
  def batch_reconciliation(organization_id, batch_id) when is_integer(batch_id) do
    batch =
      Repo.get_by!(Batch, id: batch_id, organization_id: organization_id)

    batch_reconciliation(organization_id, batch)
  end

  def batch_reconciliation(organization_id, %Batch{} = batch) do
    counts =
      Repo.one(
        from s in Serial,
          left_join: shipper in ShipperSscc,
          on: shipper.id == s.manufacturer_shipper_sscc_id,
          where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch.id,
          select: %{
            generated: count(s.id),
            packed:
              filter(
                count(s.id),
                shipper.status in ["awaiting_packing", "completed", "in_transit"]
              ),
            damaged: filter(count(s.id), s.status == "damaged"),
            unused: filter(count(s.id), s.status == "unused")
          }
      ) || %{generated: 0, packed: 0, damaged: 0, unused: 0}

    generated = counts.generated
    packed = counts.packed
    damaged = counts.damaged
    unused = counts.unused

    open_session_ids =
      Repo.all(
        from s in AggregationSession,
          where:
            s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch.id and
              s.session_type == "shipper" and
              s.status not in ["completed", "cancelled"],
          order_by: [asc: s.id],
          select: s.id
      )

    shippers =
      Repo.all(
        from s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where: s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch.id,
          select: %{id: s.id, code: s.code, status: s.status},
          order_by: [asc: s.id]
      )

    allocated_unused_shipper_codes =
      shippers
      |> Enum.filter(&(&1.status == "available"))
      |> Enum.map(& &1.code)

    %{
      generated: generated,
      packed: packed,
      damaged: damaged,
      unused: unused,
      outstanding: max(generated - packed - damaged - unused, 0),
      open_sessions: length(open_session_ids),
      open_session_ids: open_session_ids,
      awaiting_verification: Enum.count(shippers, &(&1.status == "awaiting_verification")),
      completed_shippers:
        Enum.count(shippers, &(&1.status in ["awaiting_packing", "completed", "in_transit"])),
      allocated_unused_shippers: length(allocated_unused_shipper_codes),
      allocated_unused_shipper_codes: allocated_unused_shipper_codes
    }
  end

  @doc "Derived manufacturing lifecycle for a batch carrying its organization id."
  def batch_lifecycle(%Batch{organization_id: organization_id} = batch) do
    batch_lifecycle(organization_id, batch)
  end

  def batch_lifecycle(organization_id, batch_id) when is_integer(batch_id) do
    batch_lifecycle(
      organization_id,
      Repo.get_by!(Batch, id: batch_id, organization_id: organization_id)
    )
  end

  def batch_lifecycle(organization_id, %Batch{} = batch) do
    if is_nil(batch.manufacturing_completed_at) do
      lifecycle_from_operation(organization_id, batch)
    else
      :completed
    end
  end

  defp lifecycle_from_operation(organization_id, batch) do
    case latest_operation(organization_id, batch.id) do
      nil ->
        if local_serials?(organization_id, batch.id),
          do: batch_packing_lifecycle(organization_id, batch),
          else: :generating

      operation when operation.serial_allocation_status != "completed" ->
        :generating

      operation ->
        if prepacked_shippers_pending?(batch, operation),
          do: :generating,
          else: batch_packing_lifecycle(organization_id, batch)
    end
  end

  defp local_serials?(organization_id, batch_id) do
    Repo.exists?(
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id
    )
  end

  defp prepacked_shippers_pending?(%Batch{shipper_labels_requested: true}, operation),
    do: operation.create_shippers and operation.sscc_allocation_status != "completed"

  defp prepacked_shippers_pending?(_batch, _operation), do: false

  defp batch_packing_lifecycle(organization_id, batch) do
    reconciliation = batch_reconciliation(organization_id, batch)

    cond do
      reconciliation.outstanding == 0 and reconciliation.open_sessions == 0 and
          reconciliation.awaiting_verification == 0 ->
        :ready_to_complete

      reconciliation.generated > 0 and reconciliation.packed == 0 and
          reconciliation.open_sessions == 0 ->
        :ready_to_pack

      true ->
        :packing
    end
  end

  @doc "Whether a batch has a generation, reporting or paused-tier problem."
  def batch_needs_attention?(%Batch{organization_id: organization_id} = batch) do
    batch_needs_attention?(organization_id, batch)
  end

  def batch_needs_attention?(organization_id, batch_id) when is_integer(batch_id) do
    batch_needs_attention?(
      organization_id,
      Repo.get_by!(Batch, id: batch_id, organization_id: organization_id)
    )
  end

  def batch_needs_attention?(organization_id, %Batch{} = batch) do
    generation_problem? =
      Repo.exists?(
        from o in GenerationOperation,
          where:
            o.organization_id == ^organization_id and o.manufacturer_batch_id == ^batch.id and
              (o.status in ["reconciliation_required", "needs_attention", "failed"] or
                 o.serial_allocation_status in [
                   "reconciliation_required",
                   "needs_attention",
                   "failed"
                 ] or
                 o.sscc_allocation_status in [
                   "reconciliation_required",
                   "needs_attention",
                   "failed"
                 ])
      )

    reporting_problem? =
      Enum.any?(Outbox.list_events_for_batch(organization_id, batch.id), fn event ->
        event.status in ["rejected", "dead"]
      end)

    reporting_problem? or generation_problem? or manufacturer_reporting_paused?(organization_id)
  end

  @doc "Lifecycle, attention flag and reconciliation figures for a batch."
  def batch_status(%Batch{organization_id: organization_id} = batch) do
    batch_status(organization_id, batch)
  end

  def batch_status(organization_id, batch_id) when is_integer(batch_id) do
    batch_status(
      organization_id,
      Repo.get_by!(Batch, id: batch_id, organization_id: organization_id)
    )
  end

  def batch_status(organization_id, %Batch{} = batch) do
    lifecycle = batch_lifecycle(organization_id, batch)

    %{
      lifecycle: lifecycle,
      stage: stage_from_lifecycle(batch, lifecycle),
      needs_attention?: batch_needs_attention?(organization_id, batch),
      reconciliation: batch_reconciliation(organization_id, batch)
    }
  end

  @doc "Operational stage for a batch, including the print-now packing confirmation gate."
  def batch_stage(%Batch{organization_id: organization_id} = batch),
    do: batch_stage(organization_id, batch)

  def batch_stage(organization_id, batch_id) when is_integer(batch_id),
    do:
      batch_stage(
        organization_id,
        Repo.get_by!(Batch, id: batch_id, organization_id: organization_id)
      )

  def batch_stage(organization_id, %Batch{} = batch),
    do: stage_from_lifecycle(batch, batch_lifecycle(organization_id, batch))

  defp stage_from_lifecycle(_batch, :completed), do: :completed
  defp stage_from_lifecycle(_batch, :generating), do: :generating
  defp stage_from_lifecycle(_batch, :ready_to_pack), do: :ready_to_pack
  defp stage_from_lifecycle(_batch, :packing), do: :packing

  defp stage_from_lifecycle(
         %Batch{shipper_labels_requested: true, packing_confirmed_at: nil},
         :ready_to_complete
       ),
       do: :ready_to_confirm_packing

  defp stage_from_lifecycle(_batch, :ready_to_complete), do: :ready_to_complete

  @doc """
  Parses one or more declaration scans with the shared GS1 decoder and returns
  de-duplicated serial values. Bare serials are accepted; a GTIN or batch on
  the scan is checked against `:product` / `:batch` when supplied.
  """
  def parse_declaration_scan(raw, opts \\ []) do
    expected_gtin = opts[:gtin] || (opts[:product] && opts[:product].gtin)
    expected_batch = opts[:batch_no] || (opts[:batch] && opts[:batch].batch_no)

    values =
      raw
      |> List.wrap()
      |> Enum.flat_map(&split_scan_values/1)
      |> Enum.uniq()

    if values == [] do
      {:error, :unreadable}
    else
      results = Enum.map(values, &parse_one_declaration_scan(&1, expected_gtin, expected_batch))

      case Enum.find(results, &match?({:error, _}, &1)) do
        {:error, _reason} = error -> error
        nil -> {:ok, Enum.map(results, fn {:ok, value} -> value end)}
      end
    end
  end

  @doc """
  Declares a set of serials as damaged or unused. Refuses the whole request if
  any serial is unknown, from another batch, already declared or in a shipper.
  """
  def declare_serials(organization_id, user, batch_id, kind, serials, opts \\ []) do
    if kind in SerialDeclaration.kinds() do
      result =
        Repo.transaction(fn ->
          declare_serials_in_transaction(organization_id, user, batch_id, kind, serials, opts)
        end)

      unwrap_transaction(result)
    else
      {:error, :invalid_kind}
    end
  end

  @doc """
  Declares serials of a shipper that is still awaiting packing as damaged or
  unused. The serials leave the shipper's planned contents before they are
  declared, so the shipper's aggregation is later recorded without them.
  """
  def declare_shipper_serials(%Scope{} = scope, organization_id, shipper_id, kind, serials, opts)
      when scope.organization_id == organization_id do
    with :ok <- Authorization.authorize(scope, :mfg_reconcile) do
      if kind in SerialDeclaration.kinds() do
        fn ->
          declare_shipper_serials_in_transaction(
            organization_id,
            scope.user,
            shipper_id,
            kind,
            serials,
            opts
          )
        end
        |> Repo.transaction()
        |> unwrap_transaction()
      else
        {:error, :invalid_kind}
      end
    end
  end

  def declare_shipper_serials(_scope, _organization_id, _shipper_id, _kind, _serials, _opts),
    do: {:error, :unauthorized}

  defp declare_shipper_serials_in_transaction(
         organization_id,
         user,
         shipper_id,
         kind,
         serials,
         opts
       ) do
    shipper =
      Repo.one(
        from s in ShipperSscc,
          where: s.id == ^shipper_id and s.organization_id == ^organization_id,
          lock: "FOR UPDATE"
      ) || Repo.rollback(:not_found)

    if shipper.status != "awaiting_packing", do: Repo.rollback(:shipper_locked)

    batch = locked_batch!(organization_id, shipper.manufacturer_batch_id, :batch_completed)
    product = Repo.get!(Product, batch.manufacturer_product_id)

    values =
      case parse_declaration_scan(serials, product: product, batch: batch) do
        {:ok, values} -> values
        {:error, _reason} = error -> Repo.rollback(error)
      end

    outside =
      Repo.all(
        from s in Serial,
          where:
            s.organization_id == ^organization_id and s.serial in ^values and
              (s.manufacturer_shipper_sscc_id != ^shipper.id or
                 is_nil(s.manufacturer_shipper_sscc_id)),
          select: s.serial
      )

    found =
      Repo.all(
        from s in Serial,
          where: s.organization_id == ^organization_id and s.serial in ^values,
          select: s.serial
      )

    invalid =
      Enum.map(outside, &%{serial: &1, reason: :not_in_shipper}) ++
        Enum.map(values -- found, &%{serial: &1, reason: :unknown})

    if invalid != [], do: Repo.rollback({:invalid_serials, invalid})

    {removed, _} =
      Repo.update_all(
        from(s in Serial,
          where:
            s.organization_id == ^organization_id and
              s.manufacturer_shipper_sscc_id == ^shipper.id and
              s.serial in ^values
        ),
        set: [manufacturer_shipper_sscc_id: nil]
      )

    remaining = Enum.reject(shipper.packed_serials || [], &(&1 in values))

    shipper
    |> Ecto.Changeset.change(
      packed_serials: remaining,
      count_of_trade_items: max((shipper.count_of_trade_items || 0) - removed, 0)
    )
    |> Repo.update!()

    Repo.update_all(from(b in Batch, where: b.id == ^batch.id), inc: [packed_count: -removed])

    declare_serial_values(organization_id, user, batch, product, kind, values, opts)
  end

  defp declare_serials_in_transaction(organization_id, user, batch_id, kind, serials, opts) do
    batch = locked_batch!(organization_id, batch_id, :batch_completed)
    product = Repo.get!(Product, batch.manufacturer_product_id)

    case parse_declaration_scan(serials, product: product, batch: batch) do
      {:ok, values} ->
        declare_serial_values(organization_id, user, batch, product, kind, values, opts)

      {:error, _reason} = error ->
        Repo.rollback(error)
    end
  end

  defp declare_serial_values(organization_id, user, batch, product, kind, values, opts) do
    serial_rows =
      Repo.all(
        from s in Serial,
          where: s.organization_id == ^organization_id and s.serial in ^values,
          preload: [:batch]
      )

    rows = Map.new(serial_rows, &{&1.serial, &1})

    invalid = invalid_declaration_serials(values, rows, batch)

    if invalid != [], do: Repo.rollback({:invalid_serials, invalid})

    declared_at = DateTime.utc_now(:second)
    note = declaration_note(opts)

    declaration =
      %SerialDeclaration{
        organization_id: organization_id,
        manufacturer_batch_id: batch.id,
        declared_by_id: user.id,
        declared_at: declared_at
      }
      |> SerialDeclaration.changeset(%{kind: kind, note: note})
      |> Repo.insert!()

    serial_ids = Enum.map(values, &Map.fetch!(rows, &1).id)

    from(s in Serial,
      where: s.organization_id == ^organization_id and s.id in ^serial_ids
    )
    |> Repo.update_all(set: [status: kind, manufacturer_serial_declaration_id: declaration.id])

    if kind == "damaged",
      do:
        ThamaniDawa.Notifications.event(organization_id, "damaged", %{
          "declaration_id" => declaration.id
        })

    write_audit_log!(
      organization_id,
      user.id,
      "declare_serials",
      "manufacturer_serial_declarations",
      declaration.id,
      %{},
      %{
        "kind" => kind,
        "serials" => values,
        "declared_at" => DateTime.to_iso8601(declared_at)
      },
      ["kind", "serials", "status"]
    )

    declared_serials = Enum.map(values, &Map.fetch!(rows, &1))

    case kind do
      "damaged" ->
        record_declaration_damage(organization_id, product, batch, declaration, declared_serials)

      "unused" ->
        record_declaration_unused(organization_id, product, batch, declaration, declared_serials)
    end

    declaration
  end

  defp invalid_declaration_serials(values, rows, batch) do
    Enum.flat_map(values, fn value ->
      case Map.get(rows, value) do
        nil ->
          [%{serial: value, reason: :unknown}]

        serial ->
          declaration_issue(value, serial, batch)
      end
    end)
  end

  defp declaration_issue(value, serial, batch) do
    cond do
      serial.manufacturer_batch_id != batch.id ->
        [%{serial: value, reason: :other_batch}]

      serial.status != "available" ->
        [%{serial: value, reason: :already_declared}]

      not is_nil(serial.manufacturer_shipper_sscc_id) ->
        [%{serial: value, reason: :in_shipper}]

      true ->
        []
    end
  end

  defp record_declaration_damage(organization_id, product, batch, declaration, declared_serials) do
    case Epcis.record_manufacturer_damage(
           organization_id,
           product,
           batch,
           declaration,
           declared_serials,
           batch.from_gln
         ) do
      {:ok, _event} -> :ok
      {:error, reason} -> Repo.rollback({:epcis_unbuildable, reason})
    end
  end

  defp record_declaration_unused(organization_id, product, batch, declaration, declared_serials) do
    case Enum.reject(declared_serials, &is_nil(&1.commissioned_at)) do
      [] ->
        :ok

      commissioned ->
        case Epcis.record_manufacturer_unused(
               organization_id,
               product,
               batch,
               declaration,
               commissioned,
               batch.from_gln
             ) do
          {:ok, _event} -> :ok
          {:error, reason} -> Repo.rollback({:epcis_unbuildable, reason})
        end
    end
  end

  defp locked_batch!(organization_id, batch_id, reason) do
    batch =
      Repo.one!(
        from b in Batch,
          where: b.id == ^batch_id and b.organization_id == ^organization_id,
          lock: "FOR UPDATE"
      )

    if not is_nil(batch.manufacturing_completed_at), do: Repo.rollback(reason)
    batch
  end

  @doc """
  Confirms that a print-now batch has been packed. Every serial must be
  accounted for and every generated shipper must be complete. The batch must
  still be open and not already confirmed.
  """
  def confirm_packing(%Scope{} = scope, organization_id, batch_id)
      when scope.organization_id == organization_id do
    result =
      Repo.transaction(fn ->
        batch =
          Repo.one!(
            from b in Batch,
              where: b.id == ^batch_id and b.organization_id == ^organization_id,
              lock: "FOR UPDATE"
          )

        if not is_nil(batch.manufacturing_completed_at), do: Repo.rollback(:already_completed)
        if not is_nil(batch.packing_confirmed_at), do: Repo.rollback(:already_confirmed)
        if not batch.shipper_labels_requested, do: Repo.rollback(:not_required)

        blockers = packing_blockers(batch, batch_reconciliation(organization_id, batch))
        if blockers != [], do: Repo.rollback({:not_ready, blockers})

        confirmed_at = DateTime.utc_now(:second)

        pack_awaiting_shippers!(organization_id, scope.user, batch, confirmed_at)

        updated =
          batch
          |> Ecto.Changeset.change(
            packing_confirmed_at: confirmed_at,
            packing_confirmed_by_id: scope.user.id
          )
          |> Repo.update!()

        write_audit_log!(
          organization_id,
          scope.user.id,
          "confirm_packing",
          "manufacturer_batches",
          batch.id,
          %{"packing_confirmed_at" => nil},
          %{"packing_confirmed_at" => confirmed_at},
          ["packing_confirmed_at", "packing_confirmed_by_id"]
        )

        updated
      end)

    result
    |> unwrap_transaction()
    |> Publisher.batch_result("batch.packing_confirmed")
  end

  def confirm_packing(_scope, _organization_id, _batch_id), do: {:error, :unauthorized}

  defp pack_awaiting_shippers!(organization_id, user, batch, packed_at) do
    shippers =
      Repo.all(
        from s in ShipperSscc,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == s.id,
          where:
            s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch.id and
              s.status == "awaiting_packing",
          order_by: [asc: s.shipper_index, asc: s.id]
      )

    if shippers != [] do
      product = Repo.get!(Product, batch.manufacturer_product_id)

      Enum.each(
        shippers,
        &pack_awaiting_shipper!(organization_id, user, product, batch, &1, packed_at)
      )
    end
  end

  defp pack_awaiting_shipper!(organization_id, user, product, batch, shipper, packed_at) do
    serials =
      Repo.all(
        from s in Serial,
          where:
            s.organization_id == ^organization_id and
              s.manufacturer_shipper_sscc_id == ^shipper.id and
              s.status not in ["damaged", "unused"],
          order_by: s.serial,
          select: s.serial
      )

    shipper =
      shipper
      |> Ecto.Changeset.change(
        status: "completed",
        completed_at: packed_at,
        packed_at: packed_at,
        packed_by_id: user.id,
        packed_serials: serials,
        count_of_trade_items: length(serials)
      )
      |> Repo.update!()

    if serials != [] do
      organization_id
      |> Epcis.record_manufacturer_serial_pack(
        product,
        shipper,
        Enum.map(serials, &%{serial: &1}),
        batch.from_gln
      )
      |> ensure_epcis_recorded!()
    end
  end

  @doc """
  Lists the shippers generated together with a print-now batch's serials, in
  label order, each with the serials the GS1 registry placed in it.
  """
  def list_packing_shippers(organization_id, %Batch{} = batch) do
    serials_query =
      from se in Serial,
        where: se.status not in ["damaged", "unused"],
        order_by: se.serial,
        select: [:id, :serial, :status, :manufacturer_shipper_sscc_id]

    Repo.all(
      from s in ShipperSscc,
        join: sb in SsccBatch,
        on: sb.manufacturer_shipper_sscc_id == s.id,
        where:
          s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch.id and
            not is_nil(s.generation_operation_id),
        order_by: [asc: s.shipper_index, asc: s.id],
        preload: [serials: ^serials_query]
    )
  end

  @doc """
  Records that a print-now shipper was packed as registered. The scanned
  serials must match the shipper's registered serials exactly. Once every
  shipper of the batch is packed, packing is confirmed for the batch.
  """
  def mark_shipper_packed(%Scope{} = scope, organization_id, batch_id, shipper_id, scanned)
      when scope.organization_id == organization_id and is_list(scanned) do
    result =
      Repo.transaction(fn ->
        batch =
          Repo.one!(
            from b in Batch,
              where: b.id == ^batch_id and b.organization_id == ^organization_id,
              lock: "FOR UPDATE"
          )

        if not is_nil(batch.manufacturing_completed_at), do: Repo.rollback(:already_completed)
        if not batch.shipper_labels_requested, do: Repo.rollback(:not_required)

        shippers = list_packing_shippers(organization_id, batch)

        shipper =
          Enum.find(shippers, &(&1.id == shipper_id)) || Repo.rollback(:not_found)

        if not is_nil(shipper.packed_at), do: Repo.rollback(:already_packed)

        expected = MapSet.new(shipper.serials, & &1.serial)
        if MapSet.new(scanned) != expected, do: Repo.rollback(:serials_mismatch)

        packed_at = DateTime.utc_now(:second)

        {1, _} =
          Repo.update_all(
            from(s in ShipperSscc, where: s.id == ^shipper.id),
            set: [packed_at: packed_at, packed_by_id: scope.user.id]
          )

        write_audit_log!(
          organization_id,
          scope.user.id,
          "mark_shipper_packed",
          "manufacturer_shipper_ssccs",
          shipper.id,
          %{"packed_at" => nil},
          %{"packed_at" => packed_at},
          ["packed_at", "packed_by_id"]
        )

        all_packed? = Enum.all?(shippers, &(&1.id == shipper.id or not is_nil(&1.packed_at)))
        {%{shipper | packed_at: packed_at}, all_packed? and is_nil(batch.packing_confirmed_at)}
      end)

    with {:ok, {shipper, confirm?}} <- unwrap_transaction(result) do
      confirmed? =
        confirm? and match?({:ok, _}, confirm_packing(scope, organization_id, batch_id))

      {:ok, %{shipper: shipper, packing_confirmed?: confirmed?}}
    end
  end

  def mark_shipper_packed(_scope, _organization_id, _batch_id, _shipper_id, _scanned),
    do: {:error, :unauthorized}

  @doc """
  Completes manufacturing for a batch. Only a user holding
  `:mfg_batch_complete` may perform it; open sessions, outstanding serials
  and shippers awaiting verification block completion. Print-now batches
  also need packing confirmation. Reporting failures are recorded but never
  block it.
  """
  def complete_batch(%Scope{} = scope, organization_id, batch_id) do
    case Authorization.authorize(scope, :mfg_batch_complete) do
      :ok ->
        result =
          Repo.transaction(fn ->
            complete_batch_in_transaction(scope, organization_id, batch_id)
          end)

        result
        |> unwrap_transaction()
        |> Publisher.batch_result("batch.completed")

      error ->
        error
    end
  end

  def complete_batch(_scope, _organization_id, _batch_id), do: {:error, :forbidden}

  defp complete_batch_in_transaction(scope, organization_id, batch_id) do
    batch =
      Repo.one!(
        from b in Batch,
          where: b.id == ^batch_id and b.organization_id == ^organization_id,
          lock: "FOR UPDATE"
      )

    if not is_nil(batch.manufacturing_completed_at),
      do: Repo.rollback(:already_completed)

    reconciliation = batch_reconciliation(organization_id, batch)

    blockers = completion_blockers(batch, reconciliation)

    if blockers != [], do: Repo.rollback({:not_ready, blockers})

    summary = Map.put(reconciliation, :planned_quantity, batch.pack_quantity)

    updated =
      batch
      |> Ecto.Changeset.change(
        manufacturing_completed_at: DateTime.utc_now(:second),
        manufacturing_completed_by_id: scope.user.id,
        completion_summary: summary
      )
      |> Repo.update!()

    write_audit_log!(
      organization_id,
      scope.user.id,
      "complete_batch",
      "manufacturer_batches",
      batch.id,
      %{"manufacturing_completed_at" => nil},
      summary,
      ["manufacturing_completed_at", "manufacturing_completed_by_id", "completion_summary"]
    )

    record_completion_commissioning(organization_id, batch)

    SubmissionWorker.enqueue_now_for_batch(organization_id, batch.id)

    updated
  end

  defp latest_operation(organization_id, batch_id) do
    Repo.one(
      from o in GenerationOperation,
        where: o.organization_id == ^organization_id and o.manufacturer_batch_id == ^batch_id,
        order_by: [desc: o.id],
        limit: 1
    )
  end

  defp manufacturer_reporting_paused?(organization_id) do
    Organizations.epcis_tier_paused?(
      Organizations.get_organization!(organization_id),
      "manufacturer"
    )
  end

  defp split_scan_values(value) when is_map(value) do
    value
    |> Map.get(:serial, Map.get(value, "serial", ""))
    |> split_scan_values()
  end

  defp split_scan_values(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.split([",", ";", "\n", "\r"], trim: true)
  end

  defp split_scan_values(value), do: value |> to_string() |> String.trim() |> List.wrap()

  defp parse_one_declaration_scan(value, expected_gtin, expected_batch) do
    case GS1Decoder.parse(value) do
      {:ok, %{serial: serial} = parsed}
      when is_binary(serial) and serial != "" ->
        with :ok <- verify_scan_field(:gtin, parsed.gtin, expected_gtin),
             :ok <- verify_scan_field(:batch, parsed.batch_no, expected_batch) do
          {:ok, String.trim(serial)}
        end

      {:ok, parsed} ->
        if Enum.any?([:gtin, :batch_no, :sscc, :gln], &parsed[&1]),
          do: {:error, :unreadable},
          else: bare_declaration_serial(value)

      {:error, _reason} ->
        bare_declaration_serial(value)
    end
  end

  defp bare_declaration_serial(value) do
    trimmed = String.trim(value)

    if trimmed != "" and String.length(trimmed) <= 20,
      do: {:ok, trimmed},
      else: {:error, :unreadable}
  end

  defp verify_scan_field(_field, nil, _expected), do: :ok
  defp verify_scan_field(_field, _actual, nil), do: :ok

  defp verify_scan_field(:gtin, actual, expected) do
    if normalize_gtin(actual) == normalize_gtin(expected),
      do: :ok,
      else: {:error, {:mismatch, :gtin}}
  end

  defp verify_scan_field(:batch, actual, expected) do
    if String.downcase(String.trim(actual)) == String.downcase(String.trim(expected)),
      do: :ok,
      else: {:error, {:mismatch, :batch}}
  end

  defp normalize_gtin(value) do
    value
    |> to_string()
    |> String.replace(~r/\D/, "")
    |> String.pad_leading(14, "0")
  end

  defp declaration_note(opts) do
    note = if is_map(opts), do: Map.get(opts, :note), else: Keyword.get(opts, :note)

    case note do
      note when is_binary(note) -> String.trim(note)
      _other -> nil
    end
  end

  defp packing_blockers(batch, reconciliation) do
    []
    |> maybe_blocker(reconciliation.outstanding > 0, %{
      kind: :outstanding_serials,
      message:
        "#{NumberFormat.number(reconciliation.outstanding)} serials are still unaccounted for.",
      path: "/manufacturer/batches/#{batch.id}?tab=serials"
    })
    |> maybe_blocker(reconciliation.open_sessions > 0, %{
      kind: :open_sessions,
      message: "#{reconciliation.open_sessions} shipper session(s) are still open.",
      path:
        case reconciliation.open_session_ids do
          [session_id | _] -> "/manufacturer/aggregations/#{session_id}"
          [] -> "/manufacturer/aggregations"
        end
    })
    |> maybe_blocker(reconciliation.awaiting_verification > 0, %{
      kind: :awaiting_verification,
      message:
        "#{reconciliation.awaiting_verification} shipper(s) are waiting for label verification.",
      path: awaiting_verification_path(organization_id_for_batch(batch), batch.id)
    })
    |> maybe_blocker(
      batch.shipper_labels_requested and
        reconciliation.completed_shippers < required_shipper_count(batch),
      %{
        kind: :print_now_shippers_incomplete,
        message: "Generated shippers are still being prepared.",
        path: "/manufacturer/batches/#{batch.id}?tab=shippers"
      }
    )
  end

  defp completion_blockers(batch, reconciliation) do
    blockers = packing_blockers(batch, reconciliation)

    maybe_blocker(
      blockers,
      batch.shipper_labels_requested and is_nil(batch.packing_confirmed_at),
      %{
        kind: :packing_not_confirmed,
        message: "Mark packing done before completing this batch.",
        path: "/manufacturer/batches/#{batch.id}?tab=overview"
      }
    )
  end

  defp required_shipper_count(%Batch{expected_shipper_count: count})
       when is_integer(count) and count > 0,
       do: count

  defp required_shipper_count(_batch), do: 1

  defp organization_id_for_batch(%Batch{organization_id: organization_id}), do: organization_id

  defp maybe_blocker(blockers, false, _blocker), do: blockers
  defp maybe_blocker(blockers, true, blocker), do: blockers ++ [blocker]

  defp awaiting_verification_path(organization_id, batch_id) do
    session =
      Repo.one(
        from s in AggregationSession,
          join: shipper in ShipperSscc,
          on: shipper.id == s.manufacturer_shipper_sscc_id,
          join: sb in SsccBatch,
          on: sb.manufacturer_shipper_sscc_id == shipper.id,
          where:
            s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id and
              s.status == "awaiting_label_verification",
          order_by: [asc: s.id],
          limit: 1,
          select: s.id
      )

    if is_nil(session),
      do: "/manufacturer/aggregations/batches/#{batch_id}/prepare",
      else: "/manufacturer/aggregations/#{session}"
  end

  defp record_completion_commissioning(organization_id, batch) do
    operations =
      Repo.all(
        from o in GenerationOperation,
          where: o.organization_id == ^organization_id and o.manufacturer_batch_id == ^batch.id,
          order_by: [asc: o.id]
      )

    product = Repo.get!(Product, batch.manufacturer_product_id)

    rows =
      Enum.map(operations, fn operation ->
        values =
          operation.serial_response
          |> serial_codes()
          |> Enum.map(&serial_code/1)
          |> Enum.reject(&is_nil/1)
          |> Enum.uniq()

        {operation, values}
      end)

    sets = commissioning_sets(rows, operations, organization_id, batch)

    sets
    |> Enum.reject(fn {_operation, serials} -> serials == [] end)
    |> Enum.each(fn {operation, serials} ->
      occurred_at = operation.serials_allocated_at || serials_created_at(serials, batch)

      result =
        Epcis.record_manufacturer_commission(
          organization_id,
          product,
          batch,
          serials,
          batch.from_gln,
          occurred_at: occurred_at
        )

      ensure_epcis_recorded!(result)
      mark_commissioned!(serials, occurred_at)
    end)
  end

  defp serials_created_at(serials, batch) do
    serials
    |> Enum.map(& &1.inserted_at)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(DateTime, fn -> batch.inserted_at end)
    |> DateTime.truncate(:second)
  end

  defp mark_commissioned!(serials, commissioned_at) do
    ids = Enum.map(serials, & &1.id)

    from(s in Serial, where: s.id in ^ids)
    |> Repo.update_all(set: [commissioned_at: DateTime.truncate(commissioned_at, :second)])
  end

  @doc """
  Commissions a batch's serials that have not been commissioned yet, for an
  organization reporting manufacturer events as each step happens. Does
  nothing in manual mode or once the batch is completed, where batch
  completion commissions the rest.
  """
  def commission_generated_serials(organization_id, batch_id)
      when is_integer(organization_id) and is_integer(batch_id) do
    if Organizations.manufacturer_epcis_automatic?(organization_id) do
      result =
        Repo.transaction(fn ->
          commission_generated_serials_in_transaction(organization_id, batch_id)
        end)

      unwrap_transaction(result)
    else
      {:ok, :manual}
    end
  end

  @doc """
  Commissions and sends the pending events of every batch not yet completed,
  for an organization that has just switched to automatic reporting.
  """
  def release_open_batches(organization_id) when is_integer(organization_id) do
    batch_ids =
      Repo.all(
        from b in Batch,
          where: b.organization_id == ^organization_id and is_nil(b.manufacturing_completed_at),
          select: b.id
      )

    Enum.each(batch_ids, fn batch_id ->
      case commission_generated_serials(organization_id, batch_id) do
        {:ok, _result} ->
          :ok

        error ->
          Logger.warning(
            "Automatic commissioning deferred for batch #{batch_id}: #{inspect(error)}"
          )
      end

      SubmissionWorker.enqueue_now_for_batch(organization_id, batch_id)
    end)
  end

  @doc "Runs automatic commissioning once a generation operation has finished; failures are left for batch completion."
  def commission_after_generation(%GenerationOperation{} = operation) do
    Publisher.serials_generated(operation)

    case commission_generated_serials(operation.organization_id, operation.manufacturer_batch_id) do
      {:ok, _result} ->
        :ok

      error ->
        Logger.warning(
          "Automatic commissioning deferred for batch #{operation.manufacturer_batch_id}: #{inspect(error)}"
        )

        :ok
    end
  end

  defp commission_generated_serials_in_transaction(organization_id, batch_id) do
    batch =
      Repo.one!(
        from b in Batch,
          where: b.id == ^batch_id and b.organization_id == ^organization_id,
          lock: "FOR UPDATE"
      )

    serials =
      Repo.all(
        from s in Serial,
          where:
            s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch.id and
              s.status != "unused" and is_nil(s.commissioned_at),
          order_by: [asc: s.serial]
      )

    cond do
      not is_nil(batch.manufacturing_completed_at) ->
        :completed

      serials == [] ->
        :nothing_to_commission

      true ->
        product = Repo.get!(Product, batch.manufacturer_product_id)
        occurred_at = serials_created_at(serials, batch)

        organization_id
        |> Epcis.record_manufacturer_commission(
          product,
          batch,
          serials,
          batch.from_gln,
          occurred_at: occurred_at
        )
        |> ensure_epcis_recorded!()

        mark_commissioned!(serials, occurred_at)
        :commissioned
    end
  end

  defp commissioning_sets(rows, operations, organization_id, batch) do
    if Enum.all?(rows, fn {_operation, values} -> values == [] end) do
      case operations do
        [operation | _] ->
          [{operation, batch_serials_excluding_unused(organization_id, batch.id)}]

        [] ->
          []
      end
    else
      Enum.map(rows, fn {operation, values} ->
        serials =
          Repo.all(
            from s in Serial,
              where:
                s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch.id and
                  s.serial in ^values and s.status != "unused" and is_nil(s.commissioned_at),
              order_by: [asc: s.serial]
          )

        {operation, serials}
      end)
    end
  end

  defp batch_serials_excluding_unused(organization_id, batch_id) do
    Repo.all(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id and
            s.status != "unused" and is_nil(s.commissioned_at),
        order_by: [asc: s.serial]
    )
  end

  defp write_audit_log!(
         organization_id,
         user_id,
         action,
         table_name,
         record_id,
         previous_state,
         new_state,
         changed_fields
       ) do
    %AuditLog{}
    |> AuditLog.changeset(%{
      action: action,
      table_name: table_name,
      record_id: record_id,
      user_id: user_id,
      organization_id: organization_id,
      previous_state: previous_state,
      new_state: new_state,
      changed_fields: changed_fields
    })
    |> Repo.insert!()
  end

  defp unwrap_transaction({:ok, value}), do: {:ok, value}
  defp unwrap_transaction({:error, {:error, reason}}), do: {:error, reason}
  defp unwrap_transaction(error), do: error

  defp ensure_epcis_recorded!({:ok, _result}), do: :ok

  defp ensure_epcis_recorded!({:error, {:epcis_unbuildable, _reason}} = error),
    do: Repo.rollback(error)

  defp ensure_epcis_recorded!({:error, reason}),
    do: Repo.rollback({:epcis_unbuildable, reason})

  @doc "Actual locally verified serials belonging to a shipper."
  def list_verified_shipper_serials(organization_id, shipper_id) do
    Repo.all(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.manufacturer_shipper_sscc_id == ^shipper_id,
        order_by: [asc: s.serial]
    )
  end

  @doc "Changeset for building or editing a batch form."
  def change_batch(batch \\ %Batch{}, attrs \\ %{}) do
    Batch.changeset(batch, attrs)
  end

  @doc "Returns the product's batch whose number matches, ignoring letter case and surrounding spaces."
  def find_batch_by_number(organization_id, product_id, batch_no) when is_binary(batch_no) do
    normalized = normalize_batch_number(batch_no)

    Repo.one(
      from b in Batch,
        where: b.organization_id == ^organization_id and b.manufacturer_product_id == ^product_id,
        where: fragment("lower(trim(?))", b.batch_no) == ^normalized,
        order_by: [asc: b.id],
        limit: 1
    )
  end

  def find_batch_by_number(_organization_id, _product_id, _batch_no), do: nil

  @doc """
  Whether GS1 already records a batch number for a GTIN, ignoring letter case
  and surrounding spaces. Returns `:unavailable` when GS1 does not answer in time.
  """
  def gs1_batch_number_status(organization_id, gtin, batch_no, timeout \\ 5_000) do
    task =
      Task.async(fn ->
        fetch_product_batches(organization_id, gtin, receive_timeout: timeout)
      end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, batches}} -> match_gs1_batch_number(batches, normalize_batch_number(batch_no))
      _other -> :unavailable
    end
  end

  defp match_gs1_batch_number(batches, normalized) do
    case Enum.find(batches, &(normalize_batch_number(&1.batch_no) == normalized)) do
      nil -> :available
      batch -> {:duplicate, batch.batch_no}
    end
  end

  defp normalize_batch_number(batch_no), do: batch_no |> String.trim() |> String.downcase()

  @doc "Creates a batch for a product."
  def create_batch(organization_id, product_id, attrs) do
    %Batch{organization_id: organization_id, manufacturer_product_id: product_id}
    |> Batch.changeset(attrs)
    |> Repo.insert()
    |> Publisher.batch_result("batch.created")
  end

  @doc """
  Finds the product's existing batch by batch number, or creates one — the
  "+ Serial" wizard's step 2 doesn't force picking an existing batch from a
  dropdown, so typing in a batch number that already exists reuses it
  instead of failing the unique constraint.
  """
  def find_or_create_batch(organization_id, product_id, attrs) do
    batch_no = attrs["batch_no"] || attrs[:batch_no]

    case Repo.get_by(Batch,
           organization_id: organization_id,
           manufacturer_product_id: product_id,
           batch_no: batch_no
         ) do
      nil ->
        create_batch(organization_id, product_id, attrs)

      batch ->
        reuse_existing_batch(batch, attrs)
    end
  end

  defp reuse_existing_batch(batch, attrs) do
    if batch_completed?(batch) do
      {:error, :batch_completed}
    else
      production_date = parse_date(attrs["production_date"] || attrs[:production_date])
      expiry_date = parse_date(attrs["expiry_date"] || attrs[:expiry_date])

      if batch.production_date == production_date and batch.expiry_date == expiry_date do
        {:ok, batch}
      else
        {:error,
         batch
         |> Batch.changeset(attrs)
         |> Ecto.Changeset.add_error(
           :batch_no,
           "already exists with different production or expiry dates"
         )}
      end
    end
  end

  def list_batches_for_serials(organization_id, product_id, search \\ "") do
    search = String.trim(search)

    query =
      from b in Batch,
        left_join: s in Serial,
        on: s.manufacturer_batch_id == b.id,
        where: b.organization_id == ^organization_id,
        where: b.manufacturer_product_id == ^product_id,
        group_by: b.id,
        order_by: [desc: b.inserted_at, desc: b.id],
        select: {b, count(s.id)}

    query =
      if search == "" do
        query
      else
        pattern = "%#{search}%"
        where(query, [b, s], ilike(b.batch_no, ^pattern) or ilike(s.serial, ^pattern))
      end

    Repo.all(query)
  end

  # Serials

  @per_page 50

  @doc """
  One page of a batch's serials, optionally filtered by a serial substring
  — queried and counted in SQL rather than loaded in full, since a batch
  can carry thousands of serials over repeated generation runs.
  """
  def paginate_serials(organization_id, batch_id, opts \\ []) do
    page = max(Keyword.get(opts, :page, 1), 1)
    page_size = Keyword.get(opts, :page_size, @per_page)
    search = opts |> Keyword.get(:search, "") |> to_string() |> String.trim()

    base_query =
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id

    base_query =
      if search == "",
        do: base_query,
        else: where(base_query, [s], ilike(s.serial, ^"%#{search}%"))

    total_entries = Repo.aggregate(base_query, :count)
    total_pages = max(ceil(total_entries / page_size), 1)
    page = min(page, total_pages)

    entries =
      Repo.all(
        from s in base_query,
          order_by: [asc: s.serial],
          limit: ^page_size,
          offset: ^((page - 1) * page_size)
      )

    %{
      entries: entries,
      page_number: page,
      page_size: page_size,
      total_entries: total_entries,
      total_pages: total_pages
    }
  end

  @doc """
  Lists the primary serials packed under a shipper SSCC, read from the GS1
  member API (`POST /get_sscc_contents`) rather than the local database, so
  the list reflects what GS1 has actually recorded for the case — including
  serials issued outside this application.

  Each entry carries its own GTIN, batch, and dates (a case may span several
  batches). Returns `{:ok, serials}` or `{:error, reason}` where reason is
  `:not_found`, `:unconfigured`, `:unauthorized`, `:forbidden`, or
  `:unavailable`.
  """
  def fetch_sscc_serials(organization_id, sscc_code, opts \\ []) when is_binary(sscc_code) do
    opts = Keyword.put_new(opts, :api_token, Organizations.gs1_api_key(organization_id))

    with {:ok, body} <- MemberApi.sscc_contents(sscc_code, opts) do
      serials =
        body
        |> Map.get("products", [])
        |> List.wrap()
        |> Enum.flat_map(&sscc_content_serials/1)
        |> Enum.sort_by(& &1.serial)

      {:ok, serials}
    end
  end

  @doc """
  A product's batches as GS1 records them (`POST /getbarcode_batches`),
  one entry per batch number with its dates and serial count, newest
  production first. Read from the member API, not the local database, so
  serials issued outside this application are included.
  """
  def fetch_product_batches(organization_id, gtin, opts \\ []) when is_binary(gtin) do
    RegistryCache.fetch(
      {:gs1_product_batches, organization_id, gtin},
      fn -> do_fetch_product_batches(organization_id, gtin, opts) end,
      &RegistryCache.default_cacheable?/1,
      ttl_ms: @gs1_read_ttl_ms
    )
  end

  defp do_fetch_product_batches(organization_id, gtin, opts) do
    opts = Keyword.put_new(opts, :api_token, Organizations.gs1_api_key(organization_id))

    local_batches =
      Map.new(
        Repo.all(
          from b in Batch,
            join: p in assoc(b, :product),
            where: b.organization_id == ^organization_id and p.gtin == ^gtin,
            select:
              {b.batch_no,
               %{
                 created_at: b.inserted_at,
                 local_id: b.id,
                 pack_quantity: b.pack_quantity,
                 packs_per_shipper: b.packs_per_shipper,
                 expected_shipper_count: b.expected_shipper_count,
                 destination: %{
                   to_gln: b.to_gln,
                   to_company_name: b.to_company_name,
                   to_address: b.to_address,
                   to_city: b.to_city,
                   to_country: b.to_country,
                   to_contact_name: b.to_contact_name,
                   to_contact_phone: b.to_contact_phone
                 }
               }}
        )
      )

    with {:ok, rows} <- MemberApi.barcode_batches(gtin, opts) do
      batches =
        rows
        |> Enum.filter(&(is_binary(&1["batch"]) and &1["batch"] != ""))
        |> Enum.group_by(& &1["batch"])
        |> Enum.map(fn {batch_no, [first | _] = batch_rows} ->
          local =
            Map.get(local_batches, batch_no, %{
              created_at: nil,
              local_id: nil,
              pack_quantity: nil,
              packs_per_shipper: nil,
              expected_shipper_count: nil,
              destination: %{}
            })

          %{
            batch_no: batch_no,
            production_date: parse_api_date(first["production"]),
            expiry_date: parse_api_date(first["expiry"]),
            created_at: local.created_at,
            local_id: local.local_id,
            pack_quantity: local.pack_quantity,
            packs_per_shipper: local.packs_per_shipper,
            expected_shipper_count: local.expected_shipper_count,
            serial_count: batch_serial_count(batch_rows)
          }
          |> Map.merge(local.destination)
        end)
        |> Enum.sort_by(
          &{
            not is_nil(&1.created_at),
            batch_created_sort_value(&1.created_at),
            &1.local_id || 0,
            &1.production_date || ~D[0000-01-01],
            &1.batch_no
          },
          :desc
        )

      {:ok, batches}
    end
  end

  @doc """
  A product's batches as this application recorded them, in the same shape
  as `fetch_product_batches/3`. Used when GS1 cannot list batches.
  """
  def local_product_batches(organization_id, gtin) when is_binary(gtin) do
    serial_counts =
      from s in Serial,
        group_by: s.manufacturer_batch_id,
        select: %{batch_id: s.manufacturer_batch_id, count: count(s.id)}

    Repo.all(
      from b in Batch,
        join: p in assoc(b, :product),
        join: c in subquery(serial_counts),
        on: c.batch_id == b.id,
        where: b.organization_id == ^organization_id and p.gtin == ^gtin and c.count > 0,
        order_by: [desc: b.inserted_at, desc: b.id],
        select: %{
          batch_no: b.batch_no,
          production_date: b.production_date,
          expiry_date: b.expiry_date,
          created_at: b.inserted_at,
          local_id: b.id,
          serial_count: c.count,
          pack_quantity: b.pack_quantity,
          packs_per_shipper: b.packs_per_shipper,
          expected_shipper_count: b.expected_shipper_count,
          to_gln: b.to_gln,
          to_company_name: b.to_company_name,
          to_address: b.to_address,
          to_city: b.to_city,
          to_country: b.to_country,
          to_contact_name: b.to_contact_name,
          to_contact_phone: b.to_contact_phone
        }
    )
  end

  @doc """
  Saves the shipper setup (units per shipper and destination) of a batch GS1
  lists, so it survives a refresh. Creates the local batch record on first use.
  """
  def save_listed_batch_setup(organization_id, product, listed, packs_per_shipper, destination)
      when is_map(destination) do
    attrs =
      Map.merge(destination, %{
        batch_no: listed.batch_no,
        production_date: listed.production_date,
        expiry_date: listed.expiry_date,
        pack_quantity: Map.get(listed, :pack_quantity) || Map.get(listed, :serial_count),
        packs_per_shipper: packs_per_shipper
      })

    result =
      case Repo.get_by(Batch,
             organization_id: organization_id,
             manufacturer_product_id: product.id,
             batch_no: listed.batch_no
           ) do
        nil -> create_batch(organization_id, product.id, attrs)
        batch -> batch |> Batch.changeset(attrs) |> Repo.update()
      end

    RegistryCache.delete({:gs1_product_batches, organization_id, product.gtin})
    result
  end

  # GS1 now sends one row per batch with `serial_count`. Older responses sent
  # one row per serial, so count those when the field is missing.
  defp batch_serial_count(rows) do
    if Enum.any?(rows, &is_integer(&1["serial_count"])) do
      rows |> Enum.map(&(&1["serial_count"] || 0)) |> Enum.sum()
    else
      rows
      |> Enum.map(& &1["serial"])
      |> Enum.filter(&(is_binary(&1) and &1 != ""))
      |> Enum.uniq()
      |> length()
    end
  end

  defp batch_created_sort_value(nil), do: 0
  defp batch_created_sort_value(%DateTime{} = value), do: DateTime.to_unix(value, :microsecond)

  defp batch_created_sort_value(%NaiveDateTime{} = value) do
    value |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:microsecond)
  end

  @doc """
  Every serial GS1 has issued for `gtin` + `batch_no`
  (`POST /get_batch_serials`), sorted by serial.
  """
  def fetch_batch_serials(organization_id, gtin, batch_no, opts \\ [])
      when is_binary(gtin) and is_binary(batch_no) do
    RegistryCache.fetch(
      {:gs1_batch_serials, organization_id, gtin, batch_no},
      fn -> do_fetch_batch_serials(organization_id, gtin, batch_no, opts) end,
      &RegistryCache.default_cacheable?/1,
      ttl_ms: @gs1_read_ttl_ms
    )
  end

  defp do_fetch_batch_serials(organization_id, gtin, batch_no, opts) do
    opts = Keyword.put_new(opts, :api_token, Organizations.gs1_api_key(organization_id))

    with {:ok, results} <- MemberApi.batch_serials(gtin, batch_no, opts) do
      serials =
        for %{"serial" => serial} = row <- results, is_binary(serial) and serial != "" do
          %{serial: serial, payload: row["payload"], human_readable: row["human_readable"]}
        end

      {:ok, serials |> Enum.uniq_by(& &1.serial) |> Enum.sort_by(& &1.serial)}
    end
  end

  @doc """
  Write-through of GS1-issued serials into `manufacturer_serials`.
  Skips the insert when this batch already has at least as many local
  rows as `serials` — packing reads `issued_count` / `packed_count`
  on the batch, not GS1.
  """
  def persist_issued_serials(organization_id, %Product{} = product, %Batch{} = batch, serials)
      when is_list(serials) do
    incoming =
      serials
      |> Enum.map(&serial_code/1)
      |> Enum.count(&(is_binary(&1) and &1 != ""))

    if incoming > 0 and batch.issued_count >= incoming do
      []
    else
      persist_serials(organization_id, product, batch, serials)
    end
  end

  @doc """
  Fetches a batch's serials from GS1 and stores them locally, creating the
  batch record first when it was made in another system. `listed` is the
  batch as `fetch_product_batches/3` returns it, or just `%{batch_no: _}`.
  Returns the serials and the local batch id, or `nil` when the batch could
  not be stored (for example GS1 sent no production or expiry date).
  """
  def sync_batch_serials(organization_id, %Product{} = product, listed, opts \\ []) do
    with {:ok, serials} <-
           fetch_batch_serials(organization_id, product.gtin, listed.batch_no, opts) do
      batch_id =
        case local_batch_for_sync(organization_id, product, listed) do
          {:ok, batch} ->
            persist_issued_serials(organization_id, product, batch, serials)
            mark_synced(batch)
            batch.id

          {:error, reason} ->
            Logger.warning(
              "Could not store GS1 batch #{listed.batch_no} for product #{product.id}: #{inspect(reason)}"
            )

            nil
        end

      {:ok, %{serials: serials, batch_id: batch_id}}
    end
  end

  defp local_batch_for_sync(organization_id, product, listed) do
    case Repo.get_by(Batch,
           organization_id: organization_id,
           manufacturer_product_id: product.id,
           batch_no: listed.batch_no
         ) do
      %Batch{} = batch -> {:ok, batch}
      nil -> import_external_batch(organization_id, product, listed)
    end
  end

  defp import_external_batch(organization_id, product, listed) do
    with {:ok, listed} <- listed_with_dates(organization_id, product, listed) do
      %Batch{
        organization_id: organization_id,
        manufacturer_product_id: product.id,
        source: "external"
      }
      |> Batch.changeset(%{
        batch_no: listed.batch_no,
        production_date: listed.production_date,
        expiry_date: listed.expiry_date
      })
      |> Repo.insert(
        on_conflict: :nothing,
        conflict_target: [:manufacturer_product_id, :batch_no]
      )
      |> case do
        {:ok, %Batch{id: nil}} ->
          {:ok,
           Repo.get_by!(Batch, manufacturer_product_id: product.id, batch_no: listed.batch_no)}

        {:ok, batch} ->
          RegistryCache.delete({:gs1_product_batches, organization_id, product.gtin})
          {:ok, batch}

        error ->
          error
      end
    end
  end

  defp listed_with_dates(
         _organization_id,
         _product,
         %{production_date: %Date{}, expiry_date: %Date{}} = listed
       ),
       do: {:ok, listed}

  defp listed_with_dates(organization_id, product, listed) do
    with {:ok, batches} <- fetch_product_batches(organization_id, product.gtin) do
      case Enum.find(batches, &(&1.batch_no == listed.batch_no)) do
        nil -> {:error, :not_listed}
        found -> {:ok, found}
      end
    end
  end

  defp mark_synced(batch) do
    Repo.update_all(from(b in Batch, where: b.id == ^batch.id),
      set: [synced_at: DateTime.truncate(DateTime.utc_now(), :second)]
    )
  end

  @doc """
  Repair path only: copy GS1 serials locally when `issued_count` is
  still 0. Do not call this on the packer lot list.
  """
  def sync_issued_serials(organization_id, %Product{} = product, %Batch{} = batch) do
    if batch.issued_count > 0 do
      {:ok, []}
    else
      with {:ok, serials} <- fetch_batch_serials(organization_id, product.gtin, batch.batch_no) do
        persist_serials(organization_id, product, batch, serials)
        {:ok, serials}
      end
    end
  end

  @doc """
  One page of `gtin` + `batch_no` serials from GS1, ordered by serial, shaped
  like `ThamaniDawaWeb.DistributorPagination.page/3`. Options: `:page`,
  `:per_page`, `:search` (serials containing it) and `:exclude` (serials to
  leave out before paging).
  """
  def fetch_batch_serial_page(organization_id, gtin, batch_no, paging, opts \\ [])
      when is_binary(gtin) and is_binary(batch_no) and is_list(paging) do
    opts = Keyword.put_new(opts, :api_token, Organizations.gs1_api_key(organization_id))
    page = Keyword.get(paging, :page, 1)
    per_page = Keyword.get(paging, :per_page, 50)

    query =
      %{
        "page" => page,
        "per_page" => per_page,
        "search" => Keyword.get(paging, :search),
        "exclude_serials" => Keyword.get(paging, :exclude)
      }
      |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
      |> Map.new()

    with {:ok, result} <- MemberApi.batch_serial_page(gtin, batch_no, query, opts) do
      entries =
        for %{"serial" => serial} = row <- result.results, is_binary(serial) and serial != "" do
          %{serial: serial, payload: row["payload"], human_readable: row["human_readable"]}
        end

      {:ok,
       %{
         entries: entries,
         page_number: result.page,
         page_size: per_page,
         total_entries: result.total,
         total_pages: result.total_pages
       }}
    end
  end

  @doc """
  A batch's primary serials that GS1 reports as not yet packed into a
  shipper (`POST /list_unpacked_serials`) — the candidates for
  `pack_serials_into_shipper/5`. Sorted by serial.
  """
  def fetch_unpacked_serials(organization_id, gtin, batch_no, opts \\ [])
      when is_binary(gtin) and is_binary(batch_no) do
    opts = Keyword.put_new(opts, :api_token, Organizations.gs1_api_key(organization_id))

    with {:ok, rows} <- MemberApi.unpacked_serials(gtin, batch_no, opts) do
      claimed =
        if Keyword.get(opts, :exclude_draft_claims, true) do
          MapSet.new(claimed_pack_serials(organization_id, gtin, batch_no))
        else
          MapSet.new()
        end

      serials =
        rows
        |> Enum.filter(
          &(&1["batch"] == batch_no and is_binary(&1["serial"]) and &1["serial"] != "")
        )
        |> Enum.map(& &1["serial"])
        |> Enum.uniq()
        |> Enum.reject(&MapSet.member?(claimed, &1))
        |> Enum.sort()

      {:ok, serials}
    end
  end

  # While "pack in groups" runs on a batch, only that run may mint its
  # shippers: two GS1 requests racing for the same serials would repack them.
  defp bulk_pack_blocks?(organization_id, %Batch{id: batch_id}, opts) do
    is_nil(Keyword.get(opts, :bulk_pack_run_id)) and
      ThamaniDawa.Manufacturing.BulkPack.running?(organization_id, batch_id)
  end

  defp bulk_pack_blocks?(_organization_id, _batch, _opts), do: false

  defp claimed_by_other_box?(organization_id, product_id, serials, pack_box_id) do
    query =
      from s in PackBoxScan,
        join: b in PackBox,
        on: b.id == s.box_id,
        where:
          s.organization_id == ^organization_id and s.manufacturer_product_id == ^product_id and
            s.serial in ^serials and b.status == "draft"

    query =
      if pack_box_id, do: where(query, [s], s.box_id != ^pack_box_id), else: query

    Repo.exists?(query)
  end

  defp claimed_pack_serials(organization_id, gtin, batch_no) do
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

  defp batch_completed?(%Batch{manufacturing_completed_at: completed_at}),
    do: not is_nil(completed_at)

  defp batch_completed?(%{manufacturing_completed_at: completed_at}),
    do: not is_nil(completed_at)

  defp batch_completed?(_batch), do: false

  defp local_batch_completed?(organization_id, _product_id, %Batch{} = batch) do
    batch_completed?(batch) or
      Repo.exists?(
        from b in Batch,
          where:
            b.id == ^batch.id and b.organization_id == ^organization_id and
              not is_nil(b.manufacturing_completed_at)
      )
  end

  defp local_batch_completed?(organization_id, product_id, batch) do
    case batch_no_value(batch) do
      nil ->
        false

      batch_no ->
        Repo.exists?(
          from b in Batch,
            where:
              b.organization_id == ^organization_id and
                b.manufacturer_product_id == ^product_id and b.batch_no == ^batch_no and
                not is_nil(b.manufacturing_completed_at)
        )
    end
  end

  defp batch_no_value(%{batch_no: batch_no}), do: batch_no
  defp batch_no_value(%{"batch_no" => batch_no}), do: batch_no
  defp batch_no_value(%{"batch" => batch_no}), do: batch_no
  defp batch_no_value(_batch), do: nil

  defp unavailable_serials?(organization_id, serials) do
    values = Enum.map(serials, &serial_value/1)

    Repo.exists?(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.serial in ^values and
            s.status != "available"
    )
  end

  defp serial_value(%{serial: serial}), do: serial
  defp serial_value(%{"serial" => serial}), do: serial
  defp serial_value(serial), do: serial

  @doc """
  Aggregation-later: packs already-issued, unpacked primary `serials` of one
  batch into a new shipper SSCC minted by GS1 (`POST /create_shipper_sscc`),
  then records the shipper locally and enqueues the EPCIS packing event.

  `batch` is a GS1 batch map (`fetch_product_batches/2`). `attrs` carries
  `"from_gln"` (one of the organization's GLNs), `"to_gln"`, and an optional
  `"order_number"`. `opts[:site_gln]` is the EPCIS business location.
  """
  def pack_serials_into_shipper(organization_id, product, batch, serials, attrs, opts \\ [])

  def pack_serials_into_shipper(_organization_id, _product, _batch, [], _attrs, _opts),
    do: {:error, {:invalid, "Select at least one serial to pack."}}

  def pack_serials_into_shipper(
        organization_id,
        %Product{} = product,
        batch,
        serials,
        attrs,
        opts
      )
      when is_list(serials) do
    serials = Enum.uniq(serials)
    from_gln = attrs |> Map.get("from_gln", "") |> String.trim()
    to_gln = attrs |> Map.get("to_gln", "") |> String.trim()
    order_number = attrs |> Map.get("order_number", "") |> String.trim()
    destination_problem = pack_destination_problem(to_gln, attrs)

    cond do
      local_batch_completed?(organization_id, product.id, batch) ->
        {:error, :batch_completed}

      bulk_pack_blocks?(organization_id, batch, opts) ->
        {:error, :bulk_pack_running}

      unavailable_serials?(organization_id, serials) ->
        {:error, :serial_not_available}

      claimed_by_other_box?(organization_id, product.id, serials, Keyword.get(opts, :pack_box_id)) ->
        {:error, :serial_claimed}

      not Regex.match?(~r/^\d{13}$/, from_gln) ->
        {:error, {:invalid, "Choose the facility the shipper leaves from."}}

      is_binary(destination_problem) ->
        {:error, {:invalid, destination_problem}}

      true ->
        params =
          %{
            "barcode" => product.gtin,
            "material_description" => shipper_material_description(product),
            "serials" => serials,
            "from" => %{"gln" => from_gln},
            "to" => Destination.gs1_to(Map.put(attrs, "to_gln", to_gln))
          }
          |> then(
            &if(order_number == "", do: &1, else: Map.put(&1, "order_number", order_number))
          )

        party_fields = packed_party_fields(attrs, from_gln, to_gln, order_number)

        create_and_record_shipper(
          organization_id,
          product,
          batch,
          serials,
          params,
          party_fields,
          opts
        )
    end
  end

  defp create_and_record_shipper(
         organization_id,
         product,
         batch,
         serials,
         params,
         party_fields,
         opts
       ) do
    request_and_record_shipper(
      organization_id,
      product,
      batch,
      serials,
      params,
      party_fields,
      opts
    )
  end

  defp request_and_record_shipper(
         organization_id,
         product,
         batch,
         serials,
         params,
         party_fields,
         opts
       ) do
    case MemberApi.create_shipper_sscc(
           params,
           api_token: Organizations.gs1_api_key(organization_id),
           token_site: %{site_role: "manufacturer"}
         ) do
      {:ok, code} ->
        Organizations.invalidate_serialisation_balance(organization_id)
        record_shipper(organization_id, product, batch, serials, code, party_fields, opts)

      {:error, _reason} = error ->
        error
    end
  end

  defp record_shipper(organization_id, product, batch, serials, code, party_fields, opts) do
    result =
      record_packed_shipper(
        organization_id,
        product,
        batch,
        serials,
        code,
        party_fields,
        opts
      )

    case result do
      {:error, {:error, reason}} -> {:error, reason}
      other -> other
    end
  end

  # From/To details printed on the shipper label. Company and address come
  # from the caller (the chosen facility and GS1 directory result); blanks
  # are stored as nil.
  defp packed_party_fields(attrs, from_gln, to_gln, order_number) do
    blank = fn key ->
      case attrs |> Map.get(key, "") |> to_string() |> String.trim() do
        "" -> nil
        value -> value
      end
    end

    %{
      from_gln: from_gln,
      from_company_name: blank.("from_company_name"),
      from_address: blank.("from_address"),
      to_gln: if(to_gln == "", do: nil, else: to_gln),
      to_company_name: blank.("to_company_name"),
      to_address: blank.("to_address"),
      to_city: blank.("to_city"),
      to_country: if(to_gln == "", do: blank.("to_country") || "KE"),
      to_contact_name: blank.("to_contact_name"),
      to_contact_phone: blank.("to_contact_phone"),
      order_number: if(order_number == "", do: nil, else: order_number)
    }
  end

  defp pack_destination_problem(to_gln, _attrs) do
    cond do
      to_gln == "" ->
        "Enter the destination GLN. A shipper cannot be created for an address-only destination."

      not Regex.match?(~r/^\d{13}$/, to_gln) ->
        "Enter the 13-digit GLN the shipper is going to."

      true ->
        nil
    end
  end

  defp record_packed_shipper(
         organization_id,
         product,
         batch,
         serials,
         code,
         party_fields,
         opts
       ) do
    Repo.transaction(fn ->
      if local_batch_completed?(organization_id, product.id, batch),
        do: Repo.rollback(:batch_completed)

      if unavailable_serials?(organization_id, serials),
        do: Repo.rollback(:serial_not_available)

      now = DateTime.utc_now() |> DateTime.truncate(:second)

      shipper_sscc =
        %ShipperSscc{organization_id: organization_id}
        |> ShipperSscc.changeset(%{
          "code" => code,
          "gtin" => product.gtin,
          "batch" => batch.batch_no,
          "production_date" => batch.production_date,
          "expiry_date" => batch.expiry_date,
          "count_of_trade_items" => length(serials),
          "packed_serials" => serials,
          "status" => "completed",
          "verified_at" => now,
          "completed_at" => now
        })
        |> Ecto.Changeset.change(
          Map.merge(party_fields, %{
            status: "completed",
            completed_at: DateTime.utc_now() |> DateTime.truncate(:second)
          })
        )
        |> Repo.insert!()

      # Mirror onto local rows when this app also holds the batch/serials.
      case Repo.get_by(Batch,
             organization_id: organization_id,
             manufacturer_product_id: product.id,
             batch_no: batch.batch_no
           ) do
        %Batch{} = local_batch ->
          %SsccBatch{}
          |> SsccBatch.changeset(%{
            manufacturer_shipper_sscc_id: shipper_sscc.id,
            manufacturer_batch_id: local_batch.id
          })
          |> Repo.insert!(on_conflict: :nothing)

          {packed, _} =
            from(s in Serial,
              where:
                s.organization_id == ^organization_id and
                  s.manufacturer_batch_id == ^local_batch.id and s.serial in ^serials and
                  s.status == "available" and is_nil(s.manufacturer_shipper_sscc_id)
            )
            |> Repo.update_all(set: [manufacturer_shipper_sscc_id: shipper_sscc.id])

          imported = import_packed_serials(local_batch, shipper_sscc, serials)

          bump_packed_count(local_batch.id, packed + imported)

        nil ->
          :ok
      end

      pack_result =
        Epcis.record_manufacturer_serial_pack(
          organization_id,
          product,
          shipper_sscc,
          Enum.map(serials, &%{serial: &1}),
          opts[:site_gln]
        )

      ensure_epcis_recorded!(pack_result)

      shipper_sscc
    end)
  end

  @doc """
  Batches whose serials came from the GS1 service rather than a local
  generation run: copy the GS1 serials locally and attach the serials already
  sealed into shippers, so the batch page can count, list and write them off.
  """
  def adopt_external_serials(organization_id, %Product{} = product, %Batch{} = batch) do
    if latest_operation(organization_id, batch.id) do
      :ok
    else
      _ = sync_issued_serials(organization_id, product, batch)

      shippers =
        Repo.all(
          from s in ShipperSscc,
            where:
              s.organization_id == ^organization_id and s.gtin == ^product.gtin and
                s.batch == ^batch.batch_no and s.packed_serials != ^[]
        )

      Enum.each(shippers, fn shipper ->
        Repo.transaction(fn ->
          {linked, _} =
            from(s in Serial,
              where:
                s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch.id and
                  s.serial in ^shipper.packed_serials and s.status == "available" and
                  is_nil(s.manufacturer_shipper_sscc_id)
            )
            |> Repo.update_all(set: [manufacturer_shipper_sscc_id: shipper.id])

          imported = import_packed_serials(batch, shipper, shipper.packed_serials)
          bump_packed_count(batch.id, linked + imported)
        end)
      end)

      :ok
    end
  end

  defp import_packed_serials(%Batch{} = batch, shipper_sscc, serials) do
    known =
      from(s in Serial,
        where:
          s.manufacturer_product_id == ^batch.manufacturer_product_id and s.serial in ^serials,
        select: s.serial
      )
      |> Repo.all()
      |> MapSet.new()

    now = DateTime.utc_now() |> DateTime.truncate(:second)

    rows =
      for serial <- Enum.uniq(serials), not MapSet.member?(known, serial) do
        %{
          serial: serial,
          status: "available",
          organization_id: batch.organization_id,
          manufacturer_product_id: batch.manufacturer_product_id,
          manufacturer_batch_id: batch.id,
          manufacturer_shipper_sscc_id: shipper_sscc.id,
          inserted_at: now,
          updated_at: now
        }
      end

    {count, _} =
      Repo.insert_all(Serial, rows,
        on_conflict: :nothing,
        conflict_target: [:manufacturer_product_id, :serial]
      )

    bump_issued_count(batch.id, count)
    count
  end

  defp sscc_content_serials(%{} = product) do
    gtin = product["gtin"]
    name = product["name"]

    Enum.flat_map(List.wrap(product["batches"]), fn batch ->
      production_date = parse_api_date(batch["production_date"])
      expiry_date = parse_api_date(batch["expiry_date"])

      for %{"serial" => serial} <- List.wrap(batch["serials"]),
          is_binary(serial) and serial != "" do
        %{
          serial: serial,
          gtin: gtin,
          product_name: name,
          batch: batch["batch"],
          production_date: production_date,
          expiry_date: expiry_date
        }
      end
    end)
  end

  defp sscc_content_serials(_product), do: []

  # GS1 dates arrive as ISO strings ("2026-01-15", optionally with a time)
  # or as the GS1 AI form ("260115").
  defp parse_api_date(<<yy::binary-size(2), mm::binary-size(2), dd::binary-size(2)>>) do
    case Date.from_iso8601("20#{yy}-#{mm}-#{dd}") do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_api_date(value) when is_binary(value) do
    case Date.from_iso8601(String.slice(value, 0, 10)) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_api_date(_value), do: nil

  @doc "Lists the serials generated for a batch."
  def list_serials(organization_id, batch_id) do
    Repo.all(
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id,
        order_by: [asc: s.serial]
    )
  end

  @doc "Counts of a batch's serials by the states shown on the batch page."
  def batch_serial_state_counts(organization_id, batch_id) do
    counts =
      Repo.one(
        from s in Serial,
          where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id,
          select: %{
            "all" => count(s.id),
            "damaged" => filter(count(s.id), s.status == "damaged"),
            "unused" => filter(count(s.id), s.status == "unused"),
            "packed" =>
              filter(
                count(s.id),
                s.status not in ["damaged", "unused"] and
                  not is_nil(s.manufacturer_shipper_sscc_id)
              ),
            "not_packed" =>
              filter(
                count(s.id),
                s.status not in ["damaged", "unused"] and is_nil(s.manufacturer_shipper_sscc_id)
              )
          }
      )

    counts || %{"all" => 0, "damaged" => 0, "unused" => 0, "packed" => 0, "not_packed" => 0}
  end

  @doc """
  One page of a batch's serial rows for the batch screen.

  Options: `:page`, `:page_size`, `:state` (`all`, `not_packed`, `packed`,
  `damaged`, `unused`) and `:search` (serial substring).
  """
  def page_batch_serials(organization_id, batch_id, opts \\ []) do
    page = max(Keyword.get(opts, :page, 1), 1)
    page_size = max(Keyword.get(opts, :page_size, 10), 1)
    state = Keyword.get(opts, :state, "all")
    search = opts |> Keyword.get(:search, "") |> to_string() |> String.trim()

    base =
      Serial
      |> join(:left, [s], shipper in ShipperSscc,
        on: shipper.id == s.manufacturer_shipper_sscc_id
      )
      |> where(
        [s],
        s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id
      )
      |> where([s], ^serial_state_filter(state))

    base =
      if search == "" do
        base
      else
        where(base, [s], ilike(s.serial, ^"%#{search}%"))
      end

    total_entries = Repo.aggregate(base, :count)
    {page, total_pages} = page_bounds(total_entries, page, page_size)

    entries =
      base
      |> order_by([s], asc: s.serial)
      |> limit(^page_size)
      |> offset(^((page - 1) * page_size))
      |> select([s, shipper], %{
        id: s.id,
        serial: s.serial,
        status: s.status,
        shipper_id: s.manufacturer_shipper_sscc_id,
        shipper_code: shipper.code
      })
      |> Repo.all()
      |> Enum.map(&batch_serial_row/1)

    %{
      entries: entries,
      page_number: page,
      page_size: page_size,
      total_entries: total_entries,
      total_pages: total_pages
    }
  end

  @doc "Serial codes in this batch that can still be declared damaged or unused."
  def list_declarable_serials(organization_id, batch_id) do
    Serial
    |> where([s], ^declarable_serial_filter(organization_id, batch_id))
    |> order_by([s], asc: s.serial)
    |> select([s], s.serial)
    |> Repo.all()
  end

  @doc """
  Reads a scanned pack code for write-off on `batch`. Returns the serials that
  can be declared and, for the rest, why not.
  """
  def check_declaration_scan(organization_id, %Batch{} = batch, %Product{} = product, raw) do
    with {:ok, values} <- parse_declaration_scan(raw, product: product, batch: batch) do
      rows =
        from(s in Serial,
          left_join: shipper in ShipperSscc,
          on: shipper.id == s.manufacturer_shipper_sscc_id,
          where:
            s.organization_id == ^organization_id and
              s.manufacturer_product_id == ^product.id and s.serial in ^values,
          select: {s.serial, s, shipper.code}
        )
        |> Repo.all()
        |> Map.new(fn {serial, row, code} -> {serial, {row, code}} end)

      claimed = draft_claimed_serials(organization_id, product.id, values)

      {ok, issues} =
        Enum.reduce(values, {[], []}, fn value, {ok, issues} ->
          case scan_declaration_issue(Map.get(rows, value), batch, value in claimed) do
            nil -> {[value | ok], issues}
            reason -> {ok, [%{serial: value, reason: reason} | issues]}
          end
        end)

      {:ok, Enum.reverse(ok), Enum.reverse(issues)}
    end
  end

  defp scan_declaration_issue(nil, _batch, _claimed?), do: :unknown

  defp scan_declaration_issue({serial, shipper_code}, batch, claimed?) do
    cond do
      serial.manufacturer_batch_id != batch.id -> :other_batch
      serial.status != "available" -> {:already_declared, serial.status}
      not is_nil(serial.manufacturer_shipper_sscc_id) -> {:in_shipper, shipper_code}
      claimed? -> :being_packed
      true -> nil
    end
  end

  defp draft_claimed_serials(organization_id, product_id, values) do
    Repo.all(
      from s in PackBoxScan,
        join: b in PackBox,
        on: b.id == s.box_id,
        where:
          s.organization_id == ^organization_id and s.manufacturer_product_id == ^product_id and
            s.serial in ^values and b.status == "draft",
        select: s.serial
    )
  end

  @doc "The given serial codes that are still unpacked and undeclared."
  def declarable_among(_organization_id, _batch_id, serials) when serials == [], do: []

  def declarable_among(organization_id, batch_id, serials) do
    Serial
    |> where([s], ^declarable_serial_filter(organization_id, batch_id))
    |> where([s], s.serial in ^serials)
    |> select([s], s.serial)
    |> Repo.all()
  end

  @doc "One serial row for the batch preview, or nil."
  def get_batch_serial_row(organization_id, batch_id, serial_id) do
    Serial
    |> join(:left, [s], shipper in ShipperSscc, on: shipper.id == s.manufacturer_shipper_sscc_id)
    |> where(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id and
        s.id == ^serial_id
    )
    |> select([s, shipper], %{
      id: s.id,
      serial: s.serial,
      status: s.status,
      shipper_id: s.manufacturer_shipper_sscc_id,
      shipper_code: shipper.code
    })
    |> Repo.one()
    |> case do
      nil -> nil
      row -> batch_serial_row(row)
    end
  end

  @doc "How many serials in a batch are still packable, and how many are already in a shipper."
  def batch_packing_counts(organization_id, batch_id) do
    Repo.one(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id and
            s.status not in ["damaged", "unused"],
        select: %{
          total: count(s.id),
          unpacked: filter(count(s.id), is_nil(s.manufacturer_shipper_sscc_id)),
          packed: filter(count(s.id), not is_nil(s.manufacturer_shipper_sscc_id))
        }
    ) || %{total: 0, unpacked: 0, packed: 0}
  end

  @doc "One page of unpacked serials for the create-shippers screen, in serial order."
  def page_unpacked_serials(organization_id, batch_id, page, page_size, exclude \\ []) do
    page = max(page, 1)
    page_size = max(page_size, 1)

    base =
      from(s in Serial, where: ^declarable_serial_filter(organization_id, batch_id))
      |> exclude_serials(exclude)

    total_entries = Repo.aggregate(base, :count)
    {page, total_pages} = page_bounds(total_entries, page, page_size)

    entries =
      base
      |> order_by([s], asc: s.serial)
      |> limit(^page_size)
      |> offset(^((page - 1) * page_size))
      |> select([s], %{id: s.id, serial: s.serial})
      |> Repo.all()

    %{
      entries: entries,
      page_number: page,
      page_size: page_size,
      total_entries: total_entries,
      total_pages: total_pages
    }
  end

  @doc "The next unpacked serial codes, in serial order, up to `limit`."
  def next_unpacked_serials(organization_id, batch_id, limit, exclude \\ [])

  def next_unpacked_serials(organization_id, batch_id, limit, exclude)
      when is_integer(limit) and limit > 0 do
    Serial
    |> where([s], ^declarable_serial_filter(organization_id, batch_id))
    |> exclude_serials(exclude)
    |> order_by([s], asc: s.serial)
    |> limit(^limit)
    |> select([s], s.serial)
    |> Repo.all()
  end

  def next_unpacked_serials(_organization_id, _batch_id, _limit, _exclude), do: []

  @doc "How many serials `next_unpacked_serials/4` could still return, ignoring `exclude`."
  def count_unpacked_serials(organization_id, batch_id, exclude \\ []) do
    Serial
    |> where([s], ^declarable_serial_filter(organization_id, batch_id))
    |> exclude_serials(exclude)
    |> Repo.aggregate(:count)
  end

  defp exclude_serials(query, []), do: query
  defp exclude_serials(query, serials), do: where(query, [s], s.serial not in ^serials)

  @doc "Selected serial codes for a batch, returned in serial order."
  def ordered_batch_serials(_organization_id, _batch_id, []), do: []

  def ordered_batch_serials(organization_id, batch_id, serials) do
    Serial
    |> where(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id and
        s.serial in ^serials
    )
    |> order_by([s], asc: s.serial)
    |> select([s], s.serial)
    |> Repo.all()
  end

  defp page_bounds(total_entries, page, page_size) do
    total_pages = max(div(total_entries + page_size - 1, page_size), 1)
    {min(max(page, 1), total_pages), total_pages}
  end

  defp declarable_serial_filter(organization_id, batch_id) do
    dynamic(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id and
        s.status not in ["damaged", "unused"] and is_nil(s.manufacturer_shipper_sscc_id)
    )
  end

  defp serial_state_filter("damaged"), do: dynamic([s], s.status == "damaged")
  defp serial_state_filter("unused"), do: dynamic([s], s.status == "unused")

  defp serial_state_filter("packed") do
    dynamic(
      [s],
      s.status not in ["damaged", "unused"] and not is_nil(s.manufacturer_shipper_sscc_id)
    )
  end

  defp serial_state_filter("not_packed") do
    dynamic(
      [s],
      s.status not in ["damaged", "unused"] and is_nil(s.manufacturer_shipper_sscc_id)
    )
  end

  defp serial_state_filter(_state), do: dynamic(true)

  defp batch_serial_row(row) do
    state =
      cond do
        row.status == "damaged" -> "damaged"
        row.status == "unused" -> "unused"
        row.shipper_id -> "packed"
        true -> "not_packed"
      end

    Map.put(row, :state, state)
  end

  @doc "Streams export rows for batch serials with optional shipper context."
  def export_serial_rows(organization_id, batch_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 1000)
    offset = Keyword.get(opts, :offset, 0)

    Repo.all(
      from s in Serial,
        left_join: sscc in ShipperSscc,
        on: sscc.id == s.manufacturer_shipper_sscc_id,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id,
        order_by: [asc: s.serial, asc: s.id],
        limit: ^limit,
        offset: ^offset,
        select: %{
          serial: s.serial,
          status: s.status,
          sscc: sscc.code,
          shipper_index: sscc.shipper_index
        }
    )
  end

  @doc "True when this batch already has serial rows stored locally."
  def issued_serials?(organization_id, batch_id) do
    Repo.exists?(
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id
    )
  end

  @doc """
  Header counts for a batch, taken from its serial rows.

  `issued_count` and `packed_count` are a cache and are not used here: a
  counter can stay put after rows are added, removed, packed, or unpacked.
  """
  def batch_serial_stats(organization_id, batch_id) do
    organization_id
    |> base_batch_serial_stats(batch_id)
    |> Map.put(:written_off, written_off_serial_count(organization_id, batch_id))
  end

  defp written_off_serial_count(organization_id, batch_id) do
    Repo.one(
      from s in Serial,
        where:
          s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id and
            is_nil(s.manufacturer_shipper_sscc_id) and s.status in ["damaged", "unused"],
        select: count(s.id)
    )
  end

  defp base_batch_serial_stats(organization_id, batch_id) do
    Repo.one(
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id,
        select: %{
          total: count(s.id),
          packed: filter(count(s.id), not is_nil(s.manufacturer_shipper_sscc_id))
        }
    ) || %{total: 0, packed: 0}
  end

  @doc """
  Issued and packed row counts for the given batches.

  Packed means the serial is linked to a shipper. One grouped query, so a
  stale `issued_count` or `packed_count` cannot change the result. Batches
  with no serial rows are absent from the map.
  """
  def serial_progress_counts(_organization_id, []), do: %{}

  def serial_progress_counts(organization_id, batch_ids) do
    Serial
    |> where(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_batch_id in ^batch_ids
    )
    |> group_by([s], s.manufacturer_batch_id)
    |> select([s], {
      s.manufacturer_batch_id,
      %{
        issued: count(s.id),
        packed: filter(count(s.id), not is_nil(s.manufacturer_shipper_sscc_id))
      }
    })
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  One page of a batch's local serials, oldest serial first, with the
  shipper for each row on the page. Options: `:page`, `:per_page`,
  `:search` (serials containing it) and `:state` (`"packed"` or `"unpacked"`).
  """
  def page_issued_serials(organization_id, batch_id, opts \\ []) do
    per_page = Keyword.get(opts, :per_page, 50)
    requested = max(Keyword.get(opts, :page, 1), 1)

    filtered =
      from(s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id
      )
      |> filter_issued_search(Keyword.get(opts, :search, ""))
      |> filter_issued_state(Keyword.get(opts, :state, ""))

    total = Repo.aggregate(filtered, :count)
    pages = if(total == 0, do: 1, else: div(total + per_page - 1, per_page))
    page = min(requested, pages)

    entries =
      filtered
      |> join(:left, [s], sscc in ShipperSscc, on: sscc.id == s.manufacturer_shipper_sscc_id)
      |> order_by([s, _sscc], asc: s.serial, asc: s.id)
      |> limit(^per_page)
      |> offset(^((page - 1) * per_page))
      |> select([s, sscc], %{
        serial: s.serial,
        shipper_id: sscc.id,
        shipper_code: sscc.code,
        shipper_status: sscc.status
      })
      |> Repo.all()
      |> Enum.map(&issued_serial_entry/1)

    %{
      entries: entries,
      page_number: page,
      page_size: per_page,
      total_entries: total,
      total_pages: pages
    }
  end

  @doc "The first serial code in a batch, for the label sample."
  def first_issued_serial(organization_id, batch_id) do
    Repo.one(
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id,
        order_by: [asc: s.serial, asc: s.id],
        limit: 1,
        select: %{serial: s.serial}
    )
  end

  @doc "Every serial code in a batch, in serial order. For print, not for the table."
  def list_issued_serial_codes(organization_id, batch_id) do
    Repo.all(
      from s in Serial,
        where: s.organization_id == ^organization_id and s.manufacturer_batch_id == ^batch_id,
        order_by: [asc: s.serial, asc: s.id],
        select: %{serial: s.serial}
    )
  end

  defp filter_issued_search(query, term) when is_binary(term) do
    term = String.trim(term)

    if term == "" do
      query
    else
      like = "%#{escape_like(term)}%"
      where(query, [s], fragment("? ILIKE ? ESCAPE '\\'", s.serial, ^like))
    end
  end

  defp filter_issued_search(query, _), do: query

  defp escape_like(term) do
    term
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  defp filter_issued_state(query, "packed"),
    do: where(query, [s], not is_nil(s.manufacturer_shipper_sscc_id))

  defp filter_issued_state(query, "unpacked"),
    do: where(query, [s], is_nil(s.manufacturer_shipper_sscc_id))

  defp filter_issued_state(query, _), do: query

  defp issued_serial_entry(%{shipper_id: nil, serial: serial}),
    do: %{serial: serial, shipper: nil}

  defp issued_serial_entry(%{serial: serial, shipper_id: id} = row),
    do: %{serial: serial, shipper: %{id: id, code: row.shipper_code, status: row.shipper_status}}

  def generate_primary_serials(
        organization_id,
        %Product{} = product,
        batch_attrs,
        quantity,
        site_gln
      )
      when is_integer(quantity) and quantity > 0 and is_binary(site_gln) do
    params = %{
      "barcode" => product.gtin,
      "batch" => batch_attrs["batch_no"],
      "production" => batch_attrs["production_date"],
      "expiry" => batch_attrs["expiry_date"],
      "trade_item_qty" => quantity,
      "create_shippers" => false
    }

    api_token = Organizations.gs1_api_key(organization_id)

    with {:ok, result} <-
           MemberApi.create_serials(params,
             api_token: api_token,
             token_site: %{site_role: "manufacturer"}
           ) do
      Organizations.invalidate_serialisation_balance(organization_id)

      Repo.transaction(fn ->
        persist_primary_serials(organization_id, product, batch_attrs, result)
      end)
    end
  end

  def generate_primary_serials(_organization_id, _product, _batch_attrs, _quantity, _site_gln),
    do: {:error, :invalid_quantity}

  defp persist_primary_serials(organization_id, product, batch_attrs, result) do
    case find_or_create_batch(organization_id, product.id, batch_attrs) do
      {:ok, batch} ->
        serials = persist_serials(organization_id, product, batch, result)

        %{batch: batch, serials: serials, result: result}

      {:error, reason} ->
        Repo.rollback(reason)
    end
  end

  defp blank_default(value, default) when value in [nil, ""], do: default
  defp blank_default(value, _default), do: value

  defp present_value(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      value -> value
    end
  end

  defp present_value(_value), do: nil

  defp stringify_keys(attrs) do
    Map.new(attrs, fn
      {key, value} when is_binary(key) -> {key, value}
      {key, value} -> {Atom.to_string(key), value}
    end)
  end

  defp override_value(attrs, key, fallback) do
    case Map.get(attrs, key) do
      value when is_binary(value) ->
        trimmed = String.trim(value)
        if trimmed == "", do: fallback, else: trimmed

      _other ->
        fallback
    end
  end

  defp create_order_pallet(organization_id, parties) do
    %Pallet{organization_id: organization_id}
    |> Pallet.changeset(parties)
    |> Repo.insert()
  end

  @doc """
  Builds the local pallet attributes and GS1 pallet payload from shippers.
  The destination comes from the first shipper and the PO from `attrs` or the
  shared suggestion; the PO is optional and stored as nil when blank.
  """
  def pallet_context(organization_id, [first | _] = shippers, attrs \\ %{})
      when is_integer(organization_id) do
    attrs = stringify_keys(attrs)
    order_number = present_value(override_value(attrs, "order_number", suggested_po(shippers)))

    cond do
      not Destination.present?(first) ->
        {:error, :missing_destination}

      shippers |> Enum.map(&Destination.key/1) |> Enum.uniq() |> length() > 1 ->
        {:error, :different_destination}

      mixed_origins?(shippers) ->
        {:error, :different_origin}

      true ->
        with {:ok, batch_info, description} <- pallet_batch_info(organization_id, shippers) do
          build_pallet_context(first, shippers, order_number, batch_info, description)
        end
    end
  end

  defp mixed_origins?(shippers) do
    shippers |> Enum.map(&blank_gln(&1.from_gln)) |> Enum.uniq() |> length() > 1
  end

  defp build_pallet_context(first, shippers, order_number, batch_info, description) do
    {resolved_company, resolved_address} =
      if blank_default(first.to_gln, "") == "",
        do: {nil, nil},
        else: destination_details(first.to_gln)

    to_company_name =
      present_value(first.to_company_name) || present_value(resolved_company)

    to_address = present_value(first.to_address) || present_value(resolved_address)

    units = Enum.sum(Enum.map(shippers, &(&1.count_of_trade_items || 0)))
    units = if units > 0, do: units, else: length(shippers)

    parties = %{
      "from_gln" => first.from_gln,
      "from_company_name" => first.from_company_name,
      "from_address" => first.from_address,
      "to_gln" => first.to_gln,
      "to_company_name" => to_company_name,
      "to_address" => to_address,
      "to_city" => first.to_city,
      "to_country" => first.to_country,
      "to_contact_name" => first.to_contact_name,
      "to_contact_phone" => first.to_contact_phone,
      "order_number" => order_number
    }

    params = %{
      "batch_info" => batch_info,
      "address" => %{
        "from_address" => blank_default(first.from_address, first.from_gln),
        "to_address" => to_address
      },
      "count_of_trade_items" => Integer.to_string(units),
      "material_description" => description,
      "order_number" => order_number,
      "facility_gln" => first.from_gln
    }

    {:ok, parties, params}
  end

  @doc "Returns the shared non-blank PO when every shipper has the same one."
  def suggested_po(shippers) when is_list(shippers) do
    case shippers |> Enum.map(&present_value(&1.order_number)) |> Enum.uniq() do
      [value] when not is_nil(value) -> value
      _ -> nil
    end
  end

  defp destination_details(gln) do
    case GlnLookup.resolve_party(gln) do
      {:ok, party} -> {party.company, party.address}
      _ -> {nil, nil}
    end
  end

  defp pallet_batch_info(organization_id, shippers) do
    entries =
      shippers
      |> Repo.preload(
        batches:
          from(b in Batch,
            where: b.organization_id == ^organization_id,
            preload: :product
          )
      )
      |> Enum.flat_map(fn shipper ->
        if shipper.batches == [] do
          [batch_info(shipper.gtin, shipper.batch, shipper.production_date, shipper.expiry_date)]
        else
          Enum.map(shipper.batches, fn batch ->
            batch_info(
              (batch.product && batch.product.gtin) || shipper.gtin,
              batch.batch_no,
              batch.production_date,
              batch.expiry_date
            )
          end)
        end
      end)
      |> Enum.reject(&blank_batch_info?/1)
      |> Enum.uniq_by(&{&1["gtin"], &1["batch"], &1["production_date"], &1["expiry_date"]})

    case entries do
      [] ->
        {:error, {:invalid, "GS1 create_sscc requires batch details"}}

      _ ->
        description =
          entries
          |> Enum.map(& &1["gtin"])
          |> Enum.reject(&(&1 in [nil, ""]))
          |> Enum.uniq()
          |> Enum.join(", ")

        {:ok, entries, blank_default(description, "Pallet of finished goods")}
    end
  end

  defp batch_info(gtin, batch, production_date, expiry_date) do
    %{
      "gtin" => gtin,
      "batch" => batch,
      "production_date" => date_param(production_date),
      "expiry_date" => date_param(expiry_date)
    }
  end

  defp date_param(%Date{} = date), do: Date.to_iso8601(date)
  defp date_param(value) when is_binary(value), do: value
  defp date_param(_), do: nil

  defp blank_batch_info?(entry) do
    Enum.any?(["gtin", "batch", "production_date", "expiry_date"], fn key ->
      entry[key] in [nil, ""]
    end)
  end

  defp attach_shippers_to_pallet(organization_id, shippers, pallet) do
    from(s in ShipperSscc,
      where: s.organization_id == ^organization_id and s.id in ^Enum.map(shippers, & &1.id)
    )
    |> Repo.update_all(set: [manufacturer_pallet_id: pallet.id])

    :ok
  end

  @insert_chunk 1_000

  defp persist_serials(organization_id, product, batch, result) do
    now = DateTime.truncate(DateTime.utc_now(), :second)

    entries =
      result
      |> serial_codes()
      |> Enum.map(&serial_code/1)
      |> Enum.filter(&(is_binary(&1) and &1 != ""))
      |> Enum.uniq()
      |> Enum.map(fn serial ->
        %{
          organization_id: organization_id,
          manufacturer_product_id: product.id,
          manufacturer_batch_id: batch.id,
          serial: serial,
          inserted_at: now,
          updated_at: now
        }
      end)

    inserted =
      entries
      |> Enum.chunk_every(@insert_chunk)
      |> Enum.flat_map(fn chunk ->
        {_count, rows} =
          Repo.insert_all(Serial, chunk,
            on_conflict: :nothing,
            conflict_target: [:manufacturer_product_id, :serial],
            returning: true
          )

        rows
      end)

    bump_issued_count(batch.id, length(inserted))
    inserted
  end

  @doc """
  Batches whose serial rows were saved without touching `issued_count`
  still look empty to the packer. Copy the real row counts onto those
  batches. Leaves a non-zero counter alone.
  """
  def reconcile_untracked_serials(organization_id) when is_integer(organization_id) do
    Repo.query!(
      """
      UPDATE manufacturer_batches AS b
      SET
        issued_count = s.issued,
        packed_count = s.packed
      FROM (
        SELECT
          manufacturer_batch_id,
          COUNT(*)::int AS issued,
          COUNT(*) FILTER (WHERE manufacturer_shipper_sscc_id IS NOT NULL)::int AS packed
        FROM manufacturer_serials
        GROUP BY manufacturer_batch_id
      ) AS s
      WHERE b.id = s.manufacturer_batch_id
        AND b.organization_id = $1
        AND b.issued_count = 0
        AND s.issued > 0
      """,
      [organization_id]
    )

    :ok
  end

  defp bump_issued_count(_batch_id, 0), do: :ok

  defp bump_issued_count(batch_id, n) when n > 0 do
    from(b in Batch, where: b.id == ^batch_id)
    |> Repo.update_all(inc: [issued_count: n])

    :ok
  end

  defp bump_packed_count(_batch_id, 0), do: :ok

  defp bump_packed_count(batch_id, n) when n > 0 do
    from(b in Batch, where: b.id == ^batch_id)
    |> Repo.update_all(inc: [packed_count: n])

    :ok
  end

  defp serial_codes(%{"primary_datamatrices" => codes}) when is_list(codes) do
    Enum.map(codes, fn
      %{"serial" => serial} -> serial
      %{serial: serial} -> serial
      serial -> serial
    end)
  end

  defp serial_codes(%{"datamatrices" => codes}) when is_list(codes), do: codes
  defp serial_codes(%{"serials" => codes}) when is_list(codes), do: codes
  defp serial_codes(%{"data" => data}), do: serial_codes(data)
  defp serial_codes(%{"result" => data}) when is_map(data), do: serial_codes(data)
  defp serial_codes(list) when is_list(list), do: list
  defp serial_codes(_result), do: []

  defp serial_code(%{"serial" => serial}) when is_binary(serial), do: serial
  defp serial_code(%{serial: serial}) when is_binary(serial), do: serial
  defp serial_code(serial) when is_binary(serial), do: serial
  defp serial_code(_row), do: nil

  # Pallets

  @doc "Changeset for building or editing a pallet form."
  def change_pallet(pallet \\ %Pallet{}, attrs \\ %{}) do
    Pallet.changeset(pallet, attrs)
  end

  @doc "Fetches a pallet scoped to the organization."
  def get_pallet!(organization_id, id) do
    Pallet
    |> Repo.get_by!(id: id, organization_id: organization_id)
    |> Repo.preload(shipper_ssccs: [batches: :product])
  end

  @doc "Lists an organization's manually assembled pallets and their shippers."
  def list_pallets(organization_id) do
    Repo.all(
      from p in Pallet,
        where: p.organization_id == ^organization_id,
        order_by: [desc: p.inserted_at, desc: p.id],
        preload: [shipper_ssccs: [batches: :product]]
    )
  end

  @doc "Lists pallets built at an origin GLN for one destination GLN, newest first, with their shippers."
  def list_route_pallets(organization_id, from_gln, to_gln)
      when is_binary(from_gln) and is_binary(to_gln) do
    Repo.all(
      from p in Pallet,
        where:
          p.organization_id == ^organization_id and
            fragment("btrim(?)", p.from_gln) == ^String.trim(from_gln) and
            fragment("btrim(?)", p.to_gln) == ^String.trim(to_gln),
        order_by: [desc: p.inserted_at, desc: p.id],
        preload: [shipper_ssccs: [batches: :product]]
    )
  end

  def list_route_pallets(_organization_id, _from_gln, _to_gln), do: []

  @doc "Lists the organization's pallets with the given ids, newest first, with their shippers."
  def list_pallets_by_ids(_organization_id, []), do: []

  def list_pallets_by_ids(organization_id, ids) when is_list(ids) do
    Repo.all(
      from p in Pallet,
        where: p.organization_id == ^organization_id and p.id in ^ids,
        order_by: [desc: p.inserted_at, desc: p.id],
        preload: [:shipper_ssccs]
    )
  end

  @doc "Lists shipper SSCCs that are not grouped under a pallet."
  def list_standalone_shippers(organization_id) do
    Repo.all(
      from s in ShipperSscc,
        where: s.organization_id == ^organization_id and is_nil(s.manufacturer_pallet_id),
        order_by: [desc: s.inserted_at, desc: s.id]
    )
  end

  @doc """
  Lists all batches for the manufacturer inventory view with product details,
  derived reconciliation figures and lifecycle state.
  """
  def list_inventory_batches(organization_id) do
    rows =
      Repo.all(
        from b in Batch,
          join: p in assoc(b, :product),
          where: b.organization_id == ^organization_id,
          order_by: [desc: b.inserted_at, desc: b.id],
          select: %{batch: b, product: p}
      )

    batch_ids = Enum.map(rows, & &1.batch.id)

    open_ids =
      MapSet.new(for %{batch: %Batch{id: id, manufacturing_completed_at: nil}} <- rows, do: id)

    stats = inventory_serial_stats(organization_id, batch_ids)
    sessions = inventory_open_sessions(organization_id, MapSet.to_list(open_ids))
    awaiting = inventory_awaiting_verification(organization_id, MapSet.to_list(open_ids))
    operations = inventory_latest_operations(organization_id, MapSet.to_list(open_ids))
    attention = inventory_attention_ids(organization_id, batch_ids)

    Enum.map(rows, fn %{batch: batch} = row ->
      stat = Map.get(stats, batch.id)
      generated = inventory_generated(stat)
      packed = inventory_packed(stat)
      damaged = if(stat, do: stat.damaged, else: 0)
      unused = if(stat, do: stat.unused, else: 0)

      progress = %{
        generated: generated,
        packed: packed,
        damaged: damaged,
        unused: unused,
        open_sessions: Map.get(sessions, batch.id, 0),
        awaiting_verification: Map.get(awaiting, batch.id, 0)
      }

      row
      |> Map.put(:lifecycle, inventory_lifecycle(batch, Map.get(operations, batch.id), progress))
      |> Map.put(:needs_attention?, MapSet.member?(attention, batch.id))
      |> Map.put(:generated_count, generated)
      |> Map.put(:packed_count, packed)
      |> Map.put(:outstanding_count, inventory_outstanding(progress))
    end)
  end

  def count_shipper_ssccs(organization_id), do: count(ShipperSscc, organization_id)

  def count_pallets(organization_id), do: count(Pallet, organization_id)

  defp inventory_generated(nil), do: 0
  defp inventory_generated(stat), do: stat.generated

  defp inventory_packed(nil), do: 0
  defp inventory_packed(stat), do: stat.packed

  defp inventory_outstanding(progress) do
    max(progress.generated - progress.packed - progress.damaged - progress.unused, 0)
  end

  defp inventory_lifecycle(%Batch{manufacturing_completed_at: at}, _operation, _progress)
       when not is_nil(at),
       do: :completed

  defp inventory_lifecycle(_batch, nil, %{generated: 0}), do: :generating

  defp inventory_lifecycle(_batch, nil, progress), do: inventory_packing_lifecycle(progress)

  defp inventory_lifecycle(_batch, %{serial_allocation_status: status}, _progress)
       when status != "completed",
       do: :generating

  defp inventory_lifecycle(batch, operation, progress) do
    if prepacked_shippers_pending?(batch, operation),
      do: :generating,
      else: inventory_packing_lifecycle(progress)
  end

  defp inventory_packing_lifecycle(progress) do
    outstanding = inventory_outstanding(progress)

    cond do
      outstanding == 0 and progress.open_sessions == 0 and progress.awaiting_verification == 0 ->
        :ready_to_complete

      progress.generated > 0 and progress.packed == 0 and progress.open_sessions == 0 ->
        :ready_to_pack

      true ->
        :packing
    end
  end

  defp inventory_serial_stats(_organization_id, []), do: %{}

  defp inventory_serial_stats(organization_id, batch_ids) do
    Serial
    |> join(:left, [s], shipper in ShipperSscc, on: shipper.id == s.manufacturer_shipper_sscc_id)
    |> where(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_batch_id in ^batch_ids
    )
    |> group_by([s], s.manufacturer_batch_id)
    |> select([s, shipper], {
      s.manufacturer_batch_id,
      %{
        generated: count(s.id),
        packed:
          filter(
            count(s.id),
            not is_nil(s.manufacturer_shipper_sscc_id) and s.status not in ["damaged", "unused"]
          ),
        damaged: filter(count(s.id), s.status == "damaged"),
        unused: filter(count(s.id), s.status == "unused")
      }
    })
    |> Repo.all()
    |> Map.new()
  end

  defp inventory_open_sessions(_organization_id, []), do: %{}

  defp inventory_open_sessions(organization_id, batch_ids) do
    AggregationSession
    |> where(
      [s],
      s.organization_id == ^organization_id and s.manufacturer_batch_id in ^batch_ids and
        s.session_type == "shipper" and s.status not in ["completed", "cancelled"]
    )
    |> group_by([s], s.manufacturer_batch_id)
    |> select([s], {s.manufacturer_batch_id, count(s.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp inventory_awaiting_verification(_organization_id, []), do: %{}

  defp inventory_awaiting_verification(organization_id, batch_ids) do
    ShipperSscc
    |> join(:inner, [s], sb in SsccBatch, on: sb.manufacturer_shipper_sscc_id == s.id)
    |> where(
      [s, sb],
      s.organization_id == ^organization_id and sb.manufacturer_batch_id in ^batch_ids and
        s.status == "awaiting_verification"
    )
    |> group_by([s, sb], sb.manufacturer_batch_id)
    |> select([s, sb], {sb.manufacturer_batch_id, count(s.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp inventory_latest_operations(_organization_id, []), do: %{}

  defp inventory_latest_operations(organization_id, batch_ids) do
    GenerationOperation
    |> where(
      [o],
      o.organization_id == ^organization_id and o.manufacturer_batch_id in ^batch_ids
    )
    |> distinct([o], o.manufacturer_batch_id)
    |> order_by([o], asc: o.manufacturer_batch_id, desc: o.id)
    |> Repo.all()
    |> Map.new(&{&1.manufacturer_batch_id, &1})
  end

  defp inventory_attention_ids(_organization_id, []), do: MapSet.new()

  defp inventory_attention_ids(organization_id, batch_ids) do
    if manufacturer_reporting_paused?(organization_id) do
      MapSet.new(batch_ids)
    else
      MapSet.new(
        attention_generation_ids(organization_id, batch_ids) ++
          attention_reported_ids(organization_id, batch_ids) ++
          attention_linked_ids(organization_id, batch_ids)
      )
    end
  end

  defp attention_generation_ids(organization_id, batch_ids) do
    statuses = ["reconciliation_required", "needs_attention", "failed"]

    GenerationOperation
    |> where(
      [o],
      o.organization_id == ^organization_id and o.manufacturer_batch_id in ^batch_ids and
        (o.status in ^statuses or o.serial_allocation_status in ^statuses or
           o.sscc_allocation_status in ^statuses)
    )
    |> distinct([o], true)
    |> select([o], o.manufacturer_batch_id)
    |> Repo.all()
  end

  defp attention_reported_ids(organization_id, batch_ids) do
    OutboxEvent
    |> where(
      [e],
      e.organization_id == ^organization_id and e.manufacturer_batch_id in ^batch_ids and
        e.status in ["rejected", "dead"]
    )
    |> distinct([e], true)
    |> select([e], e.manufacturer_batch_id)
    |> Repo.all()
  end

  defp attention_linked_ids(organization_id, batch_ids) do
    OutboxEvent
    |> join(:inner, [e], l in "epcis_outbox_event_batches", on: l.outbox_event_id == e.id)
    |> where(
      [e, l],
      e.organization_id == ^organization_id and l.manufacturer_batch_id in ^batch_ids and
        e.status in ["rejected", "dead"]
    )
    |> distinct([e, l], true)
    |> select([e, l], l.manufacturer_batch_id)
    |> Repo.all()
  end

  @doc "Lists all shipper SSCCs for the manufacturer inventory view."
  def list_inventory_shippers(organization_id) do
    Repo.all(
      from s in ShipperSscc,
        left_join: p in Product,
        on: p.organization_id == ^organization_id and p.gtin == s.gtin,
        left_join: pallet in assoc(s, :pallet),
        where: s.organization_id == ^organization_id,
        order_by: [desc: s.inserted_at, desc: s.id],
        select: %{
          shipper: s,
          product_name: p.name,
          product_gtin: coalesce(p.gtin, s.gtin),
          pallet_code: pallet.code
        }
    )
  end

  @doc "Lists pallets with composition summary for the manufacturer inventory view."
  def list_inventory_pallets(organization_id) do
    organization_id
    |> list_pallets()
    |> Enum.map(&inventory_pallet_row/1)
  end

  defp inventory_pallet_row(%Pallet{} = pallet) do
    shippers = pallet.shipper_ssccs || []

    products =
      shippers
      |> Enum.flat_map(fn shipper -> shipper.batches || [] end)
      |> Enum.map(& &1.product)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.id)

    batch_nos =
      shippers
      |> Enum.flat_map(fn shipper -> shipper.batches || [] end)
      |> Enum.map(& &1.batch_no)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()
      |> Enum.sort()

    %{
      pallet: pallet,
      shipper_count: length(shippers),
      product_count: length(products),
      product_names: Enum.map(products, & &1.name),
      batch_nos: batch_nos
    }
  end

  @doc """
  Mints a pallet SSCC through GS1's aggregation API, which links the shippers
  to the pallet on the GS1 side. `params` (PO, destination) is still built and
  validated here so the pallet keeps its parties locally; GS1 only needs the
  shipper SSCCs.
  """
  def mint_pallet_sscc(shippers, _params, api_token) do
    MemberApi.create_pallet_sscc(%{"ssccs" => Enum.map(shippers, & &1.code)},
      api_token: api_token,
      token_site: %{site_role: "manufacturer"}
    )
  end

  @doc """
  Persists a minted pallet, attaches its shippers, and records the EPCIS
  aggregation event. `changes` may set lifecycle fields and
  `business_location_gln`.
  """
  def persist_pallet_from_shippers(organization_id, shippers, parties, code, changes \\ %{}) do
    {business_location_gln, changes} = Map.pop(changes, :business_location_gln, nil)

    Repo.transaction(fn ->
      pallet_attrs =
        parties
        |> stringify_keys()
        |> Map.merge(stringify_keys(changes))
        |> Map.put("code", code)

      with {:ok, pallet} <- create_order_pallet(organization_id, pallet_attrs),
           :ok <- attach_shippers_to_pallet(organization_id, shippers, pallet),
           :ok <-
             record_pallet_pack_epcis(
               organization_id,
               pallet,
               shippers,
               business_location_gln || pallet.from_gln
             ) do
        pallet
      else
        {:error, changeset} -> Repo.rollback(changeset)
        error -> Repo.rollback(error)
      end
    end)
  end

  defp record_pallet_pack_epcis(organization_id, pallet, shippers, business_location_gln) do
    result =
      Epcis.record_manufacturer_pallet_pack(
        organization_id,
        pallet,
        shippers,
        business_location_gln
      )

    ensure_epcis_recorded!(result)
  end

  # Shipper SSCCs

  # A shipper's material description defaults to the product's description,
  # falling back to its name when GS1 has no description for the GTIN.
  defp shipper_material_description(%Product{description: description, name: name}) do
    if is_binary(description) and String.trim(description) != "",
      do: String.trim(description),
      else: name
  end

  @doc "Links an existing organization batch to a manually assembled shipper."
  def add_batch_to_sscc(organization_id, sscc_id, batch_id) do
    with %ShipperSscc{} = sscc <-
           Repo.get_by(ShipperSscc, id: sscc_id, organization_id: organization_id),
         %Batch{} = batch <-
           Repo.get_by(Batch, id: batch_id, organization_id: organization_id) do
      Repo.transaction(fn ->
        %SsccBatch{}
        |> SsccBatch.changeset(%{
          manufacturer_shipper_sscc_id: sscc.id,
          manufacturer_batch_id: batch.id
        })
        |> Repo.insert(on_conflict: :nothing)

        sscc
        |> Ecto.Changeset.change(
          gtin: sscc.gtin || Repo.get!(Product, batch.manufacturer_product_id).gtin,
          count_of_trade_items: count_sscc_serials(sscc.id)
        )
        |> Repo.update!()

        batch
      end)
    else
      nil -> {:error, :not_found}
    end
  end

  @doc "Adds one manually supplied serial to a batch and packs it in the shipper."
  def create_manual_serial(organization_id, batch, sscc, attrs) do
    if manual_serial_allowed?(organization_id, batch) do
      insert_manual_serial(organization_id, batch, sscc, attrs)
    else
      {:error, :batch_completed}
    end
  end

  defp manual_serial_allowed?(organization_id, batch) do
    not (batch_completed?(batch) or
           Repo.exists?(
             from b in Batch,
               where:
                 b.id == ^batch.id and b.organization_id == ^organization_id and
                   not is_nil(b.manufacturing_completed_at)
           ))
  end

  defp insert_manual_serial(organization_id, batch, sscc, attrs) do
    result =
      %Serial{
        organization_id: organization_id,
        manufacturer_product_id: batch.manufacturer_product_id,
        manufacturer_batch_id: batch.id,
        manufacturer_shipper_sscc_id: sscc && sscc.id
      }
      |> Serial.changeset(attrs)
      |> Repo.insert()

    finish_manual_serial(result, batch, sscc)
  end

  defp finish_manual_serial({:ok, serial}, batch, sscc) do
    bump_issued_count(batch.id, 1)

    if sscc do
      bump_packed_count(batch.id, 1)

      sscc
      |> Ecto.Changeset.change(count_of_trade_items: count_sscc_serials(sscc.id))
      |> Repo.update!()
    end

    {:ok, serial}
  end

  defp finish_manual_serial(error, _batch, _sscc), do: error

  defp count_sscc_serials(sscc_id) do
    Repo.aggregate(
      from(s in Serial, where: s.manufacturer_shipper_sscc_id == ^sscc_id),
      :count,
      :id
    )
  end

  @doc """
  Mints a shipper SSCC via the GS1 member API, persists it (optionally
  under `pallet`), links the given `batches`, and enqueues the Pack
  AggregationEvent.
  """
  def create_sscc(organization_id, product, batches, member_params, opts \\ [])
      when is_list(batches) do
    pallet = Keyword.get(opts, :pallet)

    params =
      Map.merge(member_params, %{
        "material_description" => product.name
      })

    api_token = Organizations.gs1_api_key(organization_id)

    with {:ok, code} <-
           MemberApi.create_sscc(params,
             api_token: api_token,
             token_site: %{site_role: "manufacturer"}
           ) do
      Organizations.invalidate_serialisation_balance(organization_id)

      result =
        Repo.transaction(fn ->
          shipper_sscc =
            insert_shipper_sscc(organization_id, pallet, member_params, product, code)

          Enum.each(batches, &link_sscc_batch(shipper_sscc, &1))

          pack_result =
            Epcis.record_manufacturer_pack(organization_id, product, shipper_sscc, batches)

          ensure_epcis_recorded!(pack_result)

          shipper_sscc
        end)

      case result do
        {:ok, shipper_sscc} -> {:ok, shipper_sscc}
        {:error, {:invalid, _changeset} = reason} -> {:error, reason}
        other -> other
      end
    end
  end

  defp insert_shipper_sscc(organization_id, pallet, member_params, product, code) do
    %ShipperSscc{
      organization_id: organization_id,
      manufacturer_pallet_id: pallet && pallet.id
    }
    |> ShipperSscc.changeset(Map.merge(member_params, %{"code" => code, "gtin" => product.gtin}))
    |> Repo.insert()
    |> case do
      {:ok, shipper_sscc} -> shipper_sscc
      {:error, changeset} -> Repo.rollback({:invalid, changeset})
    end
  end

  defp link_sscc_batch(shipper_sscc, batch) do
    %SsccBatch{}
    |> SsccBatch.changeset(%{
      manufacturer_shipper_sscc_id: shipper_sscc.id,
      manufacturer_batch_id: batch.id
    })
    |> Repo.insert()
    |> case do
      {:ok, _link} -> :ok
      {:error, changeset} -> Repo.rollback({:invalid, changeset})
    end
  end

  @doc """
  Per-GTIN pallet-SSCC groups for a product: every shipper SSCC minted for
  this GTIN, with the primary-serial count packed inside it, preloaded with
  its pallet. The product-detail page groups these by pallet into cards —
  "Pallet SSCC code · Batch · GTIN · Produced · Expires · N Shippers · N
  Primary serials" — mirroring `ErpLive.Mo.list_ssccs_with_gtins/3`'s shape,
  scoped by `organization_id` instead of `member_id`.
  """
  def list_sscc_groups(organization_id, product_id, opts \\ []) do
    query =
      from sscc in product_sscc_query(organization_id, product_id),
        order_by: [desc: sscc.inserted_at, desc: sscc.id],
        preload: [:pallet, :batches, :serials]

    query =
      case Keyword.get(opts, :limit) do
        nil -> query
        limit -> limit(query, ^limit)
      end

    query
    |> Repo.all()
    |> Enum.map(fn sscc ->
      serials =
        (sscc.packed_serials ++ Enum.map(sscc.serials, & &1.serial))
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.uniq()

      %{sscc: sscc, serials: serials, serial_count: length(serials)}
    end)
  end

  @doc "How many shipper SSCCs a product has."
  def count_sscc_groups(organization_id, product_id) do
    organization_id
    |> product_sscc_query(product_id)
    |> Repo.aggregate(:count)
  end

  defp product_sscc_query(organization_id, product_id) do
    %Product{gtin: gtin} = get_product!(organization_id, product_id)

    from sscc in ShipperSscc,
      where: sscc.organization_id == ^organization_id and sscc.gtin == ^gtin
  end

  @doc """
  Shipper SSCCs packed from one GTIN + batch, newest first, with a
  `serial => shipper` map covering every primary serial packed into them
  (from the recorded pack list and any mirrored local serial rows).
  """
  def list_batch_shippers(organization_id, gtin, batch_no) do
    shippers =
      Repo.all(
        from s in ShipperSscc,
          where:
            s.organization_id == ^organization_id and s.gtin == ^gtin and
              s.batch == ^batch_no,
          order_by: [desc: s.inserted_at, desc: s.id]
      )

    by_id = Map.new(shippers, &{&1.id, &1})

    linked =
      case Map.keys(by_id) do
        [] ->
          []

        ids ->
          Repo.all(
            from s in Serial,
              where:
                s.organization_id == ^organization_id and
                  s.manufacturer_shipper_sscc_id in ^ids,
              select: {s.serial, s.manufacturer_shipper_sscc_id}
          )
      end

    from_rows = for {serial, id} <- linked, into: %{}, do: {serial, Map.fetch!(by_id, id)}

    by_serial =
      for shipper <- Enum.reverse(shippers),
          serial <- shipper.packed_serials || [],
          into: from_rows,
          do: {serial, shipper}

    {shippers, by_serial}
  end

  @doc """
  Shipper rows for a batch table: identity and counts only, without each
  shipper's serial list.
  """
  def list_batch_shipper_cards(organization_id, gtin, batch_no) do
    organization_id
    |> batch_shipper_cards_query(gtin, batch_no)
    |> order_batch_shipper_cards()
    |> select_batch_shipper_cards()
    |> Repo.all()
  end

  @doc """
  One page of shipper rows for a batch table, newest first.
  """
  def page_batch_shipper_cards(organization_id, gtin, batch_no, opts \\ []) do
    per_page = Keyword.get(opts, :per_page, 50)
    requested = max(Keyword.get(opts, :page, 1), 1)
    filtered = batch_shipper_cards_query(organization_id, gtin, batch_no)
    total = Repo.aggregate(filtered, :count)
    pages = if total == 0, do: 1, else: div(total + per_page - 1, per_page)
    page = min(requested, pages)

    entries =
      filtered
      |> order_batch_shipper_cards()
      |> select_batch_shipper_cards()
      |> limit(^per_page)
      |> offset(^((page - 1) * per_page))
      |> Repo.all()

    %{
      entries: entries,
      page_number: page,
      page_size: per_page,
      total_entries: total,
      total_pages: pages
    }
  end

  @doc "The earliest shipper SSCC recorded for a GTIN and batch."
  def first_batch_shipper(organization_id, gtin, batch_no) do
    Repo.one(
      from s in ShipperSscc,
        where: s.organization_id == ^organization_id and s.gtin == ^gtin and s.batch == ^batch_no,
        order_by: [asc: s.id],
        limit: 1
    )
  end

  defp batch_shipper_cards_query(organization_id, gtin, batch_no) do
    from s in ShipperSscc,
      where: s.organization_id == ^organization_id and s.gtin == ^gtin and s.batch == ^batch_no
  end

  defp order_batch_shipper_cards(query) do
    order_by(query, [s], desc: s.inserted_at, desc: s.id)
  end

  defp select_batch_shipper_cards(query) do
    select(query, [s], %{
      id: s.id,
      code: s.code,
      to_gln: s.to_gln,
      count_of_trade_items: s.count_of_trade_items,
      status: s.status,
      manufacturer_pallet_id: s.manufacturer_pallet_id,
      packed_at: s.packed_at,
      completed_at: s.completed_at,
      inserted_at: s.inserted_at
    })
  end

  @doc "The earliest generated shipper for a batch, if one was minted with its serials."
  def first_generated_shipper(organization_id, batch_id) do
    Repo.one(
      from s in ShipperSscc,
        join: sb in SsccBatch,
        on: sb.manufacturer_shipper_sscc_id == s.id,
        where:
          s.organization_id == ^organization_id and sb.manufacturer_batch_id == ^batch_id and
            not is_nil(s.generation_operation_id),
        order_by: [asc: s.shipper_index, asc: s.id],
        limit: 1
    )
  end

  @doc "Serial codes printed under one shipper label."
  def shipper_label_serials(organization_id, %ShipperSscc{} = shipper) do
    codes =
      case shipper.packed_serials do
        values when is_list(values) and values != [] ->
          values

        _ ->
          Repo.all(
            from s in Serial,
              where:
                s.organization_id == ^organization_id and
                  s.manufacturer_shipper_sscc_id == ^shipper.id,
              order_by: [asc: s.id],
              select: s.serial
          )
      end

    Enum.map(codes, &%{serial: &1})
  end

  @doc """
  `serial => %{id, code}` for serials recorded on a batch's shippers.
  Used when the serial list itself is not stored locally.
  """
  def packed_serial_index(organization_id, gtin, batch_no) do
    from(s in ShipperSscc,
      where:
        s.organization_id == ^organization_id and s.gtin == ^gtin and s.batch == ^batch_no and
          s.packed_serials != [],
      select: %{id: s.id, code: s.code, packed_serials: s.packed_serials}
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn shipper, acc ->
      ref = %{id: shipper.id, code: shipper.code}
      Enum.reduce(shipper.packed_serials, acc, &Map.put(&2, &1, ref))
    end)
  end

  @doc """
  Fills in a shipper's missing From/To company and address from its GLNs —
  From from the organization's own sites, To from the GS1 GLN directory —
  and saves them, so shippers packed before parties were recorded get a
  readable label. Shippers inside a pallet print the pallet's parties and
  are returned unchanged, as are GLNs that cannot be resolved.
  """
  def ensure_shipper_parties(organization_id, %ShipperSscc{manufacturer_pallet_id: nil} = shipper) do
    from_changes =
      with true <- shipper.from_company_name in [nil, ""],
           {:ok, party} <- GlnLookup.resolve_origin(organization_id, shipper.from_gln) do
        %{from_company_name: party.company, from_address: party.address}
      else
        _ -> %{}
      end

    to_changes =
      with true <- shipper.to_company_name in [nil, ""] and is_binary(shipper.to_gln),
           {:ok, party} <-
             GlnLookup.resolve_destination(
               Organizations.gs1_api_key(organization_id),
               shipper.to_gln
             ) do
        %{to_company_name: party.company, to_address: party.address}
      else
        _ -> %{}
      end

    case Map.merge(from_changes, to_changes) do
      changes when changes == %{} ->
        shipper

      changes ->
        case shipper |> Ecto.Changeset.change(changes) |> Repo.update() do
          {:ok, updated} -> updated
          {:error, _changeset} -> shipper
        end
    end
  end

  def ensure_shipper_parties(_organization_id, shipper), do: shipper

  @doc "Fetches a shipper SSCC scoped to the organization, with its pallet preloaded."
  def get_sscc_group!(organization_id, id) do
    ShipperSscc
    |> Repo.get_by!(id: id, organization_id: organization_id)
    |> Repo.preload([:pallet, :serials, batches: [:product, :serials]])
    |> fill_shipper_serials(organization_id)
  end

  @doc "Serial codes packed in one of the organization's shippers; empty when it is not found."
  def list_shipper_serial_codes(organization_id, shipper_id) do
    case Repo.get_by(ShipperSscc, id: shipper_id, organization_id: organization_id) do
      nil ->
        []

      shipper ->
        shipper
        |> Repo.preload(:serials)
        |> fill_shipper_serials(organization_id)
        |> Map.fetch!(:packed_serials)
    end
  end

  # Keep exported/visible shipper contents accurate even when packed_serials was
  # not persisted but serials are linked/captured for the shipper.
  defp fill_shipper_serials(%ShipperSscc{} = sscc, organization_id) do
    packed = sscc.packed_serials || []
    mirrored = for serial <- sscc.serials || [], do: serial.serial

    captured =
      Repo.all(
        from i in ThamaniDawa.Manufacturing.AggregationSessionItem,
          join: sess in assoc(i, :session),
          join: s in assoc(i, :serial),
          where:
            sess.manufacturer_shipper_sscc_id == ^sscc.id and
              s.organization_id == ^organization_id,
          select: s.serial
      )

    serials =
      cond do
        packed != [] -> packed
        mirrored != [] -> mirrored
        captured != [] -> captured
        true -> organization_id |> list_verified_shipper_serials(sscc.id) |> Enum.map(& &1.serial)
      end

    %{sscc | packed_serials: Enum.uniq(serials)}
  end

  # Shipments

  def list_shipments(organization_id) do
    Repo.all(
      from s in Shipment,
        where: s.organization_id == ^organization_id,
        order_by: [desc: s.inserted_at, desc: s.id],
        preload: [:created_by, :shipped_by, :goods_receipt, shipper_ssccs: :pallet]
    )
  end

  def list_shipments_page(organization_id, opts \\ %{}) do
    query =
      from(s in Shipment, where: s.organization_id == ^organization_id)
      |> filter_shipment_status(opts[:status])
      |> search_shipments(opts[:search])
      |> filter_shipment_date_from(opts[:date_from])
      |> filter_shipment_date_to(opts[:date_to])
      |> filter_shipped_since(opts[:shipped_since])

    page_size = opts[:page_size] || 20
    total_entries = Repo.aggregate(query, :count, :id)
    total_pages = max(ceil(total_entries / page_size), 1)
    page_number = min(max(opts[:page] || 1, 1), total_pages)

    entries =
      Repo.all(
        from s in query,
          order_by: [desc: s.updated_at, desc: s.id],
          limit: ^page_size,
          offset: ^((page_number - 1) * page_size),
          preload: [:goods_receipt, shipper_ssccs: [:pallet, batches: :product]]
      )

    %{
      entries: entries,
      page_number: page_number,
      page_size: page_size,
      total_pages: total_pages,
      total_entries: total_entries
    }
  end

  defp filter_shipment_status(query, status)
       when status in ~w(draft submitted approved rejected cancelled),
       do: where(query, [s], s.status == ^status)

  defp filter_shipment_status(query, "pending"),
    do: where(query, [s], s.status in ["draft", "submitted"])

  defp filter_shipment_status(query, _status), do: query

  defp filter_shipped_since(query, %DateTime{} = since),
    do: where(query, [s], s.shipped_at >= ^since)

  defp filter_shipped_since(query, _since), do: query

  defp search_shipments(query, term) when term in [nil, ""], do: query

  defp search_shipments(query, term) do
    pattern = "%#{String.replace(String.trim(term), ["%", "_"], "")}%"

    where(
      query,
      [s],
      ilike(s.reference, ^pattern) or ilike(s.order_number, ^pattern) or
        ilike(s.origin_gln, ^pattern) or ilike(s.destination_gln, ^pattern) or
        ilike(s.origin_company, ^pattern) or ilike(s.destination_company, ^pattern)
    )
  end

  defp filter_shipment_date_from(query, %Date{} = date),
    do: where(query, [s], s.inserted_at >= ^DateTime.new!(date, ~T[00:00:00], "Etc/UTC"))

  defp filter_shipment_date_from(query, _date), do: query

  defp filter_shipment_date_to(query, %Date{} = date),
    do:
      where(
        query,
        [s],
        s.inserted_at < ^DateTime.new!(Date.add(date, 1), ~T[00:00:00], "Etc/UTC")
      )

  defp filter_shipment_date_to(query, _date), do: query

  def get_shipment!(organization_id, id) do
    Shipment
    |> Repo.get_by!(id: id, organization_id: organization_id)
    |> Repo.preload([
      :created_by,
      :shipped_by,
      goods_receipt: :received_by,
      shipper_ssccs: [:pallet, :serials, batches: :product]
    ])
  end

  def change_shipment(shipment \\ %Shipment{}, attrs \\ %{}),
    do: Shipment.changeset(shipment, attrs)

  def resolve_shipment_destination(organization_id, gln) when is_binary(gln) do
    resolve_destination_attrs(organization_id, String.trim(gln))
  end

  def resolve_shipment_destination(_organization_id, _gln), do: {:error, :not_found}

  def dispatch_destination_candidates(organization_id) when is_integer(organization_id) do
    sites =
      Repo.all(
        from s in Site,
          where: s.is_active and not is_nil(s.gln) and s.organization_id == ^organization_id,
          order_by: [asc: s.organization_id, asc: s.name],
          select: s
      )

    Enum.map(sites, fn site ->
      %{
        gln: site.gln,
        company: site.name,
        address: site.address,
        site_id: site.id,
        organization_id: site.organization_id,
        local: site.organization_id == organization_id
      }
    end)
  end

  def list_dispatch_batches(organization_id) when is_integer(organization_id) do
    Repo.all(
      from b in Batch,
        join: p in ThamaniDawa.Manufacturing.Product,
        on: p.id == b.manufacturer_product_id,
        where: b.organization_id == ^organization_id,
        order_by: [desc: b.inserted_at, desc: b.id],
        select: {b, p}
    )
  end

  def dispatch_unit_by_code(organization_id, raw_code) when is_integer(organization_id) do
    with {:ok, code} <- parse_sscc(raw_code) do
      case Repo.get_by(Pallet, organization_id: organization_id, code: code) do
        %Pallet{} = pallet -> dispatch_pallet_by_code(organization_id, pallet)
        nil -> dispatch_shipper_by_code(organization_id, code)
      end
    end
  end

  defp dispatch_pallet_by_code(organization_id, pallet) do
    pallet = Repo.preload(pallet, shipper_ssccs: [batches: :product])

    case shipment_unit_eligibility(organization_id, pallet) do
      :ok -> {:ok, {:pallet, pallet}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Latest manufacturer-shipment EPCIS outbox event, if one has been queued."
  def shipment_reporting_event(organization_id, shipment_id) when is_integer(shipment_id) do
    Repo.one(
      from e in OutboxEvent,
        where:
          e.organization_id == ^organization_id and e.source_type == "manufacturer_shipment" and
            e.source_id == ^shipment_id,
        order_by: [desc: e.id],
        limit: 1
    )
  end

  @doc "Lists approved shipments addressed to the scoped organization and not yet received."
  def list_incoming_shipments(scope, opts \\ [])

  def list_incoming_shipments(%Scope{} = scope, opts) do
    if Authorization.can?(scope, :dist_receive) do
      scope.organization_id
      |> incoming_shipments_query(opts)
      |> Repo.all()
      |> Repo.preload([
        :organization,
        :destination_site,
        :destination_organization,
        items: [shipper_sscc: [:serials, :pallet, batches: :product]]
      ])
    else
      []
    end
  end

  def list_incoming_shipments(_scope, _opts), do: []

  @doc "Counts approved shipments addressed to the scoped organization and not yet received."
  def count_incoming_shipments(scope)

  def count_incoming_shipments(%Scope{} = scope) do
    if Authorization.can?(scope, :dist_receive) do
      scope.organization_id
      |> incoming_shipments_query([])
      |> Repo.aggregate(:count, :id)
    else
      0
    end
  end

  def count_incoming_shipments(_scope), do: 0

  defp incoming_shipments_query(organization_id, opts) do
    site_id = Keyword.get(opts, :site_id)

    query =
      from s in Shipment,
        as: :incoming,
        join: site in Site,
        on: site.id == s.destination_site_id,
        where: s.status == "approved",
        where: s.destination_organization_id == ^organization_id,
        where: s.transfer_kind == "own_site" and s.organization_id == ^organization_id,
        where: site.organization_id == ^organization_id and site.is_active,
        where:
          not exists(
            from gr in GoodsReceipt,
              where: gr.manufacturer_shipment_id == parent_as(:incoming).id
          ),
        where:
          s.id not in subquery(ThamaniDawa.GoodsReceipts.scanned_shipment_ids(organization_id))

    query =
      if is_nil(site_id) do
        query
      else
        where(query, [_shipment, site], site.id == ^site_id)
      end

    order_by(query, [shipment, _site], desc: shipment.shipped_at, desc: shipment.id)
  end

  @doc """
  Opens one draft shipment for a pallet's shippers. Parties come from the
  pallet. Shippers already on a shipment are refused, and no second
  shipment is written.
  """
  def create_shipment_from_pallet(organization_id, user, pallet_id, order_number) do
    order_number = order_number |> to_string() |> String.trim()

    if order_number == "" do
      {:error, :order_number}
    else
      pallet = get_pallet!(organization_id, pallet_id)
      shippers = pallet_shippers(pallet)

      organization_id
      |> create_shipment_for_pallet(user, pallet, shippers, order_number)
      |> Publisher.manufacturer_shipment("outbound_shipment.created")
    end
  end

  defp create_shipment_for_pallet(organization_id, user, pallet, shippers, order_number) do
    case shippers do
      [] ->
        {:error, :no_shippers}

      _shippers ->
        case shipment_unit_eligibility(organization_id, pallet) do
          :ok -> insert_pallet_shipment(organization_id, user, pallet, shippers, order_number)
          {:error, _reason} -> {:error, :already_shipped}
        end
    end
  end

  defp insert_pallet_shipment(organization_id, user, pallet, shippers, order_number) do
    case pallet_shipment_destination(organization_id, pallet) do
      {:ok, destination} ->
        Repo.transaction(fn ->
          shipment =
            %Shipment{
              organization_id: organization_id,
              created_by_id: user.id,
              reference: shipment_reference(),
              status: "draft"
            }
            |> Ecto.Changeset.change(%{
              order_number: order_number,
              origin_gln: pallet.from_gln,
              origin_company: blank_default(pallet.from_company_name, pallet.from_gln),
              origin_address: pallet.from_address || "",
              destination_gln: blank_gln(pallet.to_gln),
              destination_company: destination.company,
              destination_address: destination.address,
              destination_city: pallet.to_city,
              destination_country: pallet.to_country,
              destination_contact_name: pallet.to_contact_name,
              destination_contact_phone: pallet.to_contact_phone,
              destination_site_id: destination.site_id,
              destination_organization_id: destination.organization_id,
              transfer_kind: destination.transfer_kind
            })
            |> Repo.audited_insert!()

          Enum.each(shippers, &insert_pallet_shipment_item(&1, shipment.id, pallet.id))

          get_shipment!(organization_id, shipment.id)
        end)

      {:error, _reason} ->
        {:error, :destination_unresolved}
    end
  end

  defp pallet_shipment_destination(organization_id, pallet) do
    if Destination.address?(pallet) do
      {:ok,
       %{
         company: pallet.to_company_name,
         address: pallet.to_address,
         site_id: nil,
         organization_id: nil,
         transfer_kind: "external"
       }}
    else
      resolve_destination_attrs(organization_id, pallet.to_gln)
    end
  end

  defp insert_pallet_shipment_item(shipper, shipment_id, pallet_id) do
    %ShipmentItem{}
    |> ShipmentItem.changeset(%{
      manufacturer_shipment_id: shipment_id,
      manufacturer_shipper_sscc_id: shipper.id,
      manufacturer_pallet_id: pallet_id
    })
    |> Repo.audited_insert!()
  end

  @doc "Parses a raw SSCC scan into a normalized code."
  def parse_sscc(raw) do
    case GS1Decoder.parse(raw) do
      {:ok, %{sscc: sscc}} when is_binary(sscc) ->
        {:ok, String.trim(sscc)}

      _ ->
        value = raw |> to_string() |> String.trim()

        if Regex.match?(~r/^\d{18}$/, value),
          do: {:ok, value},
          else: {:error, :unreadable}
    end
  end

  defp dispatch_shipper_by_code(organization_id, code) do
    case Repo.get_by(ShipperSscc, organization_id: organization_id, code: code) do
      nil ->
        {:error, :not_found}

      shipper ->
        dispatch_shipper_unit_by_code(organization_id, shipper)
    end
  end

  defp dispatch_shipper_unit_by_code(organization_id, shipper) do
    if is_nil(shipper.manufacturer_pallet_id) do
      case shipment_unit_eligibility(organization_id, shipper) do
        :ok -> {:ok, {:shipper, Repo.preload(shipper, batches: :product)}}
        {:error, reason} -> {:error, reason}
      end
    else
      pallet =
        Repo.get_by(Pallet,
          id: shipper.manufacturer_pallet_id,
          organization_id: organization_id
        )

      {:error, {:on_pallet, pallet}}
    end
  end

  @doc """
  Checks whether one shipper can join a pallet. `opts` may lock a
  `destination_gln`, exclude the current `draft_id` and `session_id`, and is
  scoped to `organization_id`.
  """
  def pallet_shipper_eligibility(organization_id, %ShipperSscc{} = shipper, opts \\ [])
      when is_integer(organization_id) do
    destination_key = destination_reference_key(opts)
    origin_gln = blank_gln(Keyword.get(opts, :origin_gln))
    draft_id = Keyword.get(opts, :draft_id)
    session_id = Keyword.get(opts, :session_id)

    with :ok <- verify_shipper_organization(organization_id, shipper),
         :ok <- verify_origin(origin_gln, shipper.from_gln),
         :ok <- verify_shipper_status(shipper),
         :ok <- verify_unclaimed_shipper(organization_id, shipper, draft_id, session_id) do
      verify_destination(destination_key, Destination.key(shipper))
    end
  end

  defp destination_reference_key(opts) do
    case Keyword.get(opts, :destination_shipper) do
      %ShipperSscc{} = reference ->
        Destination.key(reference)

      _none ->
        case blank_gln(Keyword.get(opts, :destination_gln)) do
          nil -> nil
          gln -> "gln:" <> gln
        end
    end
  end

  defp verify_shipper_organization(organization_id, shipper) do
    if shipper.organization_id != organization_id, do: {:error, :unknown_shipper}, else: :ok
  end

  defp verify_shipper_status(shipper) do
    case shipper.status do
      "in_transit" -> {:error, :shipper_in_transit}
      "blocked" -> {:error, :shipper_blocked}
      "completed" -> :ok
      _other -> {:error, :shipper_not_completed}
    end
  end

  defp verify_unclaimed_shipper(organization_id, shipper, draft_id, session_id) do
    cond do
      not is_nil(shipper.manufacturer_pallet_id) ->
        {:error, :already_aggregated}

      on_shipment?(organization_id, shipper.id) ->
        {:error, :on_shipment}

      empty_shipper?(shipper) ->
        {:error, :empty_shipper}

      claimed_elsewhere?(organization_id, shipper.id, draft_id, session_id) ->
        {:error, :already_claimed}

      true ->
        :ok
    end
  end

  defp verify_origin(nil, _shipper_gln), do: :ok

  defp verify_origin(origin_gln, shipper_gln) do
    if blank_gln(shipper_gln) == origin_gln, do: :ok, else: {:error, :different_origin}
  end

  defp verify_destination(reference_key, shipper_key) do
    cond do
      is_nil(shipper_key) ->
        {:error, :missing_destination}

      not is_nil(reference_key) and shipper_key != reference_key ->
        {:error, :different_destination}

      true ->
        :ok
    end
  end

  @doc """
  Says whether a scanned shipper SSCC can join the pallet being built.

  `accepted_ids` are shippers already on this pallet. `destination_gln` is
  their shared destination. A scan is ready, unknown, a duplicate, already
  on a shipment, empty, or a different destination.
  """
  def classify_pallet_scan(organization_id, raw_code, opts \\ []) do
    code = raw_code |> to_string() |> String.trim()
    accepted_ids = opts |> Keyword.get(:accepted_ids, []) |> Enum.map(&to_string/1)
    destination_gln = blank_gln(Keyword.get(opts, :destination_gln))

    if code == "" do
      {:error, :blank}
    else
      case Repo.get_by(ShipperSscc, organization_id: organization_id, code: code) do
        nil ->
          {:error, :unknown, code}

        shipper ->
          reference = first_accepted_shipper(organization_id, accepted_ids)

          classify_known_shipper(
            organization_id,
            shipper,
            accepted_ids,
            destination_gln,
            reference
          )
      end
    end
  end

  def get_shipper_sscc(organization_id, id) do
    Repo.get_by(ShipperSscc, organization_id: organization_id, id: id)
  end

  def mark_shipper_label_printed(organization_id, id) do
    stamp_shipper_label(organization_id, id, :label_print_requested_at)
  end

  def confirm_shipper_label(organization_id, id) do
    stamp_shipper_label(organization_id, id, :label_confirmed_at)
  end

  defp stamp_shipper_label(organization_id, id, field) do
    case get_shipper_sscc(organization_id, id) do
      nil ->
        {:error, :not_found}

      shipper ->
        shipper
        |> Ecto.Changeset.change(%{field => DateTime.utc_now(:second)})
        |> Repo.update()
    end
  end

  defp first_accepted_shipper(_organization_id, []), do: nil

  defp first_accepted_shipper(organization_id, [first_id | _]) do
    case Integer.parse(first_id) do
      {id, ""} -> Repo.get_by(ShipperSscc, organization_id: organization_id, id: id)
      _ -> nil
    end
  end

  defp classify_known_shipper(organization_id, shipper, accepted_ids, destination_gln, reference) do
    if to_string(shipper.id) in accepted_ids do
      {:error, :duplicate, shipper, "Already on this pallet"}
    else
      case pallet_shipper_eligibility(
             organization_id,
             shipper,
             destination_gln: destination_gln,
             destination_shipper: reference
           ) do
        :ok ->
          {:ok, shipper}

        {:error, reason} ->
          classification_error(organization_id, shipper, reason)
      end
    end
  end

  defp classification_error(organization_id, shipper, reason) do
    case reason do
      :shipper_in_transit ->
        {:error, :shipper_in_transit, shipper, "In transit"}

      :shipper_blocked ->
        {:error, :shipper_blocked, shipper, blocked_message(shipper)}

      :shipper_not_completed ->
        {:error, :shipper_not_completed, shipper, "Not packed yet"}

      :already_aggregated ->
        {:error, :duplicate, shipper, "Already on a pallet"}

      other ->
        classification_error_tail(organization_id, shipper, other)
    end
  end

  defp classification_error_tail(organization_id, shipper, reason) do
    case reason do
      :on_shipment ->
        shipment_error(organization_id, shipper)

      :empty_shipper ->
        {:error, :empty, shipper, "Empty shipper"}

      :already_claimed ->
        {:error, :already_claimed, shipper, "Being loaded on another pallet"}

      :different_destination ->
        {:error, :different_destination, shipper, "Different destination"}

      :missing_destination ->
        {:error, :missing_destination, shipper, "Shipper has no destination"}
    end
  end

  defp blocked_message(shipper) do
    case present_value(shipper.blocked_reason) do
      nil -> "Label blocked"
      blocked_reason -> "Label blocked: #{blocked_reason}"
    end
  end

  defp shipment_error(organization_id, shipper) do
    order = shipment_order_for_shipper(organization_id, shipper.id)
    label = if order in [nil, ""], do: "a shipment", else: "shipment #{order}"
    {:error, :on_shipment, shipper, "Already on #{label}"}
  end

  @doc """
  Checks whether a packed shipper or pallet may be added to a shipment.
  A shipper on a pallet is only eligible through its pallet.
  """
  def shipment_unit_eligibility(organization_id, %ShipperSscc{} = shipper)
      when is_integer(organization_id),
      do: unit_eligibility(organization_id, shipper, nil)

  def shipment_unit_eligibility(organization_id, %Pallet{} = pallet)
      when is_integer(organization_id),
      do: unit_eligibility(organization_id, pallet, nil)

  defp unit_eligibility(organization_id, %ShipperSscc{} = shipper, exclude_shipment_id) do
    with :ok <- verify_shipper_organization(organization_id, shipper),
         :ok <- verify_no_pallet(shipper),
         :ok <- verify_shipper_status(shipper),
         :ok <- verify_not_empty(shipper),
         :ok <- verify_not_expired(shipper),
         :ok <- verify_not_on_shipment(organization_id, shipper.id, exclude_shipment_id) do
      verify_unclaimed_dispatch(organization_id, shipper.id)
    end
  end

  defp unit_eligibility(organization_id, %Pallet{} = pallet, exclude_shipment_id) do
    with :ok <- verify_pallet_organization(organization_id, pallet),
         :ok <- verify_pallet_status(pallet) do
      case pallet_shippers(pallet) do
        [] -> {:error, :pallet_empty}
        shippers -> verify_pallet_shippers(organization_id, shippers, exclude_shipment_id)
      end
    end
  end

  defp pallet_shippable?(organization_id, pallet) do
    shippers = pallet_shippers(pallet)

    shippers != [] and
      Enum.all?(shippers, fn shipper ->
        verify_shipper_organization(organization_id, shipper) == :ok and
          verify_shipper_status(shipper) == :ok and
          verify_not_empty(shipper) == :ok and
          verify_not_expired(shipper) == :ok
      end)
  end

  defp verify_pallet_shippers(organization_id, shippers, exclude_shipment_id) do
    Enum.reduce_while(shippers, :ok, fn shipper, _acc ->
      result =
        with :ok <- verify_shipper_organization(organization_id, shipper),
             :ok <- verify_shipper_status(shipper),
             :ok <- verify_not_empty(shipper),
             :ok <- verify_not_expired(shipper) do
          verify_not_on_shipment(organization_id, shipper.id, exclude_shipment_id)
        end

      if result == :ok, do: {:cont, :ok}, else: {:halt, result}
    end)
  end

  defp verify_no_pallet(shipper) do
    if is_nil(shipper.manufacturer_pallet_id), do: :ok, else: {:error, :on_pallet}
  end

  defp verify_not_empty(shipper) do
    if empty_shipper?(shipper), do: {:error, :empty_shipper}, else: :ok
  end

  defp verify_not_expired(%ShipperSscc{expiry_date: %Date{} = expiry_date}) do
    if Date.compare(expiry_date, BusinessDate.today()) == :lt,
      do: {:error, :shipper_expired},
      else: :ok
  end

  defp verify_not_expired(_shipper), do: :ok

  defp verify_not_on_shipment(organization_id, shipper_id, exclude_shipment_id) do
    if on_shipment?(organization_id, shipper_id, exclude_shipment_id),
      do: {:error, :on_shipment},
      else: :ok
  end

  defp verify_unclaimed_dispatch(organization_id, shipper_id) do
    if claimed_elsewhere?(organization_id, shipper_id, nil, nil),
      do: {:error, :already_claimed},
      else: :ok
  end

  defp verify_pallet_organization(organization_id, pallet) do
    if pallet.organization_id == organization_id, do: :ok, else: {:error, :not_found}
  end

  defp verify_pallet_status(pallet) do
    if pallet.status == "completed", do: :ok, else: {:error, :pallet_not_completed}
  end

  defp pallet_shippers(%Pallet{shipper_ssccs: shippers}) when is_list(shippers), do: shippers

  defp pallet_shippers(%Pallet{id: id, organization_id: organization_id}) do
    Repo.all(
      from s in ShipperSscc,
        where: s.organization_id == ^organization_id and s.manufacturer_pallet_id == ^id,
        order_by: [asc: s.id]
    )
  end

  defp empty_shipper?(shipper) do
    count = shipper.count_of_trade_items || 0
    packed = shipper.packed_serials || []
    count <= 0 and packed == []
  end

  defp on_shipment?(organization_id, shipper_id, exclude_shipment_id \\ nil) do
    query =
      from i in ShipmentItem,
        join: s in Shipment,
        on: s.id == i.manufacturer_shipment_id,
        where:
          s.organization_id == ^organization_id and
            i.manufacturer_shipper_sscc_id == ^shipper_id and
            s.status != "cancelled"

    query =
      if is_nil(exclude_shipment_id) do
        query
      else
        from [i, s] in query, where: s.id != ^exclude_shipment_id
      end

    Repo.exists?(query)
  end

  defp claimed_elsewhere?(organization_id, shipper_id, draft_id, session_id) do
    if Repo.exists?(box_scan_query(organization_id, shipper_id, draft_id)) do
      true
    else
      Repo.exists?(session_item_query(organization_id, shipper_id, session_id))
    end
  end

  defp box_scan_query(organization_id, shipper_id, draft_id) do
    box_query =
      from s in PalletBoxScan,
        join: b in PalletBox,
        on: b.id == s.box_id,
        where:
          s.organization_id == ^organization_id and
            b.organization_id == ^organization_id and
            s.manufacturer_shipper_sscc_id == ^shipper_id and
            b.status == "draft"

    if is_nil(draft_id) do
      box_query
    else
      from s in box_query, where: s.box_id != ^draft_id
    end
  end

  defp session_item_query(organization_id, shipper_id, session_id) do
    session_query =
      from i in AggregationSessionItem,
        join: session in AggregationSession,
        on: session.id == i.manufacturer_aggregation_session_id,
        where:
          session.organization_id == ^organization_id and
            session.session_type == "pallet" and
            session.status not in ["completed", "cancelled"] and
            i.manufacturer_shipper_sscc_id == ^shipper_id

    if is_nil(session_id) do
      session_query
    else
      from i in session_query,
        where: i.manufacturer_aggregation_session_id != ^session_id
    end
  end

  defp shipment_order_for_shipper(organization_id, shipper_id) do
    Repo.one(
      from i in ShipmentItem,
        join: s in Shipment,
        on: s.id == i.manufacturer_shipment_id,
        where:
          s.organization_id == ^organization_id and
            i.manufacturer_shipper_sscc_id == ^shipper_id and
            s.status != "cancelled",
        select: s.order_number,
        limit: 1
    )
  end

  defp blank_gln(value) when value in [nil, ""], do: nil
  defp blank_gln(value), do: value

  def list_available_ssccs(organization_id) do
    organization_id
    |> available_sscc_query()
    |> order_by([s], desc: s.inserted_at, desc: s.id)
    |> preload([:pallet, batches: :product])
    |> Repo.all()
  end

  @doc "The ids among `ids` of shippers that can be put on a new shipment right now."
  def available_sscc_ids(_organization_id, []), do: MapSet.new()

  def available_sscc_ids(organization_id, ids) when is_list(ids) do
    organization_id
    |> available_sscc_query()
    |> where([s], s.id in ^ids)
    |> select([s], s.id)
    |> Repo.all()
    |> MapSet.new()
  end

  defp count_available_ssccs(organization_id) do
    organization_id
    |> available_sscc_query()
    |> Repo.aggregate(:count)
  end

  defp available_sscc_query(organization_id) do
    used =
      from i in ShipmentItem,
        join: s in Shipment,
        on: s.id == i.manufacturer_shipment_id,
        where: s.organization_id == ^organization_id and s.status != "cancelled",
        select: i.manufacturer_shipper_sscc_id

    palletised =
      from s in ShipperSscc,
        where: s.organization_id == ^organization_id and not is_nil(s.manufacturer_pallet_id),
        select: s.id

    claimed_boxes =
      from scan in PalletBoxScan,
        join: box in PalletBox,
        on: box.id == scan.box_id,
        where:
          scan.organization_id == ^organization_id and
            box.organization_id == ^organization_id and
            box.status == "draft",
        select: scan.manufacturer_shipper_sscc_id

    claimed_sessions =
      from i in AggregationSessionItem,
        join: session in AggregationSession,
        on: session.id == i.manufacturer_aggregation_session_id,
        where:
          session.organization_id == ^organization_id and
            session.session_type == "pallet" and
            session.status not in ["completed", "cancelled"],
        select: i.manufacturer_shipper_sscc_id

    today = BusinessDate.today()

    from s in ShipperSscc,
      where: s.organization_id == ^organization_id,
      where: is_nil(s.expiry_date) or s.expiry_date >= ^today,
      where: s.status == "completed",
      where: is_nil(s.manufacturer_pallet_id),
      where: coalesce(s.count_of_trade_items, 0) > 0 or s.packed_serials != [],
      where: s.id not in subquery(used),
      where: s.id not in subquery(palletised),
      where: s.id not in subquery(claimed_boxes),
      where: s.id not in subquery(claimed_sessions)
  end

  defp count_dispatchable_pallets(organization_id) do
    shipped =
      from i in ShipmentItem,
        join: sh in Shipment,
        on: sh.id == i.manufacturer_shipment_id,
        join: ss in ShipperSscc,
        on: ss.id == i.manufacturer_shipper_sscc_id,
        where: sh.organization_id == ^organization_id and sh.status != "cancelled",
        where: not is_nil(ss.manufacturer_pallet_id),
        select: ss.manufacturer_pallet_id

    Pallet
    |> where([p], p.organization_id == ^organization_id and p.status == "completed")
    |> where([p], p.id not in subquery(shipped))
    |> preload(:shipper_ssccs)
    |> Repo.all()
    |> Enum.count(&pallet_shippable?(organization_id, &1))
  end

  def count_dispatchable_units(organization_id) do
    %{
      pallets: count_dispatchable_pallets(organization_id),
      shippers: count_available_ssccs(organization_id)
    }
  end

  def list_dispatchable_units(organization_id, opts \\ []) do
    search = opts |> Keyword.get(:search, "") |> to_string() |> String.trim()

    shipped =
      from i in ShipmentItem,
        join: sh in Shipment,
        on: sh.id == i.manufacturer_shipment_id,
        join: ss in ShipperSscc,
        on: ss.id == i.manufacturer_shipper_sscc_id,
        where: sh.organization_id == ^organization_id and sh.status != "cancelled",
        where: not is_nil(ss.manufacturer_pallet_id),
        select: ss.manufacturer_pallet_id

    pallets =
      from(p in Pallet,
        where: p.organization_id == ^organization_id and p.status == "completed",
        where: p.id not in subquery(shipped),
        order_by: [desc: p.inserted_at, desc: p.id],
        preload: [shipper_ssccs: [batches: :product]]
      )
      |> Repo.all()
      |> Enum.filter(&pallet_shippable?(organization_id, &1))

    shippers = list_available_ssccs(organization_id)

    if search == "" do
      %{pallets: pallets, shippers: shippers}
    else
      %{
        pallets: Enum.filter(pallets, &dispatch_unit_matches?(&1, search)),
        shippers: Enum.filter(shippers, &dispatch_unit_matches?(&1, search))
      }
    end
  end

  def dispatchable_units_for_batch(organization_id, batch_id) do
    case Repo.get_by(Batch, id: batch_id, organization_id: organization_id) do
      nil ->
        {:error, :not_found}

      batch ->
        available = list_available_ssccs(organization_id)
        shippers = Enum.filter(available, &shipper_has_batch?(&1, batch.id))

        all_pallets =
          Repo.all(
            from p in Pallet,
              where: p.organization_id == ^organization_id and p.status == "completed",
              order_by: [desc: p.inserted_at, desc: p.id],
              preload: [shipper_ssccs: [batches: :product]]
          )

        mixed =
          Enum.filter(all_pallets, fn pallet ->
            Enum.any?(pallet.shipper_ssccs, &shipper_has_batch?(&1, batch.id))
          end)

        eligible =
          Enum.filter(mixed, fn pallet ->
            shipment_unit_eligibility(organization_id, pallet) == :ok
          end)

        {pallets, conflicts} =
          Enum.split_with(eligible, fn pallet ->
            Enum.all?(pallet.shipper_ssccs, &shipper_has_batch?(&1, batch.id))
          end)

        unavailable =
          all_pallets
          |> Enum.flat_map(& &1.shipper_ssccs)
          |> Enum.reject(fn shipper ->
            not shipper_has_batch?(shipper, batch.id) or
              Enum.any?(shippers, &(&1.id == shipper.id)) or
              Enum.any?(eligible, fn pallet ->
                Enum.any?(pallet.shipper_ssccs, &(&1.id == shipper.id))
              end)
          end)
          |> Enum.map(fn shipper ->
            %{
              unit: {:shipper, shipper.id},
              reason:
                case shipment_unit_eligibility(organization_id, shipper) do
                  {:error, reason} -> reason
                  :ok -> :on_pallet
                end
            }
          end)

        {:ok,
         %{
           shippers: shippers,
           pallets: pallets,
           conflict_pallets: conflicts,
           unavailable: unavailable
         }}
    end
  end

  defp dispatch_unit_matches?(unit, search) do
    term = String.downcase(search)

    [unit.code | Enum.map(unit.shipper_ssccs || [], & &1.code)]
    |> Enum.concat(Enum.map(unit.batches || [], &([&1.gtin, &1.batch_no] |> Enum.join(" "))))
    |> Enum.any?(fn value ->
      is_binary(value) and String.contains?(String.downcase(value), term)
    end)
  end

  defp shipper_has_batch?(shipper, batch_id) do
    Enum.any?(shipper.batches || [], &(&1.id == batch_id))
  end

  def create_shipment(organization_id, user, attrs, selections) when is_list(selections) do
    with {:ok, units} <- resolve_dispatch_units(organization_id, selections, nil),
         :ok <- verify_full_pallets(organization_id, units) do
      organization_id
      |> create_shipment_with_units(user, attrs, units)
      |> Publisher.manufacturer_shipment("outbound_shipment.created")
    end
  end

  @doc false
  def prepare_partner_shipment(integration, site, order, partner_id, selections) do
    organization_id = integration.organization_id

    with {:ok, units} <- resolve_dispatch_units(organization_id, selections, nil),
         :ok <- verify_full_pallets(organization_id, units) do
      changeset =
        %Shipment{
          organization_id: organization_id,
          partner_shipment_id: partner_id,
          reference: "P-" <> partner_id
        }
        |> Shipment.changeset(%{
          order_number: order.external_order_id,
          origin_gln: site.gln,
          destination_gln: order.destination_gln
        })
        |> resolve_shipment_parties(organization_id)

      insert_shipment_with_units(organization_id, changeset, units)
    end
  end

  defp create_shipment_with_units(organization_id, user, attrs, units) do
    case shipment_changeset(organization_id, user, attrs) do
      %Ecto.Changeset{valid?: false} = changeset ->
        {:error, changeset}

      changeset ->
        insert_shipment_with_units(organization_id, changeset, units)
    end
  end

  defp insert_shipment_with_units(organization_id, changeset, units) do
    Repo.transaction(fn ->
      if units == [], do: Repo.rollback(:no_ssccs)

      finish_shipment_creation(organization_id, Repo.audited_insert(changeset), units)
    end)
  end

  defp finish_shipment_creation(organization_id, insertion_result, units) do
    case insertion_result do
      {:ok, shipment} ->
        case insert_shipment_items(shipment.id, units) do
          {:ok, _items} -> get_shipment!(organization_id, shipment.id)
          {:error, reason} -> Repo.rollback(reason)
        end

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  def update_shipment_units(organization_id, id, selections) when is_list(selections) do
    Repo.transaction(fn ->
      shipment =
        Repo.one!(
          from s in Shipment,
            where: s.id == ^id and s.organization_id == ^organization_id,
            lock: "FOR UPDATE"
        )

      if shipment.status != "draft", do: Repo.rollback({:invalid_state, shipment.status})

      update_shipment_units_in_transaction(organization_id, shipment, selections)
    end)
  end

  defp update_shipment_units_in_transaction(organization_id, shipment, selections) do
    with {:ok, units} <- resolve_dispatch_units(organization_id, selections, shipment.id),
         :ok <- verify_full_pallets(organization_id, units) do
      items = Repo.all(from i in ShipmentItem, where: i.manufacturer_shipment_id == ^shipment.id)
      Enum.each(items, &Repo.audited_delete/1)
      finish_shipment_update(organization_id, shipment.id, units)
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp finish_shipment_update(organization_id, shipment_id, units) do
    case insert_shipment_items(shipment_id, units) do
      {:ok, _items} -> get_shipment!(organization_id, shipment_id)
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  def update_shipment_details(organization_id, id, attrs, selections)
      when is_list(selections) do
    Repo.transaction(fn ->
      shipment =
        Repo.one!(
          from s in Shipment,
            where: s.id == ^id and s.organization_id == ^organization_id,
            lock: "FOR UPDATE"
        )

      if shipment.status != "draft", do: Repo.rollback({:invalid_state, shipment.status})

      changeset =
        shipment
        |> Shipment.changeset(attrs)
        |> resolve_shipment_parties(organization_id)

      update_shipment_details_in_transaction(organization_id, shipment, changeset, selections)
    end)
  end

  defp update_shipment_details_in_transaction(organization_id, shipment, changeset, selections) do
    if changeset.valid? do
      with {:ok, units} <- resolve_dispatch_units(organization_id, selections, shipment.id),
           :ok <- verify_full_pallets(organization_id, units) do
        replace_shipment_items_and_update(organization_id, shipment, changeset, units)
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    else
      Repo.rollback(changeset)
    end
  end

  defp replace_shipment_items_and_update(organization_id, shipment, changeset, units) do
    items = Repo.all(from i in ShipmentItem, where: i.manufacturer_shipment_id == ^shipment.id)
    Enum.each(items, &Repo.audited_delete/1)

    case insert_shipment_items(shipment.id, units) do
      {:ok, _items} ->
        changeset
        |> Repo.audited_update!()
        |> then(&get_shipment!(organization_id, &1.id))

      {:error, reason} ->
        Repo.rollback(reason)
    end
  end

  @destination_fields ~w(destination_gln destination_company destination_address destination_city destination_country destination_contact_name destination_contact_phone)

  @doc """
  Changes where a packed shipment goes, before it is dispatched. The new
  destination is copied onto the shipment's shippers and pallets, whose labels
  print it, and the change is kept with its reason.
  """
  def change_shipment_destination(organization_id, user, id, attrs) when is_map(attrs) do
    reason = attrs |> Map.get("reason", "") |> to_string() |> String.trim()

    if reason == "" do
      {:error, :reason_required}
    else
      Repo.transaction(fn ->
        shipment =
          Repo.one!(
            from s in Shipment,
              where: s.id == ^id and s.organization_id == ^organization_id,
              lock: "FOR UPDATE"
          )

        cond do
          shipment.partner_shipment_id ->
            Repo.rollback(:partner_owned)

          shipment.status not in ["draft", "submitted"] ->
            Repo.rollback({:invalid_state, shipment.status})

          true ->
            apply_destination_change(organization_id, user, shipment, attrs, reason)
        end
      end)
    end
  end

  defp apply_destination_change(organization_id, user, shipment, attrs, reason) do
    destination =
      @destination_fields
      |> Map.new(&{&1, Map.get(attrs, &1)})

    changeset =
      shipment
      |> Shipment.changeset(destination)
      |> resolve_shipment_parties(organization_id)

    if not changeset.valid?, do: Repo.rollback(changeset)

    updated = Repo.audited_update!(changeset)

    Repo.insert!(%ShipmentDestinationChange{
      manufacturer_shipment_id: shipment.id,
      changed_by_id: user && user.id,
      from_gln: shipment.destination_gln,
      from_company: shipment.destination_company,
      to_gln: updated.destination_gln,
      to_company: updated.destination_company,
      reason: reason
    })

    copy_destination_to_units(updated)
    get_shipment!(organization_id, updated.id)
  end

  defp copy_destination_to_units(shipment) do
    to = [
      to_gln: blank_gln(shipment.destination_gln),
      to_company_name: shipment.destination_company,
      to_address: shipment.destination_address,
      to_city: shipment.destination_city,
      to_country: shipment.destination_country,
      to_contact_name: shipment.destination_contact_name,
      to_contact_phone: shipment.destination_contact_phone
    ]

    shipper_ids =
      from(i in ShipmentItem,
        where: i.manufacturer_shipment_id == ^shipment.id,
        select: i.manufacturer_shipper_sscc_id
      )

    pallet_ids =
      from(s in ShipperSscc,
        where: s.id in subquery(shipper_ids) and not is_nil(s.manufacturer_pallet_id),
        select: s.manufacturer_pallet_id
      )

    Repo.update_all(from(p in Pallet, where: p.id in subquery(pallet_ids)), set: to)
    Repo.update_all(from(s in ShipperSscc, where: s.id in subquery(shipper_ids)), set: to)
  end

  @doc "Destination changes of a shipment, newest first."
  def list_shipment_destination_changes(organization_id, shipment_id) do
    Repo.all(
      from c in ShipmentDestinationChange,
        join: s in Shipment,
        on: s.id == c.manufacturer_shipment_id,
        where: s.id == ^shipment_id and s.organization_id == ^organization_id,
        order_by: [desc: c.inserted_at, desc: c.id],
        preload: [:changed_by]
    )
  end

  def cancel_shipment(organization_id, user, id) do
    result =
      Repo.transaction(fn ->
        shipment =
          Repo.one!(
            from s in Shipment,
              where: s.id == ^id and s.organization_id == ^organization_id,
              lock: "FOR UPDATE"
          )

        if shipment.status not in ["draft", "submitted"],
          do: Repo.rollback({:invalid_state, shipment.status})

        items =
          Repo.all(from i in ShipmentItem, where: i.manufacturer_shipment_id == ^shipment.id)

        Enum.each(items, &Repo.audited_delete/1)

        shipment
        |> Ecto.Changeset.change(
          status: "cancelled",
          cancelled_at: DateTime.utc_now() |> DateTime.truncate(:second),
          cancelled_by_id: user.id
        )
        |> Repo.audited_update!()
        |> then(&get_shipment!(organization_id, &1.id))
      end)

    Publisher.manufacturer_shipment(result, "outbound_shipment.cancelled")
  end

  defp shipment_changeset(organization_id, user, attrs) do
    changeset =
      %Shipment{
        organization_id: organization_id,
        created_by_id: actor_user_id(user),
        reference: shipment_reference(),
        status: "draft"
      }
      |> Shipment.changeset(attrs)

    resolve_shipment_parties(changeset, organization_id)
  end

  defp actor_user_id(%User{id: id}), do: id
  defp actor_user_id(_user), do: nil

  defp resolve_dispatch_units(organization_id, selections, exclude_shipment_id) do
    result =
      Enum.reduce_while(selections, {:ok, []}, fn selection, {:ok, units} ->
        case expand_dispatch_selection(organization_id, selection, exclude_shipment_id) do
          {:ok, expanded} -> {:cont, {:ok, units ++ expanded}}
          {:error, errors} -> {:halt, {:error, {:ineligible, errors}}}
        end
      end)

    case result do
      {:ok, units} -> {:ok, Enum.uniq_by(units, & &1.shipper_id)}
      error -> error
    end
  end

  defp expand_dispatch_selection(organization_id, {:pallet, value}, exclude_shipment_id) do
    case parse_id(value) do
      {:ok, id} -> expand_pallet_selection(organization_id, id, exclude_shipment_id)
      {:error, reason} -> {:error, [{{:pallet, value}, reason}]}
    end
  end

  defp expand_dispatch_selection(organization_id, {:shipper, value}, exclude_shipment_id) do
    case parse_id(value) do
      {:ok, id} -> expand_shipper_selection(organization_id, id, exclude_shipment_id)
      {:error, reason} -> {:error, [{{:shipper, value}, reason}]}
    end
  end

  defp expand_dispatch_selection(organization_id, value, exclude_shipment_id)
       when is_integer(value) or is_binary(value),
       do: expand_dispatch_selection(organization_id, {:shipper, value}, exclude_shipment_id)

  defp expand_dispatch_selection(_organization_id, value, _exclude_shipment_id),
    do: {:error, [{value, :invalid_selection}]}

  defp expand_pallet_selection(organization_id, id, exclude_shipment_id) do
    case Repo.get_by(Pallet, id: id, organization_id: organization_id) do
      nil -> {:error, [{{:pallet, id}, :not_found}]}
      pallet -> finish_pallet_selection(organization_id, id, pallet, exclude_shipment_id)
    end
  end

  defp finish_pallet_selection(organization_id, id, pallet, exclude_shipment_id) do
    case unit_eligibility(organization_id, pallet, exclude_shipment_id) do
      :ok ->
        units =
          Enum.map(pallet_shippers(pallet), fn shipper ->
            %{shipper_id: shipper.id, pallet_id: pallet.id, unit: {:pallet, pallet.id}}
          end)

        {:ok, units}

      {:error, reason} ->
        {:error, [{{:pallet, id}, reason}]}
    end
  end

  defp expand_shipper_selection(organization_id, id, exclude_shipment_id) do
    case Repo.get_by(ShipperSscc, id: id, organization_id: organization_id) do
      nil ->
        {:error, [{{:shipper, id}, :unknown_shipper}]}

      shipper ->
        case unit_eligibility(organization_id, shipper, exclude_shipment_id) do
          :ok -> {:ok, [%{shipper_id: shipper.id, pallet_id: nil, unit: {:shipper, shipper.id}}]}
          {:error, reason} -> {:error, [{{:shipper, id}, reason}]}
        end
    end
  end

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(String.trim(id)) do
      {value, ""} -> {:ok, value}
      _other -> {:error, :invalid_selection}
    end
  end

  defp parse_id(_id), do: {:error, :invalid_selection}

  defp verify_full_pallets(organization_id, units) do
    pallet_ids = units |> Enum.map(& &1.pallet_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    Enum.reduce_while(pallet_ids, :ok, fn pallet_id, _acc ->
      current_ids =
        Repo.all(
          from s in ShipperSscc,
            where:
              s.organization_id == ^organization_id and
                s.manufacturer_pallet_id == ^pallet_id,
            select: s.id
        )

      selected_ids =
        units
        |> Enum.filter(&(&1.pallet_id == pallet_id))
        |> Enum.map(& &1.shipper_id)
        |> Enum.uniq()

      if Enum.sort(current_ids) == Enum.sort(selected_ids) and selected_ids != [] do
        {:cont, :ok}
      else
        {:halt, {:error, :partial_pallet}}
      end
    end)
  end

  defp insert_shipment_items(shipment_id, units) do
    Enum.reduce_while(units, {:ok, []}, fn unit, {:ok, items} ->
      changeset =
        %ShipmentItem{}
        |> ShipmentItem.changeset(%{
          manufacturer_shipment_id: shipment_id,
          manufacturer_shipper_sscc_id: unit.shipper_id
        })
        |> Ecto.Changeset.change(manufacturer_pallet_id: unit.pallet_id)

      case Repo.audited_insert(changeset) do
        {:ok, item} -> {:cont, {:ok, [item | items]}}
        {:error, _changeset} -> {:halt, {:error, {:ineligible, [{unit.unit, :on_shipment}]}}}
      end
    end)
  end

  @doc """
  Packed stock waiting to leave the plant: completed pallets, packed shippers
  not on a pallet, and completed batches that can go out whole.

  `:blocked` maps `{:pallet, id}` and `{:shipper, id}` to the reason that stock
  cannot be dispatched right now, such as `:shipper_expired`. It holds the same
  rules `dispatch_unit/4` enforces, so anything absent from it can ship.
  """
  def list_awaiting_dispatch(organization_id) when is_integer(organization_id) do
    reserved = shipment_shipper_ids(organization_id, ["draft", "submitted", "approved"])

    pallets =
      from(p in Pallet,
        where:
          p.organization_id == ^organization_id and p.status == "completed" and
            is_nil(p.shipped_at),
        order_by: [desc: p.completed_at, desc: p.id],
        preload: [shipper_ssccs: [:sscc_batches, batches: :product]]
      )
      |> Repo.all()
      |> Enum.filter(fn pallet ->
        shippers = pallet.shipper_ssccs
        shippers != [] and not Enum.any?(shippers, &MapSet.member?(reserved, &1.id))
      end)

    shippers =
      from(s in ShipperSscc,
        where:
          s.organization_id == ^organization_id and s.status == "completed" and
            is_nil(s.manufacturer_pallet_id) and is_nil(s.shipped_at),
        order_by: [desc: s.packed_at, desc: s.id],
        preload: [:sscc_batches, batches: :product]
      )
      |> Repo.all()
      |> Enum.reject(&(empty_shipper?(&1) or MapSet.member?(reserved, &1.id)))

    %{
      pallets: pallets,
      shippers: shippers,
      batches: dispatchable_batches(organization_id, pallets, shippers),
      blocked: blocked_dispatch_units(organization_id, pallets, shippers)
    }
  end

  defp blocked_dispatch_units(organization_id, pallets, loose_shippers) do
    on_shipment = shipment_shipper_ids(organization_id, ["rejected"])
    claimed = claimed_shipper_ids(organization_id)

    pallet_reasons =
      for pallet <- pallets,
          reason = Enum.find_value(pallet.shipper_ssccs, &blocked_reason(&1, on_shipment)),
          do: {{:pallet, pallet.id}, reason}

    shipper_reasons =
      for shipper <- loose_shippers,
          reason =
            blocked_reason(shipper, on_shipment) ||
              (MapSet.member?(claimed, shipper.id) && :already_claimed),
          do: {{:shipper, shipper.id}, reason}

    Map.new(pallet_reasons ++ shipper_reasons)
  end

  defp blocked_reason(shipper, on_shipment) do
    with :ok <- verify_shipper_status(shipper),
         :ok <- verify_not_empty(shipper),
         :ok <- verify_not_expired(shipper) do
      if MapSet.member?(on_shipment, shipper.id), do: :on_shipment
    else
      {:error, reason} -> reason
    end
  end

  defp claimed_shipper_ids(organization_id) do
    boxes =
      from s in PalletBoxScan,
        join: b in PalletBox,
        on: b.id == s.box_id,
        where:
          s.organization_id == ^organization_id and b.organization_id == ^organization_id and
            b.status == "draft",
        select: s.manufacturer_shipper_sscc_id

    sessions =
      from i in AggregationSessionItem,
        join: session in AggregationSession,
        on: session.id == i.manufacturer_aggregation_session_id,
        where:
          session.organization_id == ^organization_id and session.session_type == "pallet" and
            session.status not in ["completed", "cancelled"],
        select: i.manufacturer_shipper_sscc_id

    MapSet.new(Repo.all(boxes) ++ Repo.all(sessions))
  end

  defp shipment_shipper_ids(organization_id, statuses) do
    from(i in ShipmentItem,
      join: s in Shipment,
      on: s.id == i.manufacturer_shipment_id,
      where: s.organization_id == ^organization_id and s.status in ^statuses,
      select: i.manufacturer_shipper_sscc_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  defp dispatchable_batches(organization_id, pallets, loose_shippers) do
    batches =
      Repo.all(
        from b in Batch,
          where: b.organization_id == ^organization_id and b.status == "completed",
          order_by: [desc: b.updated_at, desc: b.id],
          preload: [:product]
      )

    batch_ids = Enum.map(batches, & &1.id)

    all_shippers =
      if batch_ids == [] do
        []
      else
        Repo.all(
          from s in ShipperSscc,
            left_join: sb in SsccBatch,
            on: sb.manufacturer_shipper_sscc_id == s.id,
            where:
              s.organization_id == ^organization_id and
                (s.manufacturer_batch_id in ^batch_ids or sb.manufacturer_batch_id in ^batch_ids),
            distinct: true,
            preload: [:sscc_batches, batches: :product]
        )
      end

    ready_pallets = Map.new(pallets, &{&1.id, &1})
    ready_loose = MapSet.new(loose_shippers, & &1.id)

    Enum.flat_map(batches, fn batch ->
      shippers =
        all_shippers
        |> Enum.filter(&(batch.id in shipper_batch_ids(&1)))
        |> Enum.reject(&(is_nil(&1.manufacturer_pallet_id) and empty_shipper?(&1)))

      case batch_dispatch_units(batch, shippers, ready_pallets, ready_loose) do
        {:ok, batch_pallets, batch_shippers} ->
          [%{batch: batch, pallets: batch_pallets, shippers: batch_shippers}]

        :error ->
          []
      end
    end)
  end

  defp batch_dispatch_units(_batch, [], _ready_pallets, _ready_loose), do: :error

  defp batch_dispatch_units(batch, shippers, ready_pallets, ready_loose) do
    {on_pallet, loose} = Enum.split_with(shippers, & &1.manufacturer_pallet_id)
    pallet_ids = on_pallet |> Enum.map(& &1.manufacturer_pallet_id) |> Enum.uniq()
    pallets = Enum.map(pallet_ids, &Map.get(ready_pallets, &1))

    single_batch? = fn shipper -> shipper_batch_ids(shipper) == [batch.id] end

    ok? =
      Enum.all?(shippers, single_batch?) and
        Enum.all?(loose, &MapSet.member?(ready_loose, &1.id)) and
        Enum.all?(pallets, fn
          nil -> false
          pallet -> Enum.all?(pallet.shipper_ssccs, single_batch?)
        end)

    if ok?, do: {:ok, pallets, loose}, else: :error
  end

  defp shipper_batch_ids(shipper) do
    case Enum.map(shipper.sscc_batches || [], & &1.manufacturer_batch_id) do
      [] -> Enum.reject([shipper.manufacturer_batch_id], &is_nil/1)
      ids -> ids |> Enum.uniq() |> Enum.sort()
    end
  end

  @doc """
  Ships one pallet, one loose shipper or one completed batch on its own
  shipment, dispatched straight away.
  """
  def dispatch_unit(organization_id, user, unit, attrs) when is_map(attrs) do
    fn ->
      with {:ok, selections, records} <- dispatch_unit_selections(organization_id, unit),
           {:ok, units} <- resolve_dispatch_units(organization_id, selections, nil),
           :ok <- verify_full_pallets(organization_id, units) do
        attrs =
          attrs
          |> Map.take(~w(destination_gln destination_company destination_address destination_city
                         destination_country destination_contact_name destination_contact_phone
                         order_number))
          |> Map.merge(unit_destination_attrs(records))
          |> put_recorded_order_number(records)
          |> Map.put("origin_gln", Enum.find_value(records, & &1.from_gln))

        insert_and_dispatch(organization_id, user, attrs, units)
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end
    |> Repo.transaction()
    |> broadcast_shipment_result()
  end

  defp insert_and_dispatch(organization_id, user, attrs, units) do
    with %Ecto.Changeset{valid?: true} = changeset <-
           shipment_changeset(organization_id, user, attrs),
         {:ok, shipment} <- Repo.audited_insert(changeset),
         {:ok, _items} <- insert_shipment_items(shipment.id, units) do
      shipment =
        Repo.one!(from s in Shipment, where: s.id == ^shipment.id, lock: "FOR UPDATE")

      approve_locked_shipment(shipment, actor_user_id(user), DateTime.utc_now(:second))
    else
      %Ecto.Changeset{} = changeset -> Repo.rollback(changeset)
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp dispatch_unit_selections(organization_id, {:pallet, id}) do
    case Repo.get_by(Pallet, id: id, organization_id: organization_id) do
      nil -> {:error, :not_found}
      %Pallet{shipped_at: %DateTime{}} -> {:error, :already_shipped}
      pallet -> {:ok, [{:pallet, pallet.id}], [pallet]}
    end
  end

  defp dispatch_unit_selections(organization_id, {:shipper, id}) do
    case Repo.get_by(ShipperSscc, id: id, organization_id: organization_id) do
      nil -> {:error, :not_found}
      %ShipperSscc{shipped_at: %DateTime{}} -> {:error, :already_shipped}
      shipper -> {:ok, [{:shipper, shipper.id}], [shipper]}
    end
  end

  defp dispatch_unit_selections(organization_id, {:batch, id}) do
    %{batches: batches} = list_awaiting_dispatch(organization_id)

    case Enum.find(batches, &(&1.batch.id == id)) do
      nil ->
        {:error, :batch_not_dispatchable}

      %{pallets: pallets, shippers: shippers} ->
        selections =
          Enum.map(pallets, &{:pallet, &1.id}) ++ Enum.map(shippers, &{:shipper, &1.id})

        {:ok, selections, pallets ++ shippers}
    end
  end

  defp dispatch_unit_selections(_organization_id, _unit), do: {:error, :invalid_selection}

  @doc """
  The destination recorded on a pallet or shipper when it was aggregated, as
  shipment attrs. Empty when the unit was packed without one.
  """
  def unit_destination(%{} = record) do
    if present?(record.to_gln) do
      %{"destination_gln" => record.to_gln}
      |> put_present("destination_company", record.to_company_name)
      |> put_present("order_number", record.order_number)
    else
      %{}
    end
  end

  @doc "The order number recorded on a pallet or shipper at generation, if any."
  def unit_order_number(records) when is_list(records),
    do: Enum.find_value(records, &(present?(&1.order_number) && &1.order_number))

  defp put_recorded_order_number(attrs, records) do
    case unit_order_number(records) do
      nil -> attrs
      order_number -> Map.put(attrs, "order_number", order_number)
    end
  end

  defp unit_destination_attrs(records),
    do: Enum.find_value(records, %{}, &non_empty(unit_destination(&1)))

  defp non_empty(map) when map_size(map) == 0, do: nil
  defp non_empty(map), do: map

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp put_present(map, key, value),
    do: if(present?(value), do: Map.put(map, key, value), else: map)

  def submit_shipment(organization_id, id) do
    organization_id
    |> transition_shipment(id, "draft", status: "submitted")
    |> Publisher.manufacturer_shipment("outbound_shipment.submitted")
  end

  def approve_shipment(organization_id, user, id) do
    result =
      Repo.transaction(fn -> approve_shipment_in_transaction(organization_id, user, id) end)

    broadcast_shipment_result(result)
  end

  @doc """
  Cancels a partner-owned shipment before dispatch, freeing its units for
  another shipment. Must run inside the caller's transaction.
  """
  def cancel_partner_shipment!(integration, partner_id) do
    shipment =
      Repo.one!(
        from s in Shipment,
          where:
            s.organization_id == ^integration.organization_id and
              s.partner_shipment_id == ^partner_id,
          lock: "FOR UPDATE"
      )

    if shipment.status not in ["draft", "submitted"], do: Repo.rollback(:state_conflict)

    from(i in ShipmentItem, where: i.manufacturer_shipment_id == ^shipment.id)
    |> Repo.all()
    |> Enum.each(&Repo.audited_delete/1)

    shipment
    |> Ecto.Changeset.change(status: "cancelled", cancelled_at: DateTime.utc_now(:second))
    |> Repo.audited_update!()
  end

  @doc false
  def dispatch_partner_shipment(integration, partner_id, event_time) do
    organization_id = integration.organization_id

    Repo.transaction(fn ->
      shipment =
        Repo.one!(
          from s in Shipment,
            where: s.organization_id == ^organization_id and s.partner_shipment_id == ^partner_id,
            lock: "FOR UPDATE"
        )

      approve_locked_shipment(shipment, nil, DateTime.truncate(event_time, :second))
    end)
  end

  defp approve_shipment_in_transaction(organization_id, user, id) do
    shipment =
      Repo.one!(
        from s in Shipment,
          where: s.id == ^id and s.organization_id == ^organization_id,
          lock: "FOR UPDATE"
      )

    if shipment.partner_shipment_id, do: Repo.rollback(:partner_owned)

    approve_locked_shipment(shipment, user.id, DateTime.utc_now(:second))
  end

  defp approve_locked_shipment(shipment, actor_id, shipped_at) do
    organization_id = shipment.organization_id
    ensure_shipment_approvable!(shipment)
    approval = shipment_approval_units(organization_id, shipment)

    with :ok <- verify_locked_pallets(organization_id, approval.pallets, shipment.id),
         :ok <- verify_locked_shippers(organization_id, approval.free_shippers, shipment.id),
         :ok <- verify_full_pallets(organization_id, approval.units),
         {:ok, destination} <-
           resolve_destination_for_dispatch(organization_id, shipment),
         :ok <- verify_destination_unchanged(shipment, destination) do
      result =
        dispatch_approved_shipment(
          organization_id,
          actor_id,
          shipment,
          approval,
          destination,
          shipped_at
        )

      ThamaniDawa.Notifications.event(organization_id, "dispatched", %{
        "shipment_id" => shipment.id
      })

      result
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp ensure_shipment_approvable!(shipment) do
    cond do
      shipment.status == "approved" ->
        Repo.rollback({:invalid_state, "approved"})

      shipment.status not in ["draft", "submitted"] ->
        Repo.rollback({:invalid_state, shipment.status})

      true ->
        :ok
    end
  end

  defp shipment_approval_units(organization_id, shipment) do
    shippers =
      Repo.all(
        from s in ShipperSscc,
          join: i in ShipmentItem,
          on: i.manufacturer_shipper_sscc_id == s.id,
          where:
            i.manufacturer_shipment_id == ^shipment.id and
              s.organization_id == ^organization_id,
          order_by: [asc: s.id],
          lock: "FOR UPDATE",
          preload: [:pallet]
      )

    if shippers == [], do: Repo.rollback(:no_ssccs)

    pallet_ids =
      shippers
      |> Enum.map(& &1.manufacturer_pallet_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    pallets =
      if pallet_ids == [] do
        []
      else
        Repo.all(
          from p in Pallet,
            where: p.id in ^pallet_ids and p.organization_id == ^organization_id,
            order_by: [asc: p.id],
            lock: "FOR UPDATE",
            preload: [shipper_ssccs: :pallet]
        )
      end

    units =
      Enum.map(shippers, fn shipper ->
        unit =
          if is_nil(shipper.manufacturer_pallet_id),
            do: {:shipper, shipper.id},
            else: {:pallet, shipper.manufacturer_pallet_id}

        %{shipper_id: shipper.id, pallet_id: shipper.manufacturer_pallet_id, unit: unit}
      end)

    %{
      shippers: shippers,
      pallet_ids: pallet_ids,
      pallets: pallets,
      units: units,
      free_shippers: Enum.reject(shippers, & &1.manufacturer_pallet_id)
    }
  end

  defp dispatch_approved_shipment(
         organization_id,
         actor_id,
         shipment,
         approval,
         destination,
         shipped_at
       ) do
    shipment =
      shipment
      |> Ecto.Changeset.change(
        status: "approved",
        shipped_at: shipped_at,
        shipped_by_id: actor_id
      )
      |> Repo.audited_update!()

    shipper_ids = Enum.map(approval.shippers, & &1.id)

    Repo.update_all(
      from(s in ShipperSscc,
        where: s.organization_id == ^organization_id and s.id in ^shipper_ids
      ),
      set: [
        status: "in_transit",
        shipped_at: shipped_at,
        manufacturer_shipment_id: shipment.id,
        updated_at: shipped_at
      ]
    )

    if approval.pallet_ids != [] do
      Repo.update_all(
        from(p in Pallet,
          where: p.organization_id == ^organization_id and p.id in ^approval.pallet_ids
        ),
        set: [
          status: "in_transit",
          shipped_at: shipped_at,
          manufacturer_shipment_id: shipment.id,
          updated_at: shipped_at
        ]
      )
    end

    shipping_units = approval.pallets ++ approval.free_shippers
    shipping_ssccs = shipping_units |> Enum.map(& &1.code) |> Enum.uniq()

    ship_result =
      Epcis.record_manufacturer_ship(
        organization_id,
        shipment.id,
        shipping_ssccs,
        shipment.origin_gln,
        shipment.destination_gln,
        shipment.order_number,
        shipped_at,
        destination.owning_party_gln
      )

    ensure_epcis_recorded!(ship_result)

    get_shipment!(organization_id, shipment.id)
  end

  defp broadcast_shipment_result({:ok, shipment} = result) do
    Publisher.manufacturer_shipment(result, "outbound_shipment.dispatched")

    Phoenix.PubSub.broadcast(
      ThamaniDawa.PubSub,
      topic(shipment.organization_id),
      {:manufacturer_shipment, :dispatched, shipment.id}
    )

    if shipment.destination_organization_id do
      Phoenix.PubSub.broadcast(
        ThamaniDawa.PubSub,
        incoming_topic(shipment.destination_organization_id),
        {:manufacturer_incoming_shipment, :dispatched, shipment.id}
      )
    end

    {:ok, shipment}
  end

  defp broadcast_shipment_result(error), do: error

  defp verify_locked_pallets(organization_id, pallets, exclude_shipment_id) do
    Enum.reduce_while(pallets, :ok, fn pallet, _acc ->
      case unit_eligibility(organization_id, pallet, exclude_shipment_id) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp verify_locked_shippers(organization_id, shippers, exclude_shipment_id) do
    Enum.reduce_while(shippers, :ok, fn shipper, _acc ->
      case unit_eligibility(organization_id, shipper, exclude_shipment_id) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp verify_destination_unchanged(shipment, destination) do
    if shipment.destination_site_id == destination.site_id and
         shipment.destination_organization_id == destination.organization_id and
         shipment.transfer_kind == destination.transfer_kind do
      :ok
    else
      {:error, :destination_changed}
    end
  end

  defp transition_shipment(organization_id, id, expected_status, changes) do
    Repo.transaction(fn ->
      shipment =
        Repo.one!(
          from s in Shipment,
            where: s.id == ^id and s.organization_id == ^organization_id,
            lock: "FOR UPDATE"
        )

      if shipment.status != expected_status,
        do: Repo.rollback({:invalid_state, shipment.status})

      shipment
      |> Ecto.Changeset.change(changes)
      |> Repo.audited_update!()
      |> then(&get_shipment!(organization_id, &1.id))
    end)
  end

  defp resolve_shipment_parties(%Ecto.Changeset{valid?: false} = changeset, _organization_id),
    do: changeset

  defp resolve_shipment_parties(changeset, organization_id) do
    resolve_gln_shipment_parties(changeset, organization_id)
  end

  defp resolve_gln_shipment_parties(changeset, organization_id) do
    origin_gln = Ecto.Changeset.get_field(changeset, :origin_gln)
    destination_gln = Ecto.Changeset.get_field(changeset, :destination_gln)

    with {:ok, origin} <- GlnLookup.resolve_origin(organization_id, origin_gln),
         {:ok, destination} <- resolve_destination_attrs(organization_id, destination_gln) do
      changeset
      |> Ecto.Changeset.change(%{
        origin_company: origin.company,
        origin_address: origin.address,
        destination_company: destination.company,
        destination_address: destination.address,
        destination_site_id: destination.site_id,
        destination_organization_id: destination.organization_id,
        transfer_kind: destination.transfer_kind
      })
      |> apply_default_order_number()
      |> Shipment.validate_order_number()
    else
      {:error, _reason} ->
        if GlnLookup.resolve_origin(organization_id, origin_gln) == {:error, :not_found} do
          Ecto.Changeset.add_error(changeset, :origin_gln, "could not be verified")
        else
          Ecto.Changeset.add_error(changeset, :destination_gln, "could not be verified")
        end
    end
  end

  defp resolve_destination_for_dispatch(
         _organization_id,
         %Shipment{destination_gln: gln}
       )
       when gln in [nil, ""] do
    {:error, :destination_unresolved}
  end

  defp resolve_destination_for_dispatch(organization_id, shipment) do
    case resolve_destination_attrs(organization_id, shipment.destination_gln) do
      {:ok, destination} -> {:ok, destination}
      {:error, _reason} -> {:error, :destination_unresolved}
    end
  end

  defp resolve_destination_attrs(organization_id, gln) do
    with {:ok, party} <- resolve_destination_party(organization_id, gln),
         {:ok, attrs} <- destination_party_attrs(organization_id, party) do
      {:ok,
       Map.merge(
         %{
           gln: gln,
           company: party.company,
           address: party.address,
           owning_party_gln: party.gln
         },
         attrs
       )}
    end
  end

  defp resolve_destination_party(organization_id, gln) do
    # Own premises are unique platform-wide; a contract site is only
    # unique within its brand owner, so resolve it within this org.
    site =
      Repo.one(
        from s in Site,
          where:
            s.gln == ^gln and s.is_active and
              (is_nil(s.contract_manufacturer_id) or s.organization_id == ^organization_id),
          order_by: [asc_nulls_first: s.contract_manufacturer_id],
          limit: 1
      )

    case site do
      %Site{} = site ->
        {:ok,
         %{gln: gln, company: site.name, address: site.address, po_box: nil, site_id: site.id}}

      nil ->
        GlnLookup.resolve_destination(Organizations.gs1_api_key(organization_id), gln)
    end
  end

  defp destination_party_attrs(_organization_id, %{site_id: nil}),
    do: {:ok, %{site_id: nil, organization_id: nil, transfer_kind: "external"}}

  defp destination_party_attrs(organization_id, %{site_id: site_id, gln: gln}) do
    case Repo.get(Site, site_id) do
      %Site{is_active: true, organization_id: site_organization_id} ->
        transfer_kind =
          if site_organization_id == organization_id, do: "own_site", else: "external"

        {:ok,
         %{
           site_id: site_id,
           organization_id: site_organization_id,
           transfer_kind: transfer_kind,
           owning_party_gln: destination_owning_party_gln(site_organization_id, gln)
         }}

      _other ->
        {:error, :not_found}
    end
  end

  defp destination_owning_party_gln(organization_id, fallback_gln) do
    case Repo.get(Organization, organization_id) do
      %Organization{gln: gln} when is_binary(gln) and gln != "" -> gln
      _other -> fallback_gln
    end
  end

  defp apply_default_order_number(changeset) do
    order_number = Ecto.Changeset.get_field(changeset, :order_number)

    if Ecto.Changeset.get_field(changeset, :transfer_kind) != "external" and
         blank_shipment_value?(order_number) do
      Ecto.Changeset.change(changeset,
        order_number: Ecto.Changeset.get_field(changeset, :reference)
      )
    else
      changeset
    end
  end

  defp blank_shipment_value?(nil), do: true
  defp blank_shipment_value?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank_shipment_value?(_value), do: false

  defp shipment_reference,
    do: "MSH-" <> Base.encode32(:crypto.strong_rand_bytes(5), padding: false)

  # Aggregations

  @aggregation_page_size 20

  @doc "Lists an organization's shipper SSCCs for the aggregation form's picker."
  def available_ssccs_for_aggregation(organization_id) do
    Repo.all(
      from s in ShipperSscc,
        where: s.organization_id == ^organization_id,
        order_by: [desc: s.inserted_at, desc: s.id],
        preload: [:batches]
    )
  end

  @doc """
  Classifies a scanned serial against an SSCC without writing anything:
  `"unknown_serial"`, `"wrong_batch"`, `"not_available"`,
  `"already_aggregated"` or `"ok"`, paired with the serial record when one
  exists.
  """
  def classify_serial(organization_id, %ShipperSscc{} = sscc, serial_string) do
    serial_value = serial_string |> to_string() |> String.trim()

    case Repo.get_by(Serial, organization_id: organization_id, serial: serial_value) do
      nil ->
        {"unknown_serial", nil}

      serial ->
        batch_ids =
          Repo.all(
            from sb in SsccBatch,
              where: sb.manufacturer_shipper_sscc_id == ^sscc.id,
              select: sb.manufacturer_batch_id
          )

        cond do
          serial.status != "available" ->
            {"not_available", serial}

          serial.manufacturer_batch_id not in batch_ids ->
            {"wrong_batch", serial}

          serial.manufacturer_shipper_sscc_id &&
              serial.manufacturer_shipper_sscc_id != sscc.id ->
            {"already_aggregated", serial}

          true ->
            {"ok", serial}
        end
    end
  end

  @doc "One filtered, searched, paginated page of an organization's aggregations."
  def list_aggregations(organization_id, opts \\ %{}) do
    query =
      from(a in Aggregation, where: a.organization_id == ^organization_id)
      |> filter_aggregation_status(opts[:status])
      |> search_aggregations(opts[:search])

    total_entries = Repo.aggregate(query, :count, :id)
    total_pages = max(ceil(total_entries / @aggregation_page_size), 1)
    page_number = min(max(opts[:page] || 1, 1), total_pages)

    item_counts =
      from i in AggregationItem,
        where: i.manufacturer_aggregation_id == parent_as(:agg).id,
        select: count(i.id)

    entries =
      Repo.all(
        from a in query,
          as: :agg,
          order_by: [desc: a.updated_at, desc: a.id],
          limit: @aggregation_page_size,
          offset: ^((page_number - 1) * @aggregation_page_size),
          select_merge: %{item_count: subquery(item_counts)},
          preload: [:shipper_sscc, :created_by]
      )

    %{
      entries: entries,
      page_number: page_number,
      page_size: @aggregation_page_size,
      total_pages: total_pages,
      total_entries: total_entries
    }
  end

  defp filter_aggregation_status(query, status)
       when status in ~w(draft submitted approved rejected),
       do: where(query, [a], a.status == ^status)

  defp filter_aggregation_status(query, _status), do: query

  defp search_aggregations(query, term) when term in [nil, ""], do: query

  defp search_aggregations(query, term) do
    pattern = "%#{String.replace(String.trim(term), ["%", "_"], "")}%"
    where(query, [a], ilike(a.reference, ^pattern))
  end

  @doc "Fetches an aggregation scoped to the organization, ready for review."
  def get_aggregation!(organization_id, id) do
    Aggregation
    |> Repo.get_by!(id: id, organization_id: organization_id)
    |> Repo.preload(
      shipper_sscc: :batches,
      items: [],
      created_by: [],
      approved_by: [],
      rejected_by: []
    )
  end

  def change_aggregation(aggregation \\ %Aggregation{}, attrs \\ %{}),
    do: Aggregation.changeset(aggregation, attrs)

  @doc "Creates a draft aggregation targeting an existing shipper SSCC."
  def create_aggregation(organization_id, user, sscc_id) do
    case parse_id(sscc_id) do
      {:ok, id} ->
        %Aggregation{organization_id: organization_id, created_by_id: user.id}
        |> Aggregation.changeset(%{
          reference: aggregation_reference(),
          status: "draft",
          manufacturer_shipper_sscc_id: id
        })
        |> Repo.insert()

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Scans one serial into an aggregation — the seam the mobile API will call.
  The SSCC is resolved from the aggregation, the serial is classified, and
  the resulting item is recorded even when its validation status is not
  `"ok"`, so an operator can see and correct it on review.
  """
  def scan_aggregation_item(organization_id, %Aggregation{} = aggregation, raw_or_serial) do
    sscc =
      Repo.get_by!(ShipperSscc,
        id: aggregation.manufacturer_shipper_sscc_id,
        organization_id: organization_id
      )

    {status, serial_record} = classify_serial(organization_id, sscc, raw_or_serial)
    serial_value = raw_or_serial |> to_string() |> String.trim()

    %AggregationItem{organization_id: organization_id}
    |> AggregationItem.changeset(%{
      manufacturer_aggregation_id: aggregation.id,
      manufacturer_serial_id: serial_record && serial_record.id,
      raw_data_matrix: to_string(raw_or_serial),
      serial: serial_value,
      gtin: sscc.gtin,
      validation_status: status,
      scanned_at: now()
    })
    |> Repo.insert()
  end

  @doc "Creates a draft, scans the given serial strings, then submits it for review."
  def create_submitted_aggregation(organization_id, user, sscc_id, serial_strings) do
    Repo.transaction(fn ->
      case create_aggregation(organization_id, user, sscc_id) do
        {:ok, aggregation} ->
          scan_all!(organization_id, aggregation, serial_strings)
          mark_submitted!(organization_id, aggregation)

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
  end

  defp scan_all!(organization_id, aggregation, serial_strings) do
    Enum.each(serial_strings, &scan_one!(organization_id, aggregation, &1))
  end

  defp scan_one!(organization_id, aggregation, serial) do
    case scan_aggregation_item(organization_id, aggregation, serial) do
      {:ok, _item} -> :ok
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp mark_submitted!(organization_id, aggregation) do
    aggregation
    |> Ecto.Changeset.change(status: "submitted", submitted_at: now())
    |> Repo.update!()
    |> then(&get_aggregation!(organization_id, &1.id))
  end

  @doc "Moves a draft aggregation to submitted under a row lock."
  def submit_aggregation(organization_id, id) do
    Repo.transaction(fn ->
      aggregation =
        Repo.one!(
          from a in Aggregation,
            where: a.id == ^id and a.organization_id == ^organization_id,
            lock: "FOR UPDATE"
        )

      if aggregation.status != "draft",
        do: Repo.rollback({:invalid_state, aggregation.status})

      aggregation
      |> Ecto.Changeset.change(status: "submitted", submitted_at: now())
      |> Repo.update!()
      |> then(&get_aggregation!(organization_id, &1.id))
    end)
  end

  @doc """
  Approves a submitted aggregation: re-classifies every item, checks the
  target SSCC's capacity, commits the serial-to-SSCC linkage, and enqueues
  the manufacturer EPCIS Pack event.
  """
  def approve_aggregation(organization_id, user, id) do
    Repo.transaction(fn ->
      aggregation = locked_aggregation!(organization_id, id)
      ensure_aggregation_submitted!(aggregation)

      sscc = aggregation.shipper_sscc
      ensure_aggregation_batch_open!(sscc)

      serial_records = classified_aggregation_serials(organization_id, sscc, aggregation.items)
      ensure_aggregation_capacity!(organization_id, sscc, serial_records)
      link_aggregation_serials(organization_id, sscc, serial_records)

      product = aggregation_product(organization_id, sscc, serial_records)
      ensure_aggregation_product!(product)
      record_aggregation_pack(organization_id, product, sscc, serial_records)

      approve_aggregation_record(organization_id, user, aggregation)
    end)
  end

  defp locked_aggregation!(organization_id, id) do
    Repo.one!(
      from a in Aggregation,
        where: a.id == ^id and a.organization_id == ^organization_id,
        lock: "FOR UPDATE",
        preload: [items: [], shipper_sscc: :batches]
    )
  end

  defp ensure_aggregation_submitted!(aggregation) do
    if aggregation.status != "submitted",
      do: Repo.rollback({:invalid_state, aggregation.status}),
      else: :ok
  end

  defp ensure_aggregation_batch_open!(sscc) do
    batch_completed =
      Enum.any?(sscc.batches || [], &batch_completed?/1) or
        Repo.exists?(
          from b in Batch,
            join: sb in SsccBatch,
            on: sb.manufacturer_batch_id == b.id,
            where:
              sb.manufacturer_shipper_sscc_id == ^sscc.id and
                not is_nil(b.manufacturing_completed_at)
        )

    if batch_completed, do: Repo.rollback(:batch_completed), else: :ok
  end

  defp classified_aggregation_serials(organization_id, sscc, items) do
    classified =
      Enum.map(items, fn item ->
        {item, classify_serial(organization_id, sscc, item.serial)}
      end)

    ensure_aggregation_serials_available!(classified)

    invalid = for {item, {status, _serial}} <- classified, status != "ok", do: item
    if invalid != [], do: Repo.rollback({:invalid, invalid})

    Enum.map(classified, fn {_item, {_status, serial}} -> serial end)
  end

  defp ensure_aggregation_serials_available!(classified) do
    unavailable? =
      Enum.any?(classified, fn {_item, {status, _serial}} -> status == "not_available" end)

    if unavailable?, do: Repo.rollback(:serial_not_available), else: :ok
  end

  defp ensure_aggregation_capacity!(organization_id, sscc, serial_records) do
    adding = length(serial_records)

    linked =
      Repo.aggregate(
        from(s in Serial,
          where:
            s.organization_id == ^organization_id and
              s.manufacturer_shipper_sscc_id == ^sscc.id
        ),
        :count,
        :id
      )

    capacity = sscc.count_of_trade_items || 0

    if linked + adding > capacity do
      Repo.rollback({:over_capacity, %{capacity: capacity, linked: linked, adding: adding}})
    else
      :ok
    end
  end

  defp link_aggregation_serials(organization_id, sscc, serial_records) do
    serial_ids = Enum.map(serial_records, & &1.id)

    Repo.update_all(
      from(s in Serial,
        where:
          s.organization_id == ^organization_id and s.id in ^serial_ids and
            s.status == "available" and is_nil(s.manufacturer_shipper_sscc_id)
      ),
      set: [manufacturer_shipper_sscc_id: sscc.id]
    )

    serial_records
    |> Enum.frequencies_by(& &1.manufacturer_batch_id)
    |> Enum.each(fn {batch_id, n} -> bump_packed_count(batch_id, n) end)
  end

  defp ensure_aggregation_product!(product) do
    if is_nil(product), do: Repo.rollback(:missing_product), else: :ok
  end

  defp record_aggregation_pack(organization_id, product, sscc, serial_records) do
    pack_result =
      Epcis.record_manufacturer_serial_pack(
        organization_id,
        product,
        sscc,
        serial_records,
        sscc.from_gln
      )

    ensure_epcis_recorded!(pack_result)
  end

  defp approve_aggregation_record(organization_id, user, aggregation) do
    aggregation
    |> Ecto.Changeset.change(
      status: "approved",
      approved_at: now(),
      approved_by_id: user.id
    )
    |> Repo.update!()
    |> then(&get_aggregation!(organization_id, &1.id))
  end

  @doc "Rejects a submitted aggregation with a reason."
  def reject_aggregation(organization_id, user, id, reason) do
    reason = String.trim(reason || "")

    Repo.transaction(fn ->
      aggregation =
        Repo.one!(
          from a in Aggregation,
            where: a.id == ^id and a.organization_id == ^organization_id,
            lock: "FOR UPDATE"
        )

      if aggregation.status != "submitted",
        do: Repo.rollback({:invalid_state, aggregation.status})

      aggregation
      |> Ecto.Changeset.change(
        status: "rejected",
        rejection_reason: reason,
        rejected_at: now(),
        rejected_by_id: user.id
      )
      |> Repo.update!()
      |> then(&get_aggregation!(organization_id, &1.id))
    end)
  end

  defp aggregation_product(organization_id, sscc, serial_records) do
    Repo.get_by(Product, organization_id: organization_id, gtin: sscc.gtin) ||
      Enum.find_value(serial_records, fn serial ->
        Repo.get_by(Product, organization_id: organization_id, id: serial.manufacturer_product_id)
      end)
  end

  defp aggregation_reference,
    do: "MAG-" <> Base.encode32(:crypto.strong_rand_bytes(5), padding: false)

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  # Dashboard

  @doc "Products/batches/serials/pallets/SSCCs counts for an organization's dashboard."
  def dashboard_counts(organization_id) do
    %{
      products: count(Product, organization_id),
      batches: count(Batch, organization_id),
      serials: count_serial_rows(organization_id),
      pallets: count(Pallet, organization_id),
      ssccs: count(ShipperSscc, organization_id)
    }
  end

  @doc """
  Data for the manufacturer dashboard (Doop ssU7S65tZF): the latest batches
  with their serial counts ("Recent serial jobs"), unfinished packing work,
  the pallets and loose shippers a new shipment would accept, and shipments
  dispatched in the last 7 days.
  """
  def dashboard_summary(organization_id, limit \\ 5) do
    recent_jobs =
      organization_id
      |> recent_batch_jobs(limit)
      |> fill_serial_counts(organization_id)

    ready = count_dispatchable_units(organization_id)
    open_packing = count_open_packing(organization_id)
    cutoff = recent_dispatch_cutoff()
    shipments = where(Shipment, [s], s.organization_id == ^organization_id)
    shipped = shipments |> filter_shipped_since(cutoff) |> Repo.aggregate(:count)

    awaiting_dispatch =
      shipments |> where([s], s.status in ["draft", "submitted"]) |> Repo.aggregate(:count)

    %{
      recent_jobs: recent_jobs,
      open_packing: open_packing,
      packing_total: open_packing + count_finished_packing(organization_id, cutoff),
      ready_pallets: ready.pallets,
      ready_shippers: ready.shippers,
      unshipped_units: count_unshipped_units(organization_id),
      shipped_last_7_days: shipped,
      dispatch_total: shipped + awaiting_dispatch
    }
  end

  @doc """
  Chart data for the manufacturer dashboard: serials, SSCCs and shipments
  dispatched per day over the last `days` days (oldest first, every day
  present), shipments by status, and the products with the most serials.
  """
  def dashboard_trends(organization_id, days \\ 30, today \\ Date.utc_today()) do
    first = Date.add(today, -(days - 1))
    since = DateTime.new!(first, ~T[00:00:00], "Etc/UTC")

    serials =
      daily_counts(
        from(s in Serial, where: s.organization_id == ^organization_id),
        :inserted_at,
        since
      )

    ssccs =
      daily_counts(
        from(s in ShipperSscc, where: s.organization_id == ^organization_id),
        :inserted_at,
        since
      )

    shipped =
      daily_counts(
        from(s in Shipment, where: s.organization_id == ^organization_id),
        :shipped_at,
        since
      )

    daily =
      Enum.map(Date.range(first, today), fn date ->
        %{
          date: date,
          serials: Map.get(serials, date, 0),
          ssccs: Map.get(ssccs, date, 0),
          shipped: Map.get(shipped, date, 0)
        }
      end)

    status_rows =
      Repo.all(
        from s in Shipment,
          where: s.organization_id == ^organization_id,
          group_by: s.status,
          select: {s.status, count(s.id)}
      )

    shipment_statuses = Map.new(status_rows)

    top_products =
      Repo.all(
        from s in Serial,
          join: b in Batch,
          on: b.id == s.manufacturer_batch_id,
          join: p in assoc(b, :product),
          where: s.organization_id == ^organization_id,
          group_by: [p.id, p.name, p.gtin],
          order_by: [desc: count(s.id)],
          limit: 6,
          select: %{name: p.name, gtin: p.gtin, serials: count(s.id)}
      )

    %{daily: daily, shipment_statuses: shipment_statuses, top_products: top_products}
  end

  defp daily_counts(query, field, since) do
    query
    |> where([r], field(r, ^field) >= ^since)
    |> group_by([r], fragment("(?)::date", field(r, ^field)))
    |> select([r], {fragment("(?)::date", field(r, ^field)), count(r.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "The earliest dispatch time counted as being in the last 7 days."
  def recent_dispatch_cutoff, do: DateTime.add(DateTime.utc_now(:second), -7, :day)

  defp recent_batch_jobs(organization_id, limit) do
    Repo.all(
      from b in Batch,
        join: p in assoc(b, :product),
        where: b.organization_id == ^organization_id,
        order_by: [desc: b.inserted_at, desc: b.id],
        limit: ^limit,
        select: %{
          batch_id: b.id,
          batch_no: b.batch_no,
          product_id: p.id,
          product_name: p.name,
          gtin: p.gtin,
          serials: b.issued_count
        }
    )
  end

  @doc """
  One page of the batches this organization has issued serials for, with
  serial and packed counts per batch.

  Options: `:page`, `:per_page`, `:search` (product name, GTIN or batch
  number), `:expiry` (`"expired"`, `"expiring"` within 90 days, or `"valid"`),
  `:packing` (`"unpacked"`, `"partial"`, `"packed"`) and `:sort` (`"newest"`,
  `"oldest"`, `"serials"`, `"expiry"`).
  """
  def page_serialised_batches(organization_id, opts \\ []) do
    per_page = Keyword.get(opts, :per_page, 20)
    requested = max(Keyword.get(opts, :page, 1), 1)
    today = Keyword.get(opts, :today, Date.utc_today())

    counts =
      from s in Serial,
        where: s.organization_id == ^organization_id,
        group_by: s.manufacturer_batch_id,
        select: %{
          batch_id: s.manufacturer_batch_id,
          issued: count(s.id),
          packed: filter(count(s.id), not is_nil(s.manufacturer_shipper_sscc_id)),
          last_issued_at: max(s.inserted_at)
        }

    query =
      from(b in Batch,
        join: p in assoc(b, :product),
        join: c in subquery(counts),
        on: c.batch_id == b.id,
        as: :counts,
        where: b.organization_id == ^organization_id
      )
      |> filter_serialised_search(Keyword.get(opts, :search, ""))
      |> filter_serialised_expiry(Keyword.get(opts, :expiry, ""), today)
      |> filter_serialised_packing(Keyword.get(opts, :packing, ""))

    total = Repo.aggregate(query, :count)
    total_pages = max(ceil(total / per_page), 1)
    page = min(requested, total_pages)

    entries =
      query
      |> sort_serialised_batches(Keyword.get(opts, :sort, "newest"))
      |> limit(^per_page)
      |> offset(^((page - 1) * per_page))
      |> select([b, p, c], %{
        batch_id: b.id,
        batch_no: b.batch_no,
        production_date: b.production_date,
        expiry_date: b.expiry_date,
        status: b.status,
        product_id: p.id,
        product_name: p.name,
        gtin: p.gtin,
        serials: c.issued,
        packed: c.packed,
        last_issued_at: c.last_issued_at
      })
      |> Repo.all()

    %{
      entries: entries,
      page_number: page,
      page_size: per_page,
      total_entries: total,
      total_pages: total_pages
    }
  end

  defp filter_serialised_search(query, search) do
    case String.trim(search || "") do
      "" ->
        query

      term ->
        like = "%" <> String.replace(term, ~w(\\ % _), &("\\" <> &1)) <> "%"

        where(
          query,
          [b, p],
          ilike(b.batch_no, ^like) or ilike(p.name, ^like) or ilike(p.gtin, ^like)
        )
    end
  end

  defp filter_serialised_expiry(query, "expired", today),
    do: where(query, [b], b.expiry_date < ^today)

  defp filter_serialised_expiry(query, "expiring", today),
    do: where(query, [b], b.expiry_date >= ^today and b.expiry_date <= ^Date.add(today, 90))

  defp filter_serialised_expiry(query, "valid", today),
    do: where(query, [b], is_nil(b.expiry_date) or b.expiry_date >= ^today)

  defp filter_serialised_expiry(query, _expiry, _today), do: query

  defp filter_serialised_packing(query, "unpacked"),
    do: where(query, [counts: c], c.packed == 0)

  defp filter_serialised_packing(query, "partial"),
    do: where(query, [counts: c], c.packed > 0 and c.packed < c.issued)

  defp filter_serialised_packing(query, "packed"),
    do: where(query, [counts: c], c.packed == c.issued)

  defp filter_serialised_packing(query, _packing), do: query

  defp sort_serialised_batches(query, "oldest"),
    do: order_by(query, [b, counts: c], asc: c.last_issued_at, asc: b.id)

  defp sort_serialised_batches(query, "serials"),
    do: order_by(query, [b, counts: c], desc: c.issued, desc: b.id)

  defp sort_serialised_batches(query, "expiry"),
    do: order_by(query, [b], asc_nulls_last: b.expiry_date, desc: b.id)

  defp sort_serialised_batches(query, _newest),
    do: order_by(query, [b, counts: c], desc: c.last_issued_at, desc: b.id)

  defp fill_serial_counts(jobs, organization_id) do
    counts = serial_progress_counts(organization_id, Enum.map(jobs, & &1.batch_id))

    Enum.map(jobs, fn job ->
      issued = counts |> Map.get(job.batch_id, %{issued: 0}) |> Map.fetch!(:issued)
      %{job | serials: issued}
    end)
  end

  @doc "Serials this organization issued in Thamani Dawa on or after `since`."
  def count_serials_issued_since(organization_id, %Date{} = since) do
    from_time = DateTime.new!(since, ~T[00:00:00], "Etc/UTC")

    Serial
    |> where([s], s.organization_id == ^organization_id and s.inserted_at >= ^from_time)
    |> Repo.aggregate(:count)
  end

  @doc """
  Serials and SSCCs this organization issued in Thamani Dawa on or after
  `since`, one row per product with the number of batches involved, most
  serials first.
  """
  def issuance_by_product_since(organization_id, %Date{} = since) do
    from_time = DateTime.new!(since, ~T[00:00:00], "Etc/UTC")

    serials =
      from s in Serial,
        where: s.organization_id == ^organization_id and s.inserted_at >= ^from_time,
        select: %{batch_id: s.manufacturer_batch_id, serials: 1, ssccs: 0}

    ssccs =
      from c in ShipperSscc,
        where: c.organization_id == ^organization_id and c.inserted_at >= ^from_time,
        select: %{batch_id: c.manufacturer_batch_id, serials: 0, ssccs: 1}

    issued = union_all(serials, ^ssccs)

    from(i in subquery(issued),
      join: b in Batch,
      on: b.id == i.batch_id,
      join: p in assoc(b, :product),
      where: b.organization_id == ^organization_id,
      group_by: [p.id, p.name, p.gtin],
      order_by: [desc: sum(i.serials), desc: sum(i.ssccs), asc: p.name],
      select: %{
        product_id: p.id,
        name: p.name,
        gtin: p.gtin,
        batches: count(b.id, :distinct),
        serials: type(sum(i.serials), :integer),
        ssccs: type(sum(i.ssccs), :integer)
      }
    )
    |> Repo.all()
  end

  defp count_serial_rows(organization_id) do
    Serial
    |> where([s], s.organization_id == ^organization_id)
    |> Repo.aggregate(:count)
  end

  defp count_finished_packing(organization_id, cutoff) do
    sessions =
      from s in AggregationSession,
        where:
          s.organization_id == ^organization_id and s.status == "completed" and
            s.completed_at >= ^cutoff

    pack_boxes =
      from box in PackBox,
        where:
          box.organization_id == ^organization_id and box.status == "saved" and
            box.updated_at >= ^cutoff

    pallet_boxes =
      from box in PalletBox,
        where:
          box.organization_id == ^organization_id and box.status == "saved" and
            box.updated_at >= ^cutoff

    Enum.sum(Enum.map([sessions, pack_boxes, pallet_boxes], &Repo.aggregate(&1, :count)))
  end

  defp count_unshipped_units(organization_id) do
    pallets =
      from p in Pallet,
        as: :pallet,
        where: p.organization_id == ^organization_id and p.status == "completed",
        where:
          exists(from s in ShipperSscc, where: s.manufacturer_pallet_id == parent_as(:pallet).id)

    loose_shippers =
      from s in ShipperSscc,
        where:
          s.organization_id == ^organization_id and s.status == "completed" and
            is_nil(s.manufacturer_pallet_id),
        where: coalesce(s.count_of_trade_items, 0) > 0 or s.packed_serials != []

    Repo.aggregate(pallets, :count) + Repo.aggregate(loose_shippers, :count)
  end

  defp count_open_packing(organization_id) do
    sessions =
      from s in AggregationSession,
        where:
          s.organization_id == ^organization_id and
            s.status not in ["completed", "cancelled"]

    pack_boxes =
      from box in PackBox,
        join: scan in PackBoxScan,
        on: scan.box_id == box.id,
        where: box.organization_id == ^organization_id and box.status == "draft"

    pallet_boxes =
      from box in PalletBox,
        join: scan in PalletBoxScan,
        on: scan.box_id == box.id,
        where: box.organization_id == ^organization_id and box.status == "draft"

    Repo.aggregate(sessions, :count) + count_distinct_boxes(pack_boxes) +
      count_distinct_boxes(pallet_boxes)
  end

  defp count_distinct_boxes(query) do
    query |> distinct(true) |> select([box], box.id) |> subquery() |> Repo.aggregate(:count)
  end

  defp count(schema, organization_id) do
    Repo.aggregate(from(r in schema, where: r.organization_id == ^organization_id), :count)
  end

  defp parse_date(%Date{} = date), do: date

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _error -> nil
    end
  end

  defp parse_date(_value), do: nil
end
