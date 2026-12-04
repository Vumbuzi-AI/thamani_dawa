defmodule ThamaniDawaWeb.ManufacturerProductLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.DistributorPagination
  alias ThamaniDawaWeb.LiveAuthorization

  @page_sizes [10, 20, 25, 30, 40, 50, 100]

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Products")
     |> assign(:search, "")
     |> assign(:serials_filter, "")
     |> assign(:sort, "name")
     |> assign(:view_mode, "list")
     |> assign(:page_number, 1)
     |> assign(:page_size, 10)
     |> assign(:page_sizes, @page_sizes)
     |> assign(:catalogue, [])
     |> assign(:sync_error, nil)
     |> assign(:syncing?, false)
     |> assign(:products_status, :loading)
     |> assign(:load_error, nil)
     |> assign(:loading_query, nil)
     |> assign(:loaded_query, nil)
     |> assign(:page_info, %{
       entries: [],
       page_number: 1,
       page_size: 10,
       total_entries: 0,
       total_pages: 1
     })
     |> assign(:rows, [])
     |> assign(:product, nil)}
  end

  def handle_params(params, _url, socket) do
    socket =
      socket
      |> assign(:page_number, DistributorPagination.page_number(params))
      |> assign(:search, Map.get(params, "search", socket.assigns.search))
      |> assign(:serials_filter, serials_filter(params))
      |> assign(:sort, product_sort(params))
      |> assign(:page_size, page_size(params))
      |> assign(:view_mode, view_mode(params, socket.assigns.view_mode))
      |> maybe_fetch_products()

    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new_serial, %{"gtin" => gtin}) do
    scope = socket.assigns.current_scope
    product = Manufacturing.get_product_by_gtin!(scope.organization_id, gtin)
    site = Sites.get_site!(scope.organization_id, scope.current_site_id)
    facilities = Sites.list_sites(scope.organization_id)

    socket
    |> assign(:product, product)
    |> assign(:site, site)
    |> assign(:facilities, facilities)
  end

  defp apply_action(socket, :index, _params), do: assign(socket, :product, nil)

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply,
     push_patch(socket,
       to: ~p"/manufacturer/products?#{product_query(socket, search: search, page: nil)}"
     )}
  end

  def handle_event("reset", _params, socket) do
    {:noreply,
     socket
     |> assign(:search, "")
     |> push_patch(to: ~p"/manufacturer/products")}
  end

  def handle_event("set_product_filter", %{"field" => field, "value" => value}, socket)
      when field in ["serials", "sort", "size"] do
    overrides =
      case field do
        "serials" -> [serials: value, page: nil]
        "sort" -> [sort: value, page: nil]
        "size" -> [size: value, page: nil]
      end

    {:noreply,
     push_patch(socket,
       to: ~p"/manufacturer/products?#{product_query(socket, overrides)}"
     )}
  end

  def handle_event("set_view", %{"view" => mode}, socket) when mode in ["list", "grid"] do
    {:noreply,
     push_patch(socket,
       to: ~p"/manufacturer/products?#{product_query(socket, view: mode)}"
     )}
  end

  def handle_event("sync_products", _params, %{assigns: %{syncing?: true}} = socket) do
    {:noreply, socket}
  end

  def handle_event("sync_products", _params, socket) do
    scope = socket.assigns.current_scope

    if LiveAuthorization.can?(socket, :integrations_manage) do
      {:noreply,
       socket
       |> assign(:syncing?, true)
       |> start_async(:gs1_sync, fn ->
         Manufacturing.sync_products(scope, scope.organization_id)
       end)}
    else
      LiveAuthorization.deny(socket)
    end
  end

  def handle_event("retry_products", _params, socket) do
    {:noreply, fetch_products(socket)}
  end

  def handle_event("set_page_size", %{"per" => per}, socket) do
    {:noreply,
     push_patch(socket,
       to:
         ~p"/manufacturer/products?#{product_query(socket, per: normalize_page_size(per), page: nil)}"
     )}
  end

  def handle_async(:gs1_sync, {:ok, {:ok, count}}, socket) do
    {:noreply,
     socket
     |> put_flash(
       :info,
       "Synced #{count} product#{if count == 1, do: "", else: "s"} from GS1."
     )
     |> assign(:sync_error, nil)
     |> assign(:syncing?, false)
     |> assign(:loaded_query, nil)
     |> fetch_products()}
  end

  def handle_async(:gs1_sync, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket |> assign(:syncing?, false) |> assign(:sync_error, sync_error_message(reason))}
  end

  def handle_async(:gs1_sync, {:exit, _reason}, socket) do
    {:noreply,
     socket |> assign(:syncing?, false) |> assign(:sync_error, sync_error_message(:unavailable))}
  end

  def handle_async(:gs1_products, {:ok, {search, {:ok, entries}}}, socket) do
    if socket.assigns.loading_query == search do
      {:noreply,
       socket
       |> assign(:products_status, :ready)
       |> assign(:load_error, nil)
       |> assign(:loaded_query, search)
       |> assign(:catalogue, entries)
       |> present_page()}
    else
      {:noreply, socket}
    end
  end

  def handle_async(:gs1_products, {:ok, {query, {:error, reason}}}, socket) do
    if socket.assigns.loading_query == query do
      {:noreply, fail_products(socket, reason)}
    else
      {:noreply, socket}
    end
  end

  def handle_async(:gs1_products, {:exit, reason}, socket)
      when reason in [:cancel, {:shutdown, :cancel}] do
    {:noreply, socket}
  end

  def handle_async(
        :gs1_products,
        {:exit, _reason},
        %{assigns: %{products_status: :loading}} = socket
      ) do
    {:noreply, fail_products(socket, :unavailable)}
  end

  def handle_async(:gs1_products, {:exit, _reason}, socket), do: {:noreply, socket}

  def handle_info({:serials_issued, :inventory, count}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, issued_stock_flash(count))
     |> push_navigate(to: ~p"/manufacturer/inventory")}
  end

  def handle_info({:serials_issued, :products, count}, socket) do
    {:noreply,
     socket
     |> assign(:loaded_query, nil)
     |> put_flash(:info, issued_stock_flash(count))
     |> push_patch(to: ~p"/manufacturer/products")}
  end

  def handle_info({:serials_issued, :aggregations, serial_count, shipper_count}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, issued_order_flash(serial_count, shipper_count))
     |> push_navigate(to: ~p"/manufacturer/aggregations")}
  end

  def handle_info({:serials_issued, :shipment, serial_count, shipper_count}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, issued_order_flash(serial_count, shipper_count))
     |> push_navigate(to: ~p"/manufacturer/shipments/new")}
  end

  def handle_info({:serial_generation_failed, reason}, socket) do
    {:noreply, put_flash(socket, :error, generation_error(reason))}
  end

  defp sync_error_message(:unconfigured),
    do: "Add your GS1 API key in organization settings, then sync again."

  defp sync_error_message(reason) when reason in [:unauthorized, :forbidden],
    do: "GS1 rejected your API key. Check it in organization settings."

  defp sync_error_message(_reason),
    do: "Thamani couldn't reach GS1. Your products are unchanged. Try again in a moment."

  defp issued_stock_flash(count) do
    "#{count} primary serial#{if count == 1, do: "", else: "s"} generated."
  end

  defp issued_order_flash(serial_count, shipper_count) do
    "#{serial_count} primary serial#{if serial_count == 1, do: "", else: "s"} and " <>
      "#{shipper_count} shipper SSCC#{if shipper_count == 1, do: "", else: "s"} generated."
  end

  defp maybe_fetch_products(socket) do
    search = socket.assigns.search

    cond do
      not connected?(socket) ->
        socket

      socket.assigns.products_status == :ready and socket.assigns.loaded_query == search ->
        present_page(socket)

      socket.assigns.products_status == :loading and socket.assigns.loading_query == search ->
        socket

      true ->
        fetch_products(socket)
    end
  end

  defp fetch_products(socket) do
    search = socket.assigns.search
    organization_id = socket.assigns.current_scope.organization_id

    socket
    |> assign(:products_status, :loading)
    |> assign(:loading_query, search)
    |> assign(:load_error, nil)
    |> assign(:rows, [])
    |> assign(:page_info, empty_page(socket))
    |> start_async(:gs1_products, fn ->
      {search, Manufacturing.list_gs1_products(organization_id, search: search, sort: "newest")}
    end)
  end

  defp present_page(socket) do
    page_info =
      DistributorPagination.page(
        filtered_catalogue(socket.assigns),
        socket.assigns.page_number,
        socket.assigns.page_size
      )

    socket
    |> assign(:page_number, page_info.page_number)
    |> assign(:page_info, page_info)
    |> assign(:rows, page_info.entries)
  end

  defp fail_products(socket, reason) do
    socket
    |> assign(:products_status, :error)
    |> assign(:load_error, sync_error_message(reason))
    |> assign(:catalogue, [])
    |> assign(:loaded_query, nil)
    |> assign(:rows, [])
    |> assign(:page_info, empty_page(socket))
  end

  defp empty_page(socket) do
    %{
      entries: [],
      page_number: socket.assigns.page_number,
      page_size: socket.assigns.page_size,
      total_entries: 0,
      total_pages: 1
    }
  end

  defp page_size(params),
    do: params |> Map.get("per", Map.get(params, "size", "10")) |> normalize_page_size()

  defp serials_filter(params) do
    filter = Map.get(params, "serials", "")
    if filter in ["with", "none"], do: filter, else: ""
  end

  defp product_sort(params) do
    sort = Map.get(params, "sort", "name")
    if sort in ["name", "serials", "newest"], do: sort, else: "name"
  end

  defp filtered_catalogue(assigns) do
    entries =
      Enum.filter(assigns.catalogue, fn entry ->
        case assigns.serials_filter do
          "with" -> entry.serial_count > 0
          "none" -> entry.serial_count == 0
          _ -> true
        end
      end)

    case assigns.sort do
      "serials" ->
        Enum.sort_by(entries, &{-&1.serial_count, String.downcase(&1.product.name || "")})

      "newest" ->
        entries

      _ ->
        Enum.sort_by(entries, &String.downcase(&1.product.name || ""))
    end
  end

  defp normalize_page_size(value) do
    case Integer.parse(to_string(value)) do
      {size, ""} when size in @page_sizes -> size
      _ -> 10
    end
  end

  defp view_mode(params, fallback) do
    case Map.get(params, "view", fallback) do
      mode when mode in ["list", "grid"] -> mode
      _other -> "list"
    end
  end

  defp product_query(source, overrides)

  defp product_query(%{assigns: assigns}, overrides), do: product_query(assigns, overrides)

  defp product_query(assigns, overrides) do
    [
      search: Keyword.get(overrides, :search, assigns.search),
      serials: Keyword.get(overrides, :serials, Map.get(assigns, :serials_filter)),
      sort: Keyword.get(overrides, :sort, Map.get(assigns, :sort)),
      view: Keyword.get(overrides, :view, assigns.view_mode),
      per:
        Keyword.get(
          overrides,
          :size,
          Keyword.get(overrides, :per, Map.get(assigns, :page_size, 10))
        ),
      page: Keyword.get(overrides, :page, assigns.page_number)
    ]
    |> Enum.reject(fn {key, value} ->
      value in [nil, "", 1] or (key == :per and value == 10) or (key == :sort and value == "name") or
        (key == :view and value == "list")
    end)
  end

  defp generation_error(%Ecto.Changeset{}),
    do: "The batch details conflict with an existing batch."

  defp generation_error(:unconfigured),
    do:
      "GS1 isn't set up for your organization. Add your GS1 key in organization settings, then try again."

  defp generation_error(:unavailable),
    do: "We couldn't reach GS1. Try again in a moment."

  defp generation_error(:invalid_quantity),
    do:
      "The number of units per shipper must be positive and cannot be more than the batch quantity."

  defp generation_error(:not_found),
    do:
      "This product isn't in your GS1 account. Use \"Sync from GS1\" first, then generate serials again."

  defp generation_error(reason) when reason in [:unauthorized, :forbidden],
    do: "GS1 rejected your API key. Check it in organization settings, then try again."

  defp generation_error({:invalid, _message}),
    do: "GS1 couldn't accept the batch details. Check them and try again."

  defp generation_error(_reason),
    do: "We couldn't complete that request. Try again in a moment."

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/products"}
      crumb="Products"
    >
      <.td_list_page
        title="Products"
        subtitle="GTINs registered to this organization and their serialisation activity."
      >
        <:actions>
          <.td_button
            id="sync-manufacturer-products"
            variant="secondary"
            label={if @syncing?, do: "Syncing", else: "Sync from GS1"}
            glyph="arrows-clockwise"
            phx-click="sync_products"
            phx-disable-with="Syncing"
            disabled={@syncing?}
            aria-busy={to_string(@syncing?)}
            tip="Pull GTINs registered to this GS1 member account into the catalogue."
            tip_align="end"
          />
        </:actions>

        <:filters>
          <.td_table_search
            id="manufacturer-product-search"
            form_id="manufacturer-product-search"
            value={@search}
            debounce="300"
            placeholder="Search GTINs or product names"
            class="is-full"
            phx-hook="ProductSearchFeedback"
            data-query={@search}
            data-status={@products_status}
          />
          <div class="td-filter-row" id="manufacturer-product-filters">
            <.td_filter_menu
              id="manufacturer-products"
              field="serials"
              label="Serialization"
              value={@serials_filter}
              event="set_product_filter"
              options={[{"", "All products"}, {"with", "With serials"}, {"none", "No serials"}]}
            />
            <.td_filter_menu
              id="manufacturer-products"
              field="sort"
              label="Sort"
              value={@sort}
              event="set_product_filter"
              options={[
                {"name", "Product name"},
                {"serials", "Most serials"},
                {"newest", "GS1 order"}
              ]}
            />
            <.td_filter_menu
              id="manufacturer-products"
              field="size"
              label="Rows"
              value={Integer.to_string(@page_size)}
              event="set_product_filter"
              options={Enum.map(@page_sizes, &{Integer.to_string(&1), "#{&1} per page"})}
            />
          </div>
          <p id="manufacturer-product-result-count" class="td-note whitespace-nowrap">
            {@page_info.total_entries} {if @page_info.total_entries == 1,
              do: "product",
              else: "products"}
          </p>
        </:filters>

        <div :if={@sync_error} id="products-sync-error" class="td-ban is-danger mb-3">
          <.td_icon name="warning-circle" class="size-4" />
          <span><b>Sync failed.</b> {@sync_error}</span>
          <.td_button
            id="retry-sync-products"
            label={if @syncing?, do: "Syncing", else: "Retry sync"}
            glyph="arrows-clockwise"
            phx-click="sync_products"
            phx-disable-with="Syncing"
            disabled={@syncing?}
            aria-busy={to_string(@syncing?)}
          />
        </div>

        <div
          :if={@products_status == :error}
          id="manufacturer-products-error"
          class="td-ban is-danger mb-3"
        >
          <.td_icon name="warning-circle" class="size-4" />
          <span><b>Couldn't load products.</b> {@load_error}</span>
          <.td_button
            id="retry-manufacturer-products"
            label="Retry"
            glyph="arrows-clockwise"
            phx-click="retry_products"
          />
        </div>

        <div
          :if={@products_status == :ready and @rows == []}
          id="manufacturer-products-empty"
          class="td-pad td-empty-wrap"
        >
          <div class="td-card td-empty-card">
            <%= if @search != "" or @serials_filter != "" do %>
              <p class="td-empty-title">Nothing matches</p>

              <p class="td-note">Try a different search or clear the active filters.</p>
              <.td_button id="products-clear-filters" phx-click="reset" label="Clear filters" />
            <% else %>
              <p class="td-empty-title">No products yet</p>

              <p class="td-note">
                <%= if @syncing? do %>
                  Syncing products from GS1.
                <% else %>
                  Products are loaded directly from your GS1 member account. Refresh to check for newly registered GTINs.
                <% end %>
              </p>

              <.td_button
                id="products-empty-sync"
                variant="primary"
                glyph="arrows-clockwise"
                label={if @syncing?, do: "Syncing", else: "Sync from GS1"}
                phx-click="sync_products"
                phx-disable-with="Syncing"
                disabled={@syncing?}
                aria-busy={to_string(@syncing?)}
              />
            <% end %>
          </div>
        </div>

        <div
          id="manufacturer-product-results"
          class="td-list-table"
          hidden={@products_status == :error or (@products_status == :ready and @rows == [])}
        >
          <table
            class="td-rows"
            id="manufacturer-products"
            aria-busy={to_string(@products_status == :loading)}
          >
            <thead>
              <tr>
                <th>Product</th>

                <th>GTIN</th>

                <th class="is-num">Serials</th>

                <th class="is-num">Shipper SSCCs</th>

                <th>Status</th>

                <th><span class="sr-only">Actions</span></th>
              </tr>
            </thead>

            <tbody hidden={@products_status != :loading} id="manufacturer-products-loading">
              <tr class="sr-only">
                <td colspan="6">Loading products from GS1</td>
              </tr>

              <tr
                :for={i <- 1..5}
                id={"manufacturer-product-skeleton-#{i}"}
                class="td-skeleton-row"
                aria-hidden="true"
              >
                <td><span class="td-skeleton-block td-skeleton-cell is-wide" /></td>

                <td><span class="td-skeleton-block td-skeleton-cell is-mid" /></td>

                <td class="is-num"><span class="td-skeleton-block td-skeleton-cell is-narrow" /></td>

                <td class="is-num"><span class="td-skeleton-block td-skeleton-cell is-narrow" /></td>

                <td><span class="td-skeleton-block td-skeleton-cell is-narrow" /></td>

                <td><span class="td-skeleton-block td-skeleton-cell is-mid" /></td>
              </tr>
            </tbody>

            <tbody :if={@products_status == :ready}>
              <tr
                :for={%{product: product, serial_count: serials, sscc_count: ssccs} <- @rows}
                id={"manufacturer-product-#{product.id}"}
              >
                <td>
                  <.link
                    id={"product-#{product.id}-open"}
                    class="td-link"
                    navigate={
                      ~p"/manufacturer/products/#{product.id}?#{%{return_to: "/manufacturer/products"}}"
                    }
                  >
                    {product.name}
                  </.link>
                  <span :if={product.description} class="td-sub td-s12">{product.description}</span>
                </td>

                <td>
                  <.td_pid id={"product-#{product.id}-gtin"} label={product.gtin} mono>
                    <:peek>
                      <.td_peek kind="GTIN" title={product.gtin} subtitle={product.name} mono>
                        <:row :if={product.brand_owner} label="Brand owner">
                          {product.brand_owner}
                        </:row>

                        <:row label="Serials">{serials}</:row>

                        <:row label="Shipper SSCCs">{ssccs}</:row>

                        <:row label="Added">
                          {ThamaniDawaWeb.TimeFormat.date(product.inserted_at)}
                        </:row>

                        <:action>
                          <.td_button
                            :if={serials > 0}
                            navigate={~p"/manufacturer/products/#{product.gtin}/serials"}
                            label="View serials"
                          />
                          <.td_button
                            patch={~p"/manufacturer/products/#{product.gtin}/serials/new"}
                            label="Generate serials"
                          />
                        </:action>
                      </.td_peek>
                    </:peek>
                  </.td_pid>
                </td>

                <td class="is-num">
                  <.link
                    :if={serials > 0}
                    id={"product-#{product.id}-serial-count"}
                    navigate={~p"/manufacturer/products/#{product.gtin}/serials"}
                    class="td-link"
                    aria-label={"View #{serials} serials for #{product.name}"}
                  >
                    {serials}
                  </.link>
                  <span :if={serials == 0} id={"product-#{product.id}-serial-count"}>0</span>
                </td>

                <td class="is-num">
                  <.link
                    id={"product-#{product.id}-ssccs"}
                    navigate={~p"/manufacturer/products/#{product.gtin}/ssccs"}
                    class="td-link"
                  >
                    <span id={"product-#{product.id}-sscc-count"}>{ssccs}</span>
                  </.link>
                </td>

                <td><.td_badge tone="success" label="Active" /></td>

                <td class="td-row-actions">
                  <.td_button
                    :if={serials > 0}
                    id={"product-#{product.id}-serials"}
                    label="View serials"
                    navigate={~p"/manufacturer/products/#{product.gtin}/serials"}
                    tip="Open the batches and DataMatrix codes already issued for this GTIN."
                    tip_align="end"
                  />
                  <.td_button
                    id={"product-#{product.id}-add-serial"}
                    label="Generate serials"
                    patch={~p"/manufacturer/products/#{product.gtin}/serials/new"}
                    tip="Issue a GS1 batch and DataMatrix serials. You will set quantity, dates, and facility."
                    tip_align="end"
                  />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </.td_list_page>

      <.pagination
        :if={@products_status == :ready and @page_info.total_entries > 0}
        id="manufacturer-products-pagination"
        page={@page_info}
        path={~p"/manufacturer/products?#{product_query(assigns, page: nil)}"}
        sizes={@page_sizes}
        size={@page_size}
        size_event="set_page_size"
      />
      <.td_modal
        :if={@live_action == :new_serial}
        id="manufacturer-serial-modal"
        show
        class="is-tall"
        title="Generate serials"
        on_cancel={JS.patch(~p"/manufacturer/products")}
      >
        <:body>
          <.live_component
            module={ThamaniDawaWeb.ManufacturerProductLive.SerialWizard}
            id={"serial-wizard-#{@product.id}"}
            product={@product}
            scope={@current_scope}
            organization_id={@current_scope.organization_id}
            site={@site}
            facilities={@facilities}
          />
        </:body>
      </.td_modal>
    </Layouts.manufacturer_shell>
    """
  end
end
