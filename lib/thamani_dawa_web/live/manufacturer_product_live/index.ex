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
     |> assign(:status_param, nil)
     |> assign(:status_tab, "active")
     |> assign(:has_inactive?, false)
     |> assign(:tab_counts, %{"active" => 0, "inactive" => 0})
     |> assign(:sort, "name")
     |> assign(:page_number, 1)
     |> assign(:page_size, 10)
     |> assign(:page_sizes, @page_sizes)
     |> assign(:catalogue, [])
     |> assign(:skipped, [])
     |> assign(:sync_error, nil)
     |> assign(:syncing?, false)
     |> assign(:products_status, :loading)
     |> assign(:load_error, nil)
     |> assign(:catalogue_requested?, false)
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
      |> assign(:search, Map.get(params, "search", ""))
      |> assign(:serials_filter, serials_filter(params))
      |> assign(:status_param, status_param(params))
      |> assign_status_tab()
      |> assign(:sort, product_sort(params))
      |> assign(:page_size, page_size(params))
      |> maybe_fetch_products()

    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new_serial, %{"gtin" => gtin}) do
    scope = socket.assigns.current_scope
    product = Manufacturing.get_product_by_gtin!(scope.organization_id, gtin)

    if product.status == "active" do
      site = Sites.get_site!(scope.organization_id, scope.current_site_id)
      facilities = Sites.list_sites(scope.organization_id)

      socket
      |> assign(:product, product)
      |> assign(:site, site)
      |> assign(:facilities, facilities)
    else
      socket
      |> assign(:product, nil)
      |> put_flash(:error, inactive_product_message(product))
      |> push_patch(to: ~p"/manufacturer/products")
    end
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
      when field in ["serials", "sort"] do
    overrides =
      case field do
        "serials" -> [serials: value, page: nil]
        "sort" -> [sort: value, page: nil]
      end

    {:noreply,
     push_patch(socket,
       to: ~p"/manufacturer/products?#{product_query(socket, overrides)}"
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

  def handle_async(:gs1_sync, {:ok, {:ok, %{synced: count, skipped: skipped}}}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, sync_flash(count, skipped))
     |> assign(:sync_error, nil)
     |> assign(:syncing?, false)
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

  def handle_async(:gs1_products, {:ok, {:ok, entries, skipped}}, socket) do
    {:noreply,
     socket
     |> assign(:products_status, :ready)
     |> assign(:load_error, nil)
     |> assign(:catalogue, entries)
     |> assign(:has_inactive?, Enum.any?(entries, &(&1.product.status != "active")))
     |> assign(:skipped, skipped)
     |> assign_status_tab()
     |> present_page()}
  end

  def handle_async(:gs1_products, {:ok, {:error, reason}}, socket) do
    {:noreply, fail_products(socket, reason)}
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
     |> fetch_products()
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

  defp sync_flash(count, []),
    do: "Synced #{number(count)} product#{if count == 1, do: "", else: "s"} from GS1."

  defp sync_flash(count, skipped),
    do:
      sync_flash(count, []) <>
        " #{number(length(skipped))} couldn't be saved; see the list above the table."

  defp inactive_product_message(product),
    do:
      "#{product.name} (#{product.gtin}) is inactive in GS1, so serials can't be generated for it. Ask GS1 Kenya to reactivate it."

  defp issued_stock_flash(count) do
    "#{number(count)} primary serial#{if count == 1, do: "", else: "s"} generated."
  end

  defp issued_order_flash(serial_count, shipper_count) do
    "#{number(serial_count)} primary serial#{if serial_count == 1, do: "", else: "s"} and " <>
      "#{number(shipper_count)} shipper SSCC#{if shipper_count == 1, do: "", else: "s"} generated."
  end

  defp maybe_fetch_products(socket) do
    cond do
      not connected?(socket) -> socket
      socket.assigns.products_status == :ready -> present_page(socket)
      socket.assigns.catalogue_requested? -> socket
      true -> fetch_products(socket)
    end
  end

  defp fetch_products(socket) do
    organization_id = socket.assigns.current_scope.organization_id

    socket
    |> assign(:catalogue_requested?, true)
    |> assign(:load_error, nil)
    |> then(fn socket ->
      if socket.assigns.products_status == :ready,
        do: socket,
        else: assign(socket, :products_status, :loading)
    end)
    |> start_async(:gs1_products, fn -> Manufacturing.list_gs1_products(organization_id) end)
  end

  defp present_page(socket) do
    {in_tab, tab_counts} = filtered_catalogue(socket.assigns)

    page_info =
      DistributorPagination.page(in_tab, socket.assigns.page_number, socket.assigns.page_size)

    socket
    |> assign(:tab_counts, tab_counts)
    |> assign(:page_number, page_info.page_number)
    |> assign(:page_info, page_info)
    |> assign(:rows, page_info.entries)
  end

  defp fail_products(socket, reason) do
    socket
    |> assign(:products_status, :error)
    |> assign(:load_error, sync_error_message(reason))
    |> assign(:catalogue, [])
    |> assign(:skipped, [])
    |> assign(:tab_counts, %{"active" => 0, "inactive" => 0})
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

  defp status_param(params) do
    status = Map.get(params, "status")
    if status in ["active", "inactive"], do: status, else: nil
  end

  defp assign_status_tab(socket), do: assign(socket, :status_tab, status_tab(socket.assigns))

  defp status_tab(%{has_inactive?: false}), do: "active"
  defp status_tab(%{status_param: status}) when is_binary(status), do: status
  defp status_tab(%{search: search}) when search != "", do: "all"
  defp status_tab(_assigns), do: "active"

  defp product_sort(params) do
    sort = Map.get(params, "sort", "name")
    if sort in ["name", "serials"], do: sort, else: "name"
  end

  defp filtered_catalogue(assigns) do
    search = assigns.search |> String.trim() |> String.downcase()

    matches =
      Enum.filter(assigns.catalogue, fn entry ->
        serials_match?(entry, assigns.serials_filter) and search_match?(entry.product, search)
      end)

    by_tab = Enum.group_by(matches, &product_tab(&1.product))

    tab_counts = %{
      "active" => length(by_tab["active"] || []),
      "inactive" => length(by_tab["inactive"] || [])
    }

    sorted =
      case assigns.status_tab do
        "all" ->
          sort_entries(by_tab["active"] || [], assigns.sort) ++
            sort_entries(by_tab["inactive"] || [], assigns.sort)

        tab ->
          sort_entries(by_tab[tab] || [], assigns.sort)
      end

    {sorted, tab_counts}
  end

  defp sort_entries(entries, "serials"),
    do: Enum.sort_by(entries, &{-&1.serial_count, String.downcase(&1.product.name || "")})

  defp sort_entries(entries, _sort),
    do: Enum.sort_by(entries, &String.downcase(&1.product.name || ""))

  defp other_tab("active"), do: "inactive"
  defp other_tab(_tab), do: "active"

  defp product_tab(%{status: "active"}), do: "active"
  defp product_tab(_product), do: "inactive"

  defp serials_match?(entry, "with"), do: entry.serial_count > 0
  defp serials_match?(entry, "none"), do: entry.serial_count == 0
  defp serials_match?(_entry, _filter), do: true

  defp search_match?(_product, ""), do: true

  defp search_match?(product, search) do
    [product.gtin, product.name, product.brand_owner, product.description]
    |> Enum.any?(&(is_binary(&1) and String.contains?(String.downcase(&1), search)))
  end

  defp normalize_page_size(value) do
    case Integer.parse(to_string(value)) do
      {size, ""} when size in @page_sizes -> size
      _ -> 10
    end
  end

  defp product_query(source, overrides)

  defp product_query(%{assigns: assigns}, overrides), do: product_query(assigns, overrides)

  defp product_query(assigns, overrides) do
    [
      status: Keyword.get(overrides, :status, assigns.status_param),
      search: Keyword.get(overrides, :search, assigns.search),
      serials: Keyword.get(overrides, :serials, Map.get(assigns, :serials_filter)),
      sort: Keyword.get(overrides, :sort, Map.get(assigns, :sort)),
      per: Keyword.get(overrides, :per, Map.get(assigns, :page_size, 10)),
      page: Keyword.get(overrides, :page, assigns.page_number)
    ]
    |> Enum.reject(fn {key, value} ->
      value in [nil, "", 1] or (key == :per and value == 10) or (key == :sort and value == "name")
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

        <:tabs :if={@has_inactive?}>
          <.td_tab
            id="products-active-tab"
            label="Active"
            count={@tab_counts["active"]}
            active={@status_tab == "active"}
            patch={~p"/manufacturer/products?#{product_query(assigns, status: "active", page: nil)}"}
          />
          <.td_tab
            id="products-inactive-tab"
            label="Inactive"
            count={@tab_counts["inactive"]}
            active={@status_tab == "inactive"}
            patch={
              ~p"/manufacturer/products?#{product_query(assigns, status: "inactive", page: nil)}"
            }
          />
          <p
            :if={@status_tab == "all" and @products_status == :ready}
            id="products-all-statuses-note"
            class="td-note"
          >
            Search results include active and inactive products.
          </p>
        </:tabs>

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
                {"serials", "Most serials"}
              ]}
            />
          </div>
          <p id="manufacturer-product-result-count" class="td-note whitespace-nowrap">
            {number(@page_info.total_entries)} {if @page_info.total_entries == 1,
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

        <details
          :if={@products_status == :ready and @skipped != []}
          id="manufacturer-products-skipped"
          class="td-ban is-warning mb-3"
        >
          <summary>
            <.td_icon name="warning" class="size-4" />
            <b>
              {number(length(@skipped))} GS1 product{if length(@skipped) == 1, do: "", else: "s"} couldn't be loaded.
            </b>
            Fix the details on the GS1 Kenya portal, then sync again.
          </summary>
          <ul class="td-stack mt-2">
            <li :for={item <- @skipped} id={"skipped-product-#{item.gtin}"}>
              <span class="td-mono">{item.gtin || "No GTIN"}</span>
              {item.name || "Unnamed"}: {Enum.join(item.reasons, "; ")}
            </li>
          </ul>
        </details>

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
            <%= cond do %>
              <% @status_tab != "all" and @tab_counts[other_tab(@status_tab)] > 0 -> %>
                <p class="td-empty-title">No {@status_tab} products here</p>

                <p class="td-note">
                  {number(@tab_counts[other_tab(@status_tab)])} {other_tab(@status_tab)} {if @tab_counts[
                                                                                               other_tab(
                                                                                                 @status_tab
                                                                                               )
                                                                                             ] == 1,
                                                                                             do:
                                                                                               "product matches",
                                                                                             else:
                                                                                               "products match"}.
                </p>
                <.td_button
                  id="products-switch-tab"
                  label={"Show #{other_tab(@status_tab)}"}
                  patch={
                    ~p"/manufacturer/products?#{product_query(assigns, status: other_tab(@status_tab), page: nil)}"
                  }
                />
              <% @search != "" or @serials_filter != "" -> %>
                <p class="td-empty-title">Nothing matches</p>

                <p class="td-note">Try a different search or clear the active filters.</p>
                <.td_button id="products-clear-filters" phx-click="reset" label="Clear filters" />
              <% true -> %>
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

                <th class="is-num">Serials generated</th>

                <th><span class="sr-only">Actions</span></th>
              </tr>
            </thead>

            <tbody hidden={@products_status != :loading} id="manufacturer-products-loading">
              <tr class="sr-only">
                <td colspan="4">Loading products from GS1</td>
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

                <td><span class="td-skeleton-block td-skeleton-cell is-mid" /></td>
              </tr>
            </tbody>

            <tbody :if={@products_status == :ready}>
              <tr
                :for={%{product: product, serial_count: serials} <- @rows}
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
                  <span
                    :if={@status_tab == "all" and product.status != "active"}
                    id={"product-#{product.id}-inactive"}
                  >
                    <.td_badge tone="neutral" label="Inactive" />
                  </span>
                  <span :if={product.description} class="td-sub td-s12">{product.description}</span>
                </td>

                <td>
                  <.td_pid id={"product-#{product.id}-gtin"} label={product.gtin} mono>
                    <:peek>
                      <.td_peek kind="GTIN" title={product.gtin} subtitle={product.name} mono>
                        <:row :if={product.brand_owner} label="Brand owner">
                          {product.brand_owner}
                        </:row>

                        <:row label="Serials generated">{number(serials)}</:row>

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
                            :if={product.status == "active"}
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
                    aria-label={"View #{number(serials)} serials generated for #{product.name}"}
                  >
                    {number(serials)}
                  </.link>
                  <span :if={serials == 0} id={"product-#{product.id}-serial-count"}>0</span>
                </td>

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
                    :if={product.status == "active"}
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
