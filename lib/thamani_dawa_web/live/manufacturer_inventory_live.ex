defmodule ThamaniDawaWeb.ManufacturerInventoryLive do
  @moduledoc """
  Manufacturer inventory overview: batches, shippers, and pallets with
  operational counts and status.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DistributorPagination
  alias ThamaniDawaWeb.TimeFormat

  @batch_sorts ~w(newest oldest expiry_soonest expiry_latest)
  @pallet_sorts ~w(newest oldest)
  @batch_statuses ~w(all generating ready_to_pack packing ready_to_complete completed needs_attention)

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Inventory")
     |> assign(:batch_rows, nil)
     |> assign(:shipper_rows, nil)
     |> assign(:pallet_rows, nil)
     |> assign(:summary, %{batches: 0, generated_serials: 0, shippers: 0, pallets: 0})
     |> assign(:tab, "batches")
     |> assign(:search, "")
     |> assign(:status_filter, "all")
     |> assign(:sort, "newest")
     |> assign(:page_info, empty_page(1))
     |> assign(:visible_rows, [])}
  end

  def handle_params(params, _url, socket) do
    tab = normalize_tab(params["tab"])
    search = params["q"] || ""
    status_filter = normalize_batch_status(params["status"])
    sort = normalize_sort(tab, params["sort"])

    socket =
      socket
      |> assign(:tab, tab)
      |> assign(:search, search)
      |> assign(:status_filter, if(tab == "batches", do: status_filter, else: "all"))
      |> assign(:sort, sort)
      |> ensure_inventory()

    {:noreply, paginate(socket, DistributorPagination.page_number(params))}
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, push_patch(socket, to: inventory_path(socket.assigns, %{q: search}))}
  end

  def handle_event("set_filter", %{"field" => "status", "value" => value}, socket) do
    {:noreply, push_patch(socket, to: inventory_path(socket.assigns, %{status: value}))}
  end

  def handle_event("set_filter", %{"field" => "sort", "value" => value}, socket) do
    {:noreply, push_patch(socket, to: inventory_path(socket.assigns, %{sort: value}))}
  end

  def handle_event("set_filter", _params, socket), do: {:noreply, socket}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/inventory"}
      crumb="Inventory"
    >
      <.td_list_page
        title="Inventory"
        subtitle="Track batches, shippers, and pallets across your manufacturing inventory."
      >
        <:tabs>
          <.td_tab
            id="inventory-batches-tab"
            label="Batches"
            count={@summary.batches}
            active={@tab == "batches"}
            patch={inventory_path(assigns, %{tab: "batches"})}
          />
          <.td_tab
            id="inventory-shippers-tab"
            label="Shippers"
            count={@summary.shippers}
            active={@tab == "shippers"}
            patch={inventory_path(assigns, %{tab: "shippers"})}
          />
          <.td_tab
            id="inventory-pallets-tab"
            label="Pallets"
            count={@summary.pallets}
            active={@tab == "pallets"}
            patch={inventory_path(assigns, %{tab: "pallets"})}
          />
        </:tabs>

        <:filters>
          <.td_table_search
            id="inventory-search"
            class="is-full"
            value={@search}
            placeholder={search_placeholder(@tab)}
            debounce="300"
          />
          <div class="td-filter-row" id="inventory-filters">
            <.td_filter_menu
              :if={@tab == "batches"}
              id="inventory-status"
              field="status"
              label="Status"
              value={@status_filter}
              options={batch_status_options()}
            />
            <.td_filter_menu
              id="inventory-sort"
              field="sort"
              label="Sort"
              value={@sort}
              options={sort_options(@tab)}
            />
          </div>
          <p id="inventory-result-count" class="td-note whitespace-nowrap">
            {result_count(@tab, @page_info.total_entries)}
          </p>
        </:filters>

        <.td_glance_strip id="inventory-summary">
          <.td_glance_cell value={number(@summary.batches)} caption="Batches" tone="neutral">
            <:icon><.td_icon name="stack" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            value={number(@summary.generated_serials)}
            caption="Generated serials"
            tone="info"
          >
            <:icon><.td_icon name="barcode" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell value={number(@summary.shippers)} caption="Shippers" tone="success">
            <:icon><.td_icon name="package" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell value={number(@summary.pallets)} caption="Pallets" tone="neutral">
            <:icon><.td_icon name="squares-four" /></:icon>
          </.td_glance_cell>
        </.td_glance_strip>

        <.batches_table
          :if={@tab == "batches"}
          rows={@visible_rows}
          search={@search}
          status_filter={@status_filter}
        />
        <.shippers_table :if={@tab == "shippers"} rows={@visible_rows} search={@search} />
        <.pallets_table :if={@tab == "pallets"} rows={@visible_rows} search={@search} />
      </.td_list_page>
      <.pagination
        :if={@page_info.total_entries > 0}
        id="inventory-pagination"
        page={@page_info}
        path={inventory_path(assigns, %{})}
        noun={@tab}
        patch
      />
    </Layouts.manufacturer_shell>
    """
  end

  defp batches_table(assigns) do
    ~H"""
    <div :if={@rows != []} id="inventory-batches" class="td-list-table">
      <table class="td-rows" id="inventory-batches-table">
        <thead>
          <tr>
            <th>Product</th>
            <th>Batch</th>
            <th>Production</th>
            <th>Expiry</th>
            <th class="is-num">Generated</th>
            <th class="is-num">Packed</th>
            <th>Status</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={row <- @rows}
            id={"inventory-batch-#{row.batch.id}"}
            class="is-link"
            phx-click={JS.navigate(~p"/manufacturer/batches/#{row.batch.id}")}
          >
            <td>{row.product.name} <span class="td-mono td-sub">{row.product.gtin}</span></td>
            <td class="td-mono">
              <.link
                id={"inventory-batch-serials-#{row.batch.id}"}
                class="td-link"
                navigate={~p"/manufacturer/batches/#{row.batch.id}"}
              >
                {row.batch.batch_no}
              </.link>
            </td>
            <td>{TimeFormat.date(row.batch.production_date)}</td>
            <td>{TimeFormat.date(row.batch.expiry_date)}</td>
            <td class="is-num">{number(row.generated_count)}</td>
            <td class="is-num">{number(row.packed_count)}</td>
            <td>
              <span id={"inventory-batch-lifecycle-#{row.batch.id}"}>
                <.td_badge
                  tone={lifecycle_tone(row.lifecycle)}
                  label={lifecycle_label(row.lifecycle)}
                />
              </span>
              <span :if={row.needs_attention?} id={"inventory-batch-attention-#{row.batch.id}"}>
                <.td_badge tone="warning" label="Needs attention" />
              </span>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    <div :if={@rows == []} id="inventory-batches-empty" class="td-pad td-empty-wrap">
      <.td_empty
        icon="stack"
        title={
          if(@search != "" or @status_filter != "all", do: "No batches found", else: "No batches yet")
        }
        hint={
          if(@search != "" or @status_filter != "all",
            do: "Try adjusting your search or filters.",
            else: "Generate serials for a product and the batch will appear here."
          )
        }
      >
        <:action>
          <.td_button
            :if={@search == "" and @status_filter == "all"}
            id="inventory-go-products"
            variant="secondary"
            glyph="arrow-right"
            label="Go to products"
            navigate={~p"/manufacturer/products"}
          />
        </:action>
      </.td_empty>
    </div>
    """
  end

  defp shippers_table(assigns) do
    ~H"""
    <div :if={@rows != []} id="inventory-shippers" class="td-list-table">
      <table class="td-rows" id="inventory-shippers-table">
        <thead>
          <tr>
            <th>Product</th>
            <th>SSCC</th>
            <th>Batch</th>
            <th class="is-num">Packs</th>
            <th>Pallet</th>
            <th>Status</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={row <- @rows}
            id={"inventory-shipper-#{row.shipper.id}"}
            class="is-link"
            phx-click={JS.navigate(shipper_path(row))}
          >
            <td>
              {row.product_name || "Unknown product"}
              <span :if={row.product_gtin} class="td-mono td-sub">{row.product_gtin}</span>
            </td>
            <td class="td-mono">
              <.link
                id={"inventory-shipper-detail-#{row.shipper.id}"}
                class="td-link"
                navigate={shipper_path(row)}
              >
                {row.shipper.code}
              </.link>
            </td>
            <td class="td-mono">{row.shipper.batch || "—"}</td>
            <td class="is-num">{number(row.shipper.count_of_trade_items || 0)}</td>
            <td class={if(row.pallet_code, do: "td-mono", else: "td-sub")}>
              {row.pallet_code || "Not on a pallet"}
            </td>
            <td>
              <.td_badge
                tone={shipper_status_tone(row.shipper.status)}
                label={humanize_status(row.shipper.status)}
              />
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    <div :if={@rows == []} id="inventory-shippers-empty" class="td-pad td-empty-wrap">
      <.td_empty
        icon="package"
        title={if(@search != "", do: "No shippers found", else: "No shippers yet")}
        hint={
          if(@search != "",
            do: "Try adjusting your search.",
            else: "Create shippers from packed batch serials and they will appear here."
          )
        }
      />
    </div>
    """
  end

  defp pallets_table(assigns) do
    ~H"""
    <div :if={@rows != []} id="inventory-pallets" class="td-list-table">
      <table class="td-rows" id="inventory-pallets-table">
        <thead>
          <tr>
            <th>SSCC</th>
            <th class="is-num">Shippers</th>
            <th>Composition</th>
            <th>Status</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={row <- @rows}
            id={"inventory-pallet-#{row.pallet.id}"}
            class="is-link"
            phx-click={JS.navigate(pallet_path(row))}
          >
            <td class="td-mono">
              <.link
                id={"inventory-pallet-link-#{row.pallet.id}"}
                class="td-link"
                navigate={pallet_path(row)}
              >
                {row.pallet.code}
              </.link>
            </td>
            <td class="is-num">{number(row.shipper_count)}</td>
            <td>{pallet_composition(row)}</td>
            <td>
              <.td_badge
                tone={pallet_status_tone(row.pallet.status)}
                label={humanize_status(row.pallet.status)}
              />
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    <div :if={@rows == []} id="inventory-pallets-empty" class="td-pad td-empty-wrap">
      <.td_empty
        icon="squares-four"
        title={if(@search != "", do: "No pallets found", else: "No pallets yet")}
        hint={
          if(@search != "",
            do: "Try adjusting your search.",
            else: "Create pallets from shippers and they will appear here."
          )
        }
      />
    </div>
    """
  end

  defp shipper_path(row) do
    return_to = ~p"/manufacturer/inventory?tab=shippers"
    ~p"/manufacturer/aggregations/ssccs/#{row.shipper.id}?#{%{return_to: return_to}}"
  end

  defp pallet_path(row) do
    return_to = ~p"/manufacturer/inventory?tab=pallets"
    ~p"/manufacturer/aggregations/pallets/#{row.pallet.id}?#{%{return_to: return_to}}"
  end

  defp result_count("batches", 1), do: "1 batch"
  defp result_count("shippers", 1), do: "1 shipper"
  defp result_count("pallets", 1), do: "1 pallet"
  defp result_count(tab, count), do: "#{number(count)} #{tab}"

  defp ensure_inventory(socket) do
    organization_id = socket.assigns.current_scope.organization_id

    socket =
      if socket.assigns.batch_rows do
        socket
      else
        batch_rows = Manufacturing.list_inventory_batches(organization_id)

        assign(socket,
          batch_rows: batch_rows,
          summary: %{
            batches: length(batch_rows),
            generated_serials: Enum.reduce(batch_rows, 0, &(&1.generated_count + &2)),
            shippers: Manufacturing.count_shipper_ssccs(organization_id),
            pallets: Manufacturing.count_pallets(organization_id)
          }
        )
      end

    case socket.assigns.tab do
      "shippers" when is_nil(socket.assigns.shipper_rows) ->
        assign(socket, :shipper_rows, Manufacturing.list_inventory_shippers(organization_id))

      "pallets" when is_nil(socket.assigns.pallet_rows) ->
        assign(socket, :pallet_rows, Manufacturing.list_inventory_pallets(organization_id))

      _tab ->
        socket
    end
  end

  defp visible_rows(%{tab: "batches"} = assigns) do
    (assigns.batch_rows || [])
    |> Enum.filter(&matches_batch?(&1, assigns.search, assigns.status_filter))
    |> sort_batches(assigns.sort)
  end

  defp visible_rows(%{tab: "shippers"} = assigns) do
    (assigns.shipper_rows || [])
    |> Enum.filter(&matches_shipper?(&1, assigns.search))
    |> sort_rows(assigns.sort)
  end

  defp visible_rows(%{tab: "pallets"} = assigns) do
    (assigns.pallet_rows || [])
    |> Enum.filter(&matches_pallet?(&1, assigns.search))
    |> sort_rows(assigns.sort)
  end

  defp paginate(socket, page_number) do
    page = DistributorPagination.page(visible_rows(socket.assigns), page_number)

    socket
    |> assign(:page_info, Map.delete(page, :entries))
    |> assign(:visible_rows, page.entries)
  end

  defp empty_page(page_number) do
    %{page_number: page_number, page_size: 10, total_entries: 0, total_pages: 1}
  end

  defp matches_batch?(row, search, status_filter) do
    matches_search?(search, [
      row.product.name,
      row.product.gtin,
      row.batch.batch_no
    ]) and matches_batch_status?(row, status_filter)
  end

  defp matches_shipper?(row, search) do
    matches_search?(search, [
      row.shipper.code,
      row.product_name,
      row.product_gtin,
      row.shipper.batch,
      row.pallet_code
    ])
  end

  defp matches_pallet?(row, search) do
    matches_search?(search, [row.pallet.code | row.batch_nos])
  end

  defp matches_search?("", _values), do: true

  defp matches_search?(search, values) do
    query = String.downcase(String.trim(search))

    Enum.any?(values, fn
      nil -> false
      value -> String.contains?(String.downcase(to_string(value)), query)
    end)
  end

  defp matches_batch_status?(_row, "all"), do: true
  defp matches_batch_status?(row, "needs_attention"), do: row.needs_attention?
  defp matches_batch_status?(row, status), do: Atom.to_string(row.lifecycle) == status

  defp sort_batches(rows, "oldest"),
    do: Enum.sort_by(rows, &{time_key(&1.batch.inserted_at), &1.batch.id})

  defp sort_batches(rows, "expiry_soonest"),
    do: Enum.sort_by(rows, &{date_key(&1.batch.expiry_date), &1.batch.id})

  defp sort_batches(rows, "expiry_latest"),
    do: Enum.sort_by(rows, &{date_key(&1.batch.expiry_date), &1.batch.id}, :desc)

  defp sort_batches(rows, _),
    do: Enum.sort_by(rows, &{time_key(&1.batch.inserted_at), &1.batch.id}, :desc)

  defp sort_rows(rows, "oldest"),
    do: Enum.sort_by(rows, &{time_key(inserted_at(&1)), row_id(&1)})

  defp sort_rows(rows, _),
    do: Enum.sort_by(rows, &{time_key(inserted_at(&1)), row_id(&1)}, :desc)

  defp time_key(%DateTime{} = value), do: DateTime.to_unix(value, :microsecond)
  defp time_key(%NaiveDateTime{} = value), do: NaiveDateTime.to_gregorian_seconds(value)

  defp date_key(nil), do: nil
  defp date_key(%Date{} = value), do: Date.to_gregorian_days(value)

  defp inserted_at(%{shipper: shipper}), do: shipper.inserted_at
  defp inserted_at(%{pallet: pallet}), do: pallet.inserted_at

  defp row_id(%{shipper: shipper}), do: shipper.id
  defp row_id(%{pallet: pallet}), do: pallet.id

  defp lifecycle_label(:generating), do: "Generating"
  defp lifecycle_label(:ready_to_pack), do: "Ready to pack"
  defp lifecycle_label(:packing), do: "Packing"
  defp lifecycle_label(:ready_to_complete), do: "Ready to complete"
  defp lifecycle_label(:completed), do: "Completed"

  defp lifecycle_tone(:generating), do: "info"
  defp lifecycle_tone(:ready_to_pack), do: "info"
  defp lifecycle_tone(:packing), do: "warning"
  defp lifecycle_tone(:ready_to_complete), do: "success"
  defp lifecycle_tone(:completed), do: "success"

  defp shipper_status_tone("available"), do: "info"
  defp shipper_status_tone("awaiting_verification"), do: "warning"
  defp shipper_status_tone("awaiting_packing"), do: "warning"
  defp shipper_status_tone("completed"), do: "success"
  defp shipper_status_tone("in_transit"), do: "success"
  defp shipper_status_tone(_), do: "neutral"

  defp pallet_status_tone("draft"), do: "neutral"
  defp pallet_status_tone("loading"), do: "info"
  defp pallet_status_tone("awaiting_verification"), do: "warning"
  defp pallet_status_tone("completed"), do: "success"
  defp pallet_status_tone("in_transit"), do: "success"
  defp pallet_status_tone(_), do: "neutral"

  defp humanize_status(nil), do: "Unknown"
  defp humanize_status(status), do: status |> String.replace("_", " ") |> String.capitalize()

  defp pallet_composition(row) do
    parts = [
      "#{number(row.shipper_count)} shipper#{if row.shipper_count == 1, do: "", else: "s"}"
    ]

    parts =
      if row.product_count > 0 do
        parts ++
          ["#{number(row.product_count)} product#{if row.product_count == 1, do: "", else: "s"}"]
      else
        parts
      end

    parts =
      case row.batch_nos do
        [] ->
          parts

        [batch_no] ->
          parts ++ ["Batch #{batch_no}"]

        batch_nos ->
          parts ++
            [
              "Batches #{Enum.join(Enum.take(batch_nos, 3), ", ")}#{if length(batch_nos) > 3, do: "…"}"
            ]
      end

    Enum.join(parts, " · ")
  end

  defp search_placeholder("batches"), do: "Search product, GTIN, or batch"
  defp search_placeholder("shippers"), do: "Search SSCC, product, batch, or pallet"
  defp search_placeholder("pallets"), do: "Search SSCC or batch"
  defp search_placeholder(_), do: "Search"

  defp batch_status_options do
    [
      {"all", "All statuses"},
      {"generating", "Generating"},
      {"ready_to_pack", "Ready to pack"},
      {"packing", "Packing"},
      {"ready_to_complete", "Ready to complete"},
      {"completed", "Completed"},
      {"needs_attention", "Needs attention"}
    ]
  end

  defp sort_options("batches") do
    [
      {"newest", "Newest first"},
      {"oldest", "Oldest first"},
      {"expiry_soonest", "Expiry soonest"},
      {"expiry_latest", "Expiry latest"}
    ]
  end

  defp sort_options(_tab) do
    [
      {"newest", "Newest first"},
      {"oldest", "Oldest first"}
    ]
  end

  defp normalize_tab(tab) when tab in ~w(batches shippers pallets), do: tab
  defp normalize_tab(_), do: "batches"

  defp normalize_batch_status(status) when status in @batch_statuses, do: status
  defp normalize_batch_status(_), do: "all"

  defp normalize_sort("batches", sort) when sort in @batch_sorts, do: sort

  defp normalize_sort(tab, sort) when tab in ~w(shippers pallets) and sort in @pallet_sorts,
    do: sort

  defp normalize_sort(_tab, _), do: "newest"

  defp inventory_path(assigns, overrides) do
    params =
      %{
        tab: assigns.tab,
        q: blank_to_nil(assigns.search),
        status:
          if(assigns.tab == "batches", do: blank_to_nil(assigns.status_filter, "all"), else: nil),
        sort: blank_to_nil(assigns.sort, "newest")
      }
      |> Map.merge(overrides)
      |> Enum.reject(fn {_k, v} -> is_nil(v) or v == "" end)
      |> Map.new()

    ~p"/manufacturer/inventory?#{params}"
  end

  defp blank_to_nil(value, default \\ nil)
  defp blank_to_nil(nil, default), do: default
  defp blank_to_nil("", default), do: default
  defp blank_to_nil(value, default), do: if(value == default, do: nil, else: value)
end
