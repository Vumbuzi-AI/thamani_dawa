defmodule ThamaniDawaWeb.ManufacturerProductLive.Show do
  @moduledoc """
  A manufactured product's batches and its most recent shipper SSCCs. Shipper SSCCs are prepared from the aggregation workflow.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Batch
  alias ThamaniDawaWeb.LiveAuthorization

  @recent_shipper_limit 5
  @serial_preview_limit 50

  def mount(%{"id" => id}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    product = Manufacturing.get_product!(organization_id, id)

    {:ok,
     socket
     |> assign(:page_title, product.name)
     |> assign(:product, product)
     |> assign(:label_sscc, nil)
     |> assign(:contents, nil)
     |> assign(:serial_preview_limit, @serial_preview_limit)}
  end

  def handle_params(params, _url, socket) do
    socket =
      socket
      |> assign(:back_path, ThamaniDawaWeb.ReturnTo.path(params, ~p"/manufacturer/products"))
      |> assign(:tab, tab_from(params))
      |> assign(:page_number, page_from(params))
      |> load_batches()
      |> load_shippers()

    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :new_batch, _params) do
    socket
    |> assign(:batch_form, to_form(Manufacturing.change_batch(), as: :batch))
  end

  defp apply_action(socket, :show, _params), do: socket

  def handle_event("validate_batch", %{"batch" => params}, socket) do
    changeset = Map.put(Manufacturing.change_batch(%Batch{}, params), :action, :validate)
    {:noreply, assign(socket, :batch_form, to_form(changeset, as: :batch))}
  end

  def handle_event("save_batch", %{"batch" => params}, socket) do
    scope = socket.assigns.current_scope
    product_id = socket.assigns.product.id

    case Manufacturing.create_batch(scope, scope.organization_id, product_id, params) do
      {:ok, batch} ->
        {:noreply,
         socket
         |> put_flash(:info, "Batch #{batch.batch_no} added.")
         |> push_patch(to: ~p"/manufacturer/products/#{product_id}")}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, changeset} ->
        {:noreply, assign(socket, :batch_form, to_form(changeset, as: :batch))}
    end
  end

  def handle_event("open_label", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {sscc_id, ""} ->
        sscc = Enum.find(socket.assigns.recent_shippers, &(&1.sscc.id == sscc_id))

        case sscc do
          nil -> {:noreply, socket}
          %{sscc: sscc} -> {:noreply, assign(socket, :label_sscc, sscc)}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("show_serials", %{"id" => id}, socket) do
    contents =
      Enum.find(socket.assigns.recent_shippers, &(Integer.to_string(&1.sscc.id) == id))

    {:noreply, assign(socket, :contents, contents)}
  end

  def handle_event("close_serials", _params, socket),
    do: {:noreply, assign(socket, :contents, nil)}

  def handle_event("close_label", _params, socket),
    do: {:noreply, assign(socket, :label_sscc, nil)}

  defp load_batches(socket) do
    %{current_scope: scope, product: product, page_number: page_number} = socket.assigns
    page = Manufacturing.paginate_batches(scope.organization_id, product.id, page_number)

    socket
    |> assign(:batch_page, page)
    |> assign(:page_number, page.page_number)
  end

  defp load_shippers(socket) do
    %{current_scope: scope, product: product} = socket.assigns

    socket
    |> assign(:shipper_count, Manufacturing.count_sscc_groups(scope.organization_id, product.id))
    |> assign(
      :recent_shippers,
      Manufacturing.list_sscc_groups(scope.organization_id, product.id,
        limit: @recent_shipper_limit
      )
    )
  end

  defp tab_from(%{"tab" => "shippers"}), do: :shippers
  defp tab_from(_params), do: :batches

  defp page_from(%{"page" => page}) when is_binary(page) do
    case Integer.parse(page) do
      {number, ""} when number > 0 -> number
      _ -> 1
    end
  end

  defp page_from(_params), do: 1

  defp product_path(product, back_path, query) do
    query =
      if back_path == ~p"/manufacturer/products",
        do: query,
        else: query ++ [return_to: back_path]

    ~p"/manufacturer/products/#{product.id}?#{query}"
  end

  defp tab_query(:shippers, _page_number), do: [tab: "shippers"]
  defp tab_query(:batches, 1), do: []
  defp tab_query(:batches, page_number), do: [page: page_number]

  def render(assigns) do
    assigns =
      assign(
        assigns,
        :return_to,
        product_path(
          assigns.product,
          assigns.back_path,
          tab_query(assigns.tab, assigns.page_number)
        )
      )

    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/products"}
      crumb="Products"
    >
      <.td_back_link
        id="product-back"
        to={@back_path}
        label={ThamaniDawaWeb.ReturnTo.label(@back_path, "Back to Products")}
      />
      <.td_detail_page
        title={@product.name}
        subtitle={"#{@product.gtin} · #{@product.description}"}
      >
        <:actions>
          <.td_button
            variant="primary"
            label="Generate serials"
            patch={~p"/manufacturer/products/#{@product.gtin}/serials/new"}
            tip="Issue a GS1 batch and DataMatrix serials. You will set quantity, dates, and facility."
          />
        </:actions>
        <.td_key_value label="GTIN" value={@product.gtin} mono />
        <.td_key_value label="Description" value={@product.description} />
        <:body>
          <nav class="td-tabs" aria-label="Product records">
            <.td_tab
              id="product-tab-batches"
              label="Batches"
              count={@batch_page.total_entries}
              active={@tab == :batches}
              aria-current={@tab == :batches && "page"}
              patch={product_path(@product, @back_path, [])}
            />
            <.td_tab
              id="product-tab-shippers"
              label="Shippers"
              count={@shipper_count}
              active={@tab == :shippers}
              aria-current={@tab == :shippers && "page"}
              patch={product_path(@product, @back_path, tab: "shippers")}
            />
          </nav>

          <section :if={@tab == :batches} id="product-batches">
            <.td_data_table
              id="manufacturer-batches"
              rows={@batch_page.entries}
              row_id={fn {batch, _} -> "manufacturer-batch-#{batch.id}" end}
            >
              <:col :let={{batch, _serial_count}} label="Batch no.">
                <.link
                  id={"manufacturer-batch-#{batch.id}-open"}
                  navigate={~p"/manufacturer/batches/#{batch.id}?#{%{return_to: @return_to}}"}
                  class="td-table-link font-mono"
                >
                  {batch.batch_no}
                </.link>
              </:col>
              <:col :let={{batch, _serial_count}} label="Production">
                {ThamaniDawaWeb.TimeFormat.date(batch.production_date)}
              </:col>
              <:col :let={{batch, _serial_count}} label="Expiry">
                {ThamaniDawaWeb.TimeFormat.date(batch.expiry_date)}
              </:col>
              <:col :let={{_batch, serial_count}} label="Serials">{serial_count}</:col>
              <:empty>
                <.td_empty
                  icon="stack"
                  title="No batches yet"
                  hint="Generate serials to record the first batch for this product."
                >
                  <:action>
                    <.td_button
                      variant="secondary"
                      glyph="arrow-right"
                      label="Generate serials"
                      patch={~p"/manufacturer/products/#{@product.gtin}/serials/new"}
                    />
                  </:action>
                </.td_empty>
              </:empty>
            </.td_data_table>
            <.pagination
              id="product-batches-pagination"
              page={@batch_page}
              path={product_path(@product, @back_path, [])}
              noun="batches"
              patch
            />
          </section>

          <section :if={@tab == :shippers} id="product-recent-shippers">
            <.td_card_header :if={@shipper_count > 0} title="Recent shippers" />
            <div class="overflow-x-auto">
              <.td_data_table
                id="product-shippers"
                class="[&_tbody_tr:not(.td-data-empty)]:whitespace-nowrap [&_td]:px-2! [&_th]:px-2! [&_td:first-child]:pl-4! [&_th:first-child]:pl-4!"
                rows={@recent_shippers}
                row_id={fn %{sscc: sscc} -> "product-shipper-#{sscc.id}" end}
              >
                <:col :let={%{sscc: sscc}} label="SSCC">
                  <.link
                    id={"product-sscc-#{sscc.id}-open"}
                    navigate={~p"/manufacturer/sscc/#{sscc.id}/serials?#{%{return_to: @return_to}}"}
                    class="td-table-link font-mono"
                  >
                    {sscc.code}
                  </.link>
                </:col>
                <:col :let={%{sscc: sscc}} label="Batch">
                  <span :if={sscc.batches == []}>{sscc.batch || "—"}</span>
                  <span :for={{batch, index} <- Enum.with_index(sscc.batches)}>
                    <span :if={index > 0}>, </span>
                    <.link
                      id={"product-sscc-#{sscc.id}-batch-#{batch.id}"}
                      navigate={~p"/manufacturer/batches/#{batch.id}?#{%{return_to: @return_to}}"}
                      class="td-table-link font-mono"
                    >
                      {batch.batch_no}
                    </.link>
                  </span>
                </:col>
                <:col :let={%{serial_count: serial_count}} label="Units">{serial_count}</:col>
                <:col :let={%{sscc: sscc}} label="Pallet">
                  <.link
                    :if={sscc.pallet}
                    id={"product-sscc-#{sscc.id}-pallet"}
                    navigate={
                      ~p"/manufacturer/aggregations/pallets/#{sscc.pallet.id}?#{%{return_to: @return_to}}"
                    }
                    class="td-table-link font-mono"
                  >
                    {sscc.pallet.code || "Pallet #{sscc.pallet.id}"}
                  </.link>
                  <span :if={!sscc.pallet}>—</span>
                </:col>
                <:action :let={%{sscc: sscc}}>
                  <div class="flex items-center justify-end gap-2">
                    <.td_button
                      id={"product-sscc-#{sscc.id}-view-serials"}
                      variant="secondary"
                      label="View serials"
                      phx-click="show_serials"
                      phx-value-id={sscc.id}
                    />
                    <.td_button
                      id={"product-sscc-label-#{sscc.id}"}
                      variant="secondary"
                      label="Print label"
                      phx-click="open_label"
                      phx-value-id={sscc.id}
                    />
                  </div>
                </:action>
                <:empty>
                  <.td_empty
                    icon="package"
                    title="No SSCCs yet"
                    hint="Prepare shipper labels from the batch aggregation workflow."
                  >
                    <:action>
                      <.td_button
                        variant="secondary"
                        glyph="arrow-right"
                        label="Open aggregation"
                        navigate={~p"/manufacturer/aggregations"}
                      />
                    </:action>
                  </.td_empty>
                </:empty>
              </.td_data_table>
            </div>
            <div :if={@shipper_count > length(@recent_shippers)} class="px-4 py-3">
              <.link
                id="product-shippers-view-all"
                navigate={~p"/manufacturer/products/#{@product.gtin}/ssccs"}
                class="td-table-link text-sm"
              >
                View all {@shipper_count} shippers
              </.link>
            </div>
          </section>
        </:body>
      </.td_detail_page>

      <.td_modal
        :if={@contents}
        id="product-shipper-serials-modal"
        show
        title="Shipper serials"
        subtitle={"SSCC #{@contents.sscc.code} · Batch #{@contents.sscc.batch || "—"} · #{@contents.serial_count} #{if @contents.serial_count == 1, do: "unit", else: "units"}"}
        on_cancel={JS.push("close_serials")}
      >
        <:body>
          <p :if={@contents.serials == []} class="td-note">No serials recorded for this shipper.</p>
          <div id="product-shipper-serials-list" class="flex max-h-80 flex-wrap gap-2 overflow-y-auto">
            <span
              :for={serial <- Enum.take(@contents.serials, @serial_preview_limit)}
              class="td-mono rounded-md border border-td-hairline bg-td-wash px-2 py-1 text-xs"
            >
              {serial}
            </span>
          </div>
          <p
            :if={@contents.serial_count > @serial_preview_limit}
            id="product-shipper-serials-more"
            class="td-note mt-3"
          >
            Showing {@serial_preview_limit} of {@contents.serial_count}. Export the CSV to see the rest.
          </p>
        </:body>
        <:footer>
          <.td_button
            id="product-shipper-serials-export"
            variant="primary"
            glyph="download-simple"
            label="Export XLSX"
            href={~p"/manufacturer/sscc/#{@contents.sscc.id}/export"}
          />
        </:footer>
      </.td_modal>

      <ThamaniDawaWeb.ManufacturerSsccLive.Label.modal
        :if={@label_sscc}
        sscc={@label_sscc}
        product_name={@product.name}
        on_cancel={JS.push("close_label")}
      />
    </Layouts.manufacturer_shell>
    """
  end
end
