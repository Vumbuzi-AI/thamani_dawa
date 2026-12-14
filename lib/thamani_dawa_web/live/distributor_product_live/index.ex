defmodule ThamaniDawaWeb.DistributorProductLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Batches
  alias ThamaniDawa.Products
  alias ThamaniDawa.Products.Product
  alias ThamaniDawa.Sites
  alias ThamaniDawa.Sites.Site
  alias ThamaniDawaWeb.DistributorPagination
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.SiteScoping

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    sites = Sites.list_sites(organization_id)

    warehouse_ids =
      sites |> Enum.filter(&(Site.distribution?(&1) and &1.is_active)) |> Enum.map(& &1.id)

    {:ok,
     socket
     |> assign(:search, "")
     |> assign(:page_number, 1)
     |> assign(:warehouse_ids, warehouse_ids)}
  end

  def handle_params(params, _url, socket) do
    form =
      if socket.assigns.live_action == :new do
        to_form(Product.changeset(%Product{}, %{"uom" => "C62"}), as: :product)
      else
        nil
      end

    {:noreply,
     socket
     |> assign(:search, Map.get(params, "search", ""))
     |> assign(:page_number, DistributorPagination.page_number(params))
     |> assign(:form, form)
     |> reload_products()}
  end

  def handle_event("validate", %{"product" => attrs}, socket) do
    changeset =
      Map.put(Product.changeset(%Product{}, stock_unit_attrs(attrs)), :action, :validate)

    {:noreply, assign(socket, :form, to_form(changeset, as: :product))}
  end

  def handle_event("save", %{"product" => attrs}, socket) do
    scope = socket.assigns.current_scope

    case Products.create_product(scope, scope.organization_id, stock_unit_attrs(attrs)) do
      {:ok, _product} ->
        {:noreply,
         socket
         |> put_flash(:info, "Product added.")
         |> reload_products()
         |> push_patch(to: ~p"/distributor/products")}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :product))}
    end
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, socket |> assign(:search, search) |> assign(:page_number, 1) |> reload_products()}
  end

  defp stock_unit_attrs(attrs) do
    if attrs["uom"] in [nil, ""], do: Map.put(attrs, "uom", "C62"), else: attrs
  end

  defp reload_products(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    search = String.downcase(String.trim(socket.assigns.search))
    products = Products.list_products(organization_id)

    summary =
      Batches.stock_summary_by_product(
        organization_id,
        Enum.map(products, & &1.id),
        stock_site_ids(socket)
      )

    rows =
      products
      |> Enum.filter(&matches_product?(&1, search))
      |> Enum.map(fn product ->
        stock = Map.get(summary, product.id, %{batch_count: 0, total_remaining: 0})

        %{
          id: product.id,
          product: product,
          batch_count: stock.batch_count,
          remaining: stock.total_remaining
        }
      end)

    page_info = DistributorPagination.page(rows, socket.assigns.page_number)

    socket
    |> assign(:page_info, page_info)
    |> stream(:products, page_info.entries, reset: true)
  end

  defp pagination_path(search) do
    params = if search in [nil, ""], do: %{}, else: %{"search" => search}
    ~p"/distributor/products?#{params}"
  end

  defp page_path(path, page) do
    uri = URI.parse(path)
    params = Map.put(URI.decode_query(uri.query || ""), "page", Integer.to_string(page))
    %{uri | query: URI.encode_query(params)} |> URI.to_string()
  end

  defp stock_site_ids(socket) do
    case SiteScoping.default_site_id(socket.assigns.current_scope) do
      nil -> socket.assigns.warehouse_ids
      site_id -> [site_id]
    end
  end

  defp matches_product?(_product, ""), do: true

  defp matches_product?(product, search) do
    Enum.any?(
      [product.generic_name, product.brand_name, product.gtin, product.category],
      &(is_binary(&1) and String.contains?(String.downcase(&1), search))
    )
  end

  defp product_name(product), do: product.generic_name || product.brand_name || "(unnamed)"
  defp money(nil), do: "—"
  defp money(value), do: "KES #{number(value)}"

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/products"}
    >
      <.td_list_page
        title="Products"
        subtitle="The products this warehouse distributes."
      >
        <:actions>
          <.button
            id="add-distributor-product"
            variant="primary"
            patch={~p"/distributor/products/new"}
          >
            <.icon name="hero-plus" class="size-4" /> Add product
          </.button>
        </:actions>
        <:filters>
          <.td_table_search
            id="distributor-product-search"
            class="is-full"
            value={@search}
            debounce="200"
            placeholder="Search product, GTIN or category"
          />
        </:filters>

        <.modal
          :if={@live_action == :new}
          id="distributor-product-modal"
          show
          on_cancel={JS.patch(~p"/distributor/products")}
        >
          <h2 class="text-2xl font-medium tracking-tight text-thamani-forest">Add product</h2>
          <.form
            for={@form}
            id="distributor-product-form"
            phx-change="validate"
            phx-submit="save"
            class="mt-4"
          >
            <div class="grid gap-x-4 sm:grid-cols-2">
              <input type="hidden" name="product[uom]" value="C62" />
              <.input field={@form[:generic_name]} label="Generic name" />
              <.input field={@form[:brand_name]} label="Brand name" />
              <.input field={@form[:gtin]} label="GTIN" required />
              <.input
                field={@form[:net_content_quantity]}
                type="number"
                label="Each pack contains (optional)"
                placeholder="e.g. 20"
                min="1"
              />
              <.input
                field={@form[:net_content_uom]}
                type="select"
                label="What's inside"
                prompt="Tablets, capsules, ml"
                options={[
                  {"Tablets", "U2"},
                  {"Capsules", "AV"},
                  {"Millilitres", "MLT"},
                  {"Pieces", "H87"}
                ]}
              />
              <.input field={@form[:category]} label="Category" />
              <.input field={@form[:manufacturer]} label="Manufacturer" />
              <.input field={@form[:price]} type="number" label="Price (KSh)" min="0" required />
              <.input field={@form[:reorder_level]} type="number" label="Reorder level" min="0" />
            </div>
            <.button class="mt-2" variant="primary">Add product</.button>
          </.form>
        </.modal>

        <div class="mt-5">
          <.table
            id="distributor-products"
            rows={@streams.products}
            row_click={fn {_id, row} -> JS.navigate(~p"/distributor/products/#{row.product.id}") end}
          >
            <:col :let={{_id, product}} label="Product">
              <span class="font-medium text-thamani-forest">
                {product_name(product.product)}
              </span>
            </:col>
            <:col :let={{_id, row}} label="Category">{row.product.category || "—"}</:col>
            <:col :let={{_id, row}} label="Brand">{row.product.brand_name || "—"}</:col>
            <:col :let={{_id, row}} label="Strength" mobile="hidden" tablet="hidden">
              {row.product.strength || "—"}
            </:col>
            <:col :let={{_id, row}} label="Price">{money(row.product.price)}</:col>
            <:col :let={{_id, row}} label="Batches">{number(row.batch_count)}</:col>
            <:col :let={{_id, row}} label="Status">
              <.status_badge status={if row.product.is_active, do: :active, else: :inactive} />
            </:col>
            <:col :let={{_id, row}} label="GTIN">
              <span class="font-mono">{row.product.gtin}</span>
            </:col>
            <:col :let={{_id, row}} label="Unit">{Products.unit_label(row.product.uom)}</:col>
            <:col :let={{_id, row}} label="Reorder level">
              {number(row.product.reorder_level || "—")}
            </:col>
            <:empty_state>
              <.blank_state icon="hero-cube" title="No distributor products yet">
                {if @search == "",
                  do: "Add a GTIN-identified product before receiving stock.",
                  else: "Try a different product name, GTIN, or category."}
              </.blank_state>
            </:empty_state>
          </.table>
        </div>

        <.pagination
          page={@page_info}
          path={pagination_path(@search)}
        />
        <.link
          :if={@page_info.total_pages > 1}
          navigate={page_path(pagination_path(@search), 2)}
          class="td-icon-btn"
          aria-label="Page 2"
        >
          2
        </.link>
      </.td_list_page>
    </Layouts.distributor_shell>
    """
  end
end
