defmodule ThamaniDawaWeb.ManufacturerBatchLive.Index do
  @moduledoc """
  Every batch the manufacturer has issued serials (DataMatrix codes) for,
  with search, expiry and packing filters, sorting and pagination. The
  dashboard's "Recent batches" card shows the latest five of these.
  """
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DistributorPagination
  alias ThamaniDawaWeb.TimeFormat

  @page_sizes [10, 20, 25, 30, 40, 50, 100]
  @default_size 20
  @expiry_options ["expired", "expiring", "valid"]
  @packing_options ["unpacked", "partial", "packed"]
  @sort_options ["newest", "oldest", "serials", "expiry"]

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Serialised batches")
     |> assign(:page_sizes, @page_sizes)}
  end

  def handle_params(params, _url, socket) do
    filters = %{
      search: Map.get(params, "search", ""),
      expiry: allowed(params, "expiry", @expiry_options, ""),
      packing: allowed(params, "packing", @packing_options, ""),
      sort: allowed(params, "sort", @sort_options, "newest"),
      per: page_size(params),
      page: DistributorPagination.page_number(params)
    }

    page_info =
      Manufacturing.page_serialised_batches(socket.assigns.current_scope.organization_id,
        page: filters.page,
        per_page: filters.per,
        search: filters.search,
        expiry: filters.expiry,
        packing: filters.packing,
        sort: filters.sort
      )

    {:noreply,
     socket
     |> assign(:filters, %{filters | page: page_info.page_number})
     |> assign(:page_info, page_info)
     |> assign(:today, Date.utc_today())}
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, patch(socket, search: search, page: nil)}
  end

  def handle_event("set_batch_filter", %{"field" => field, "value" => value}, socket)
      when field in ["expiry", "packing", "sort"] do
    {:noreply, patch(socket, [{String.to_existing_atom(field), value}, {:page, nil}])}
  end

  def handle_event("set_page_size", %{"per" => per}, socket) do
    {:noreply, patch(socket, per: normalize_page_size(per), page: nil)}
  end

  def handle_event("reset", _params, socket) do
    {:noreply, push_patch(socket, to: ~p"/manufacturer/batches")}
  end

  defp patch(socket, overrides) do
    push_patch(socket,
      to: ~p"/manufacturer/batches?#{batch_query(socket.assigns.filters, overrides)}"
    )
  end

  defp batch_query(filters, overrides) do
    filters
    |> Map.take([:search, :expiry, :packing, :sort, :per, :page])
    |> Map.merge(Map.new(overrides))
    |> Enum.reject(fn {key, value} ->
      value in [nil, "", 1] or (key == :per and value == @default_size) or
        (key == :sort and value == "newest")
    end)
    |> Enum.sort()
  end

  defp allowed(params, key, options, default) do
    value = Map.get(params, key, default)
    if value in options, do: value, else: default
  end

  defp page_size(params), do: params |> Map.get("per", @default_size) |> normalize_page_size()

  defp normalize_page_size(value) do
    case Integer.parse(to_string(value)) do
      {size, ""} when size in @page_sizes -> size
      _ -> @default_size
    end
  end

  defp filtered?(filters),
    do: filters.search != "" or filters.expiry != "" or filters.packing != ""

  defp batch_path(batch) do
    ~p"/manufacturer/batches/#{batch.batch_id}?#{%{return_to: "/manufacturer/batches"}}"
  end

  defp packing_badge(%{packed: 0}), do: {"neutral", "Not packed"}

  defp packing_badge(%{packed: packed, serials: serials}) when packed >= serials,
    do: {"success", "Packed"}

  defp packing_badge(_batch), do: {"warning", "Partly packed"}

  defp expiry_tone(nil, _today), do: nil

  defp expiry_tone(date, today) do
    cond do
      Date.compare(date, today) == :lt -> "is-danger"
      Date.diff(date, today) <= 90 -> "is-warning"
      true -> nil
    end
  end

  defp plural(1, singular, _plural), do: "1 #{singular}"
  defp plural(count, _singular, plural), do: "#{number(count)} #{plural}"

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/batches"}
      crumb="Batches"
    >
      <.td_list_page
        title="Serialised batches"
        subtitle="Every batch you've issued DataMatrix serials for. Open one to see its serials, shippers and reporting."
      >
        <:actions>
          <.td_button
            id="batches-generate-serials"
            variant="primary"
            label="Generate serials"
            glyph="plus"
            navigate={~p"/manufacturer/products"}
            tip="Pick a product to issue a new batch of serials."
            tip_align="end"
          />
        </:actions>

        <:filters>
          <.td_table_search
            id="manufacturer-batch-search"
            form_id="manufacturer-batch-search"
            value={@filters.search}
            debounce="300"
            placeholder="Search batch numbers, products or GTINs"
            class="is-full"
          />
          <div class="td-filter-row" id="manufacturer-batch-filters">
            <.td_filter_menu
              id="manufacturer-batches"
              field="expiry"
              label="Expiry"
              value={@filters.expiry}
              event="set_batch_filter"
              options={[
                {"", "Any expiry"},
                {"expiring", "Expiring in 90 days"},
                {"expired", "Expired"},
                {"valid", "Not expired"}
              ]}
            />
            <.td_filter_menu
              id="manufacturer-batches"
              field="packing"
              label="Packing"
              value={@filters.packing}
              event="set_batch_filter"
              options={[
                {"", "Any"},
                {"unpacked", "Not packed"},
                {"partial", "Partly packed"},
                {"packed", "Fully packed"}
              ]}
            />
            <.td_filter_menu
              id="manufacturer-batches"
              field="sort"
              label="Sort"
              value={@filters.sort}
              event="set_batch_filter"
              options={[
                {"newest", "Newest first"},
                {"oldest", "Oldest first"},
                {"serials", "Most serials"},
                {"expiry", "Expiry soonest"}
              ]}
            />
          </div>
          <p id="manufacturer-batch-result-count" class="td-note whitespace-nowrap">
            {plural(@page_info.total_entries, "batch", "batches")}
          </p>
        </:filters>

        <div
          :if={@page_info.entries == []}
          id="manufacturer-batches-empty"
          class="td-pad td-empty-wrap"
        >
          <div class="td-card td-empty-card">
            <%= if filtered?(@filters) do %>
              <p class="td-empty-title">Nothing matches</p>
              <p class="td-note">Try a different search or clear the active filters.</p>
              <.td_button id="batches-clear-filters" phx-click="reset" label="Clear filters" />
            <% else %>
              <p class="td-empty-title">No serialised batches yet</p>
              <p class="td-note">
                Batches appear here once you generate DataMatrix serials for a product.
              </p>
              <.td_button
                id="batches-empty-generate"
                variant="primary"
                label="Go to products"
                navigate={~p"/manufacturer/products"}
              />
            <% end %>
          </div>
        </div>

        <div :if={@page_info.entries != []} id="manufacturer-batch-results" class="td-list-table">
          <table class="td-rows" id="manufacturer-batches">
            <thead>
              <tr>
                <th>Product</th>
                <th>Batch</th>
                <th>Expiry</th>
                <th class="is-num">Serials</th>
                <th class="is-num">Packed</th>
                <th>Status</th>
                <th>Last issued</th>
              </tr>
            </thead>

            <tbody>
              <tr
                :for={batch <- @page_info.entries}
                id={"manufacturer-batch-#{batch.batch_id}"}
                class="is-link"
                phx-click={JS.navigate(batch_path(batch))}
              >
                <td>
                  {batch.product_name} <span class="td-mono td-sub">{batch.gtin}</span>
                </td>
                <td class="td-mono">
                  <.link
                    id={"manufacturer-batch-#{batch.batch_id}-open"}
                    class="td-link"
                    navigate={batch_path(batch)}
                  >
                    {batch.batch_no}
                  </.link>
                </td>
                <td class={expiry_tone(batch.expiry_date, @today)}>
                  {TimeFormat.date(batch.expiry_date)}
                </td>
                <td class="is-num">{number(batch.serials)}</td>
                <td class="is-num">{number(batch.packed)}</td>
                <td>
                  <% {tone, label} = packing_badge(batch) %>
                  <.td_badge tone={tone} label={label} />
                </td>
                <td class="td-sub">{TimeFormat.date(DateTime.to_date(batch.last_issued_at))}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </.td_list_page>

      <.pagination
        :if={@page_info.total_entries > 0}
        id="manufacturer-batches-pagination"
        page={@page_info}
        noun="batches"
        path={~p"/manufacturer/batches?#{batch_query(@filters, page: nil)}"}
        sizes={@page_sizes}
        size={@filters.per}
        size_event="set_page_size"
      />
    </Layouts.manufacturer_shell>
    """
  end
end
