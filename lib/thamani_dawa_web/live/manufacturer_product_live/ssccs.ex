defmodule ThamaniDawaWeb.ManufacturerProductLive.Ssccs do
  @moduledoc """
  Shipper SSCCs for one product. Each row prints its own shipper label.
  Build a pallet stays a placeholder until that step is decided.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.PalletSite

  def mount(%{"gtin" => gtin}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    product = Manufacturing.get_product_by_gtin!(organization_id, gtin)
    rows = Manufacturing.list_sscc_groups(organization_id, product.id)

    {:ok,
     socket
     |> assign(:page_title, "Shipper SSCCs")
     |> assign(:pallet_site, PalletSite.current(socket.assigns.current_scope))
     |> assign(:product, product)
     |> assign(:rows, rows)
     |> assign(:batch, "")
     |> assign(:pallet, "")
     |> assign(:label_sscc, nil)}
  end

  def handle_params(params, _url, socket) do
    batch = params["batch"] || ""

    fallback =
      if batch == "",
        do: ~p"/manufacturer/products",
        else: ~p"/manufacturer/products/#{socket.assigns.product.gtin}/serials?#{%{batch: batch}}"

    {:noreply,
     socket
     |> assign(:batch, batch)
     |> assign(:pallet, params["pallet"] || "")
     |> assign(:search, params["search"] || "")
     |> assign(:back_path, ThamaniDawaWeb.ReturnTo.path(params, fallback))}
  end

  def handle_event("open_label", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {sscc_id, ""} ->
        case Enum.find(socket.assigns.rows, &(&1.sscc.id == sscc_id)) do
          %{sscc: sscc} -> {:noreply, assign(socket, :label_sscc, sscc)}
          nil -> {:noreply, socket}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("close_label", _params, socket),
    do: {:noreply, assign(socket, :label_sscc, nil)}

  def handle_event("filter", params, socket) do
    {:noreply, push_patch(socket, to: filter_path(socket.assigns, params))}
  end

  def handle_event("search", params, socket) do
    {:noreply, push_patch(socket, to: filter_path(socket.assigns, params), replace: true)}
  end

  def handle_event("export_csv", _params, socket) do
    rows = visible(socket.assigns)
    header = "sscc,batch,units,packed_at,pallet,state\n"

    body =
      Enum.map_join(rows, "\n", fn %{sscc: sscc, serial_count: count} ->
        [
          sscc.code,
          sscc.batch,
          count,
          ThamaniDawaWeb.TimeFormat.datetime(sscc.inserted_at),
          (sscc.pallet && sscc.pallet.code) || "",
          if(sscc.pallet, do: "on_pallet", else: "packed")
        ]
        |> Enum.map_join(",", &csv_cell/1)
      end)

    {:noreply,
     push_event(socket, "td:csv", %{
       filename: "shippers-#{socket.assigns.product.gtin}.csv",
       content: header <> body <> "\n"
     })}
  end

  defp filter_path(assigns, changes) do
    query =
      %{"batch" => assigns.batch, "pallet" => assigns.pallet, "search" => assigns.search}
      |> Map.merge(Map.take(changes, ["batch", "pallet", "search"]))
      |> Map.put("return_to", assigns.back_path)
      |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

    ~p"/manufacturer/products/#{assigns.product.gtin}/ssccs?#{query}"
  end

  defp csv_cell(nil), do: ""
  defp csv_cell(value), do: value |> to_string() |> String.replace(",", " ")

  defp visible(%{rows: rows, batch: batch, pallet: pallet, search: search}) do
    query = search |> String.trim() |> String.downcase()

    rows
    |> Enum.filter(fn %{sscc: sscc} -> batch in ["", nil] or sscc.batch == batch end)
    |> Enum.filter(fn %{sscc: sscc} ->
      case pallet do
        "" -> true
        "none" -> is_nil(sscc.pallet)
        "any" -> true
        code -> sscc.pallet && sscc.pallet.code == code
      end
    end)
    |> Enum.filter(fn %{sscc: sscc} ->
      query == "" or
        Enum.any?([sscc.code, sscc.batch, sscc.pallet && sscc.pallet.code], fn value ->
          value |> to_string() |> String.downcase() |> String.contains?(query)
        end)
    end)
  end

  defp site_loose(_rows, nil), do: 0

  defp site_loose(rows, site) do
    Enum.count(rows, fn %{sscc: sscc} ->
      is_nil(sscc.pallet) and String.trim(sscc.from_gln || "") == site.gln
    end)
  end

  def render(assigns) do
    rows = visible(assigns)
    on_pallet = Enum.count(rows, & &1.sscc.pallet)
    batches = assigns.rows |> Enum.map(& &1.sscc.batch) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    pallets =
      assigns.rows
      |> Enum.map(&(&1.sscc.pallet && &1.sscc.pallet.code))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    units = Enum.sum(Enum.map(rows, & &1.serial_count))

    assigns =
      assigns
      |> assign(:visible, rows)
      |> assign(:on_pallet, on_pallet)
      |> assign(:loose, length(rows) - on_pallet)
      |> assign(:site_loose, site_loose(rows, assigns.pallet_site))
      |> assign(:batches, batches)
      |> assign(:pallets, pallets)
      |> assign(:units, units)

    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/products"}
      crumb="Shipper SSCCs"
      crumb_parent={@product.name}
    >
      <.td_csv_download id="sscc-csv" />
      <.td_back_link
        id="ssccs-back"
        to={@back_path}
        label={if @batch == "", do: "Back to Products", else: "Back to batch #{@batch}"}
      />
      <div class="td-idh">
        <div>
          <h1 class="td-idh-title">Shipper SSCCs</h1>

          <p class="td-idh-sub">
            {@product.name} · GTIN <span class="font-mono">{@product.gtin}</span>
            · {number(length(@visible))} shippers · {number(@units)} units
          </p>
        </div>

        <div class="td-idh-actions">
          <.td_button
            :if={@pallet_site && @site_loose > 0}
            id="build-pallet"
            variant="primary"
            glyph="stack"
            label="Build a pallet"
            navigate={~p"/manufacturer/aggregations/pallets/new"}
          />
          <.td_button
            :if={@pallet_site && @site_loose == 0}
            id="build-pallet"
            variant="primary"
            glyph="stack"
            label="Build a pallet"
            disabled
          />
        </div>
      </div>

      <div :if={@rows == []} id="manufacturer-sscc-empty-state" class="td-pad">
        <div class="td-card td-empty-card td-pad">
          <p class="td-empty-title">No shipper SSCCs yet</p>

          <p class="td-note">Shipper SSCCs are created when you pack serials into a shipper.</p>

          <.td_button
            id="pack-a-shipper"
            variant="primary"
            label="Pack a shipper"
            navigate={~p"/manufacturer/products/#{@product.gtin}/serials"}
          />
        </div>
      </div>

      <div class="td-toolbar">
        <.td_table_search
          id="sscc-search"
          value={@search}
          placeholder="Search shipper SSCC, batch, or pallet"
        />
        <form id="sscc-filters" phx-change="filter">
          <input type="hidden" name="return_to" value={@back_path} />
          <.td_select
            id="sscc-batch-filter"
            name="batch"
            label="Batch"
            value={@batch}
            prompt="Any batch"
            options={Enum.map(@batches, &{&1, &1})}
          />
          <.td_select
            id="sscc-pallet-filter"
            name="pallet"
            label="Pallet"
            value={@pallet}
            prompt="Any"
            options={[{"Not on a pallet", "none"} | Enum.map(@pallets, &{&1, &1})]}
          />
          <span class="td-toolbar-count">{number(@on_pallet)} on a pallet · {number(@loose)} not on a pallet</span>
          <.td_button
            id="export-ssccs"
            type="button"
            glyph="download-simple"
            label="Export CSV"
            phx-click="export_csv"
          />
        </form>
      </div>

      <div :if={@rows != []}>
        <table class="td-rows" id="manufacturer-product-ssccs">
          <thead>
            <tr>
              <th>Shipper SSCC</th><th>Batch</th><th>Units</th><th>Packed (EAT)</th><th>
                Pallet SSCC
              </th><th>State</th><th></th>
            </tr>
          </thead>

          <tbody>
            <tr :if={@visible == []} id="sscc-filter-empty">
              <td colspan="7">No shippers match these filters.</td>
            </tr>

            <tr :for={%{sscc: sscc, serial_count: count} <- @visible} id={"shipper-row-#{sscc.id}"}>
              <td class="font-mono">
                <.link navigate={
                  ~p"/manufacturer/sscc/#{sscc.id}/serials?#{%{return_to: ~p"/manufacturer/products/#{@product.gtin}/ssccs"}}"
                }>
                  {sscc.code}
                </.link>
              </td>

              <td class="font-mono">{sscc.batch}</td>

              <td>{number(count)}</td>

              <td>{ThamaniDawaWeb.TimeFormat.short_datetime(sscc.inserted_at)}</td>

              <td class="font-mono">
                {if sscc.pallet, do: sscc.pallet.code, else: "Not on a pallet"}
              </td>

              <td>
                <.td_badge :if={sscc.pallet} tone="success" label="On pallet" />
                <.td_badge :if={!sscc.pallet} tone="neutral" label="Packed" />
              </td>

              <td>
                <.td_button
                  id={"print-label-#{sscc.id}"}
                  glyph="printer"
                  label="Print label"
                  phx-click="open_label"
                  phx-value-id={sscc.id}
                />
              </td>
            </tr>
          </tbody>
        </table>

        <p class="td-note td-pad">
          Showing 1 to {number(length(@visible))} of {number(length(@visible))} shipper SSCCs
        </p>
      </div>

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
