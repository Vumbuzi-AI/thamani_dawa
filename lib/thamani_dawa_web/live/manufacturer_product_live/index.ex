defmodule ThamaniDawaWeb.ManufacturerProductLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.DistributorPagination
  alias ThamaniDawaWeb.LiveAuthorization

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Products")
     |> assign(:search, "")
     |> assign(:serials_filter, "")
     |> assign(:sort, "name")
     |> assign(:page_size, 25)
     |> assign(:view_mode, "list")
     |> assign(:page_number, 1)
     |> assign(:sync_error, nil)
     |> assign(:syncing?, false)
     |> assign(:products_loading?, false)
     |> assign(:page_info, empty_page(1))
     |> assign(:rows, [])
     |> assign(:product, nil)}
  end

  def handle_params(params, _url, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    socket =
      socket
      |> assign(:page_number, DistributorPagination.page_number(params))
      |> assign(:search, Map.get(params, "search", socket.assigns.search))
      |> assign(:serials_filter, serials_filter(params))
      |> assign(:sort, product_sort(params))
      |> assign(:page_size, page_size(params))
      |> assign(:view_mode, view_mode(params, socket.assigns.view_mode))
      |> load_products(organization_id)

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

  def handle_async(:gs1_sync, {:ok, {:ok, count}}, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    {:noreply,
     socket
     |> put_flash(
       :info,
       "Synced #{count} product#{if count == 1, do: "", else: "s"} from GS1."
     )
     |> assign(:sync_error, nil)
     |> assign(:syncing?, false)
     |> load_products(organization_id)}
  end

  def handle_async(:gs1_sync, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket |> assign(:syncing?, false) |> assign(:sync_error, sync_error_message(reason))}
  end

  def handle_async(:gs1_sync, {:exit, _reason}, socket) do
    {:noreply,
     socket |> assign(:syncing?, false) |> assign(:sync_error, sync_error_message(:unavailable))}
  end

  def handle_async(:gs1_products, {:ok, {:ok, page_info}}, socket) do
    socket =
      socket
      |> assign(:products_loading?, false)
      |> assign(:sync_error, nil)

    if page_info.entries == [] and socket.assigns.rows != [] and
         socket.assigns.serials_filter == "" do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> assign(:page_info, page_info)
       |> assign(:rows, page_info.entries)}
    end
  end

  def handle_async(:gs1_products, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:products_loading?, false)
     |> assign(:sync_error, sync_error_message(reason))}
  end

  def handle_async(:gs1_products, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:products_loading?, false)
     |> assign(:sync_error, sync_error_message(:unavailable))}
  end

  def handle_info({:serials_issued, :inventory, count}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, issued_stock_flash(count))
     |> push_navigate(to: ~p"/manufacturer/inventory")}
  end

  def handle_info({:serials_issued, :products, count}, socket) do
    {:noreply,
     socket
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

  defp load_products(socket, organization_id) do
    opts = [
      page: socket.assigns.page_number,
      page_size: socket.assigns.page_size,
      search: socket.assigns.search,
      serials: socket.assigns.serials_filter,
      sort: socket.assigns.sort
    ]

    page_info =
      Manufacturing.paginate_products_with_counts(organization_id,
        page: opts[:page],
        page_size: opts[:page_size],
        search: opts[:search]
      )

    socket =
      socket
      |> assign(:page_info, page_info)
      |> assign(:rows, page_info.entries)

    if connected?(socket) do
      socket
      |> assign(:products_loading?, true)
      |> start_async(:gs1_products, fn ->
        Manufacturing.paginate_gs1_products(organization_id, opts)
      end)
    else
      socket
    end
  end

  defp empty_page(page_number) do
    %{entries: [], page_number: page_number, page_size: 25, total_entries: 0, total_pages: 1}
  end

  defp serials_filter(params) do
    case Map.get(params, "serials", "") do
      filter when filter in ["with", "none"] -> filter
      _other -> ""
    end
  end

  defp product_sort(params) do
    case Map.get(params, "sort", "name") do
      sort when sort in ["name", "serials", "newest"] -> sort
      _other -> "name"
    end
  end

  defp page_size(params) do
    case Integer.parse(Map.get(params, "size", "25")) do
      {size, ""} when size in [25, 50, 100] -> size
      _other -> 25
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
      size: Keyword.get(overrides, :size, Map.get(assigns, :page_size)),
      view: Keyword.get(overrides, :view, assigns.view_mode),
      page: Keyword.get(overrides, :page, assigns.page_number)
    ]
    |> Enum.reject(fn
      {:sort, "name"} -> true
      {:size, size} when size in [25, "25"] -> true
      {:view, "list"} -> true
      {_key, value} -> value in [nil, "", 1]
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
              options={[{"25", "25 per page"}, {"50", "50 per page"}, {"100", "100 per page"}]}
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
          :if={@products_loading? and @rows == []}
          id="manufacturer-products-loading"
          class="td-pad td-empty-wrap"
          aria-live="polite"
        >
          <div class="td-card td-empty-card">
            <.td_icon name="spinner-gap" class="size-5 animate-spin" />
            <p class="td-empty-title">Loading products</p>
            <p class="td-note">Checking your GS1 member catalogue.</p>
          </div>
        </div>

        <div
          :if={not @products_loading? and @rows == []}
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

        <div class="td-list-table" hidden={@rows == []}>
          <table class="td-rows" id="manufacturer-products">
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

            <tbody>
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
        :if={@page_info.total_entries > 0}
        page={@page_info}
        path={~p"/manufacturer/products?#{product_query(assigns, page: nil)}"}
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
