defmodule ThamaniDawaWeb.ManufacturerShipmentLive.List do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DateRangeFilter

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Shipments")
     |> stream(:shipments, [])}
  end

  def handle_params(params, _url, socket) do
    filters = %{
      "search" => params["search"] || "",
      "date" => DateRangeFilter.valid_preset(params["date"]),
      "date_from" => params["date_from"] || "",
      "date_to" => params["date_to"] || "",
      "shipped" => if(params["shipped"] == "7d", do: "7d", else: "")
    }

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:page, page_number(params))
     |> load_shipments()}
  end

  def handle_event("refresh", _params, socket) do
    {:noreply,
     socket
     |> load_shipments()
     |> put_flash(:info, "Shipments refreshed.")}
  end

  def handle_event("search", %{"search" => search}, socket),
    do: {:noreply, push_patch(socket, to: filter_path(socket, %{"search" => search}))}

  def handle_event("set_date_preset", %{"value" => value}, socket) do
    {:noreply,
     push_patch(socket,
       to: filter_path(socket, %{"date" => value, "date_from" => "", "date_to" => ""})
     )}
  end

  def handle_event("apply_date_range", params, socket) do
    from = params["date_from"] || ""
    to = params["date_to"] || ""
    preset = if from == "" and to == "", do: "", else: "custom"

    {:noreply,
     push_patch(
       socket,
       to: filter_path(socket, %{"date" => preset, "date_from" => from, "date_to" => to})
     )}
  end

  @page_size 20

  defp load_shipments(socket) do
    f = socket.assigns.filters
    organization_id = socket.assigns.current_scope.organization_id
    {date_from, date_to} = DateRangeFilter.resolve(f["date"], f["date_from"], f["date_to"])

    opts = %{
      status: "approved",
      search: f["search"],
      date_from: date_from,
      date_to: date_to,
      shipped_since: if(f["shipped"] == "7d", do: Manufacturing.recent_dispatch_cutoff()),
      page: socket.assigns.page
    }

    page = max(socket.assigns.page || 1, 1)
    window = Map.merge(opts, %{page: 1, page_size: page * @page_size})
    packed = Manufacturing.list_shipments_page(organization_id, window)
    legacy = legacy_shipments(organization_id, window)

    total_entries = packed.total_entries + legacy.total_entries
    total_pages = max(ceil(total_entries / @page_size), 1)
    page_number = min(page, total_pages)

    rows =
      (Enum.map(packed.entries, &packed_row/1) ++ Enum.map(legacy.entries, &legacy_row/1))
      |> Enum.sort_by(& &1.updated_at, {:desc, DateTime})
      |> Enum.slice((page_number - 1) * @page_size, @page_size)

    socket
    |> assign(:page_info, %{
      page_number: page_number,
      page_size: @page_size,
      total_pages: total_pages,
      total_entries: total_entries
    })
    |> stream(:shipments, rows, reset: true)
  end

  defp legacy_shipments(_organization_id, %{shipped_since: %DateTime{}}),
    do: %{entries: [], total_entries: 0}

  defp legacy_shipments(organization_id, opts) do
    Distributor.list_shipments(organization_id, Map.put(opts, :participant_tier, "manufacturer"))
  end

  defp packed_row(shipment) do
    %{
      id: "m-#{shipment.id}",
      reference: shipment.reference,
      order_number: shipment.order_number,
      legacy?: false,
      batch: packed_batches(shipment.shipper_ssccs),
      destination_company: shipment.destination_company || shipment.destination_gln,
      destination_gln: shipment.destination_gln,
      unit_count: packed_unit_count(shipment.shipper_ssccs),
      shipped_at: shipment.shipped_at || shipment.updated_at,
      updated_at: shipment.updated_at,
      path: ~p"/manufacturer/shipments/#{shipment.id}"
    }
  end

  defp legacy_row(shipment) do
    %{
      id: "d-#{shipment.id}",
      reference: shipment.reference,
      order_number: shipment.order_number,
      legacy?: true,
      batch: shipment.shippers |> Enum.map(& &1.batch) |> Enum.reject(&blank?/1) |> Enum.uniq() |> Enum.join(", "),
      destination_company: shipment.destination_company,
      destination_gln: nil,
      unit_count: length(shipment.shippers),
      shipped_at: shipment.updated_at,
      updated_at: shipment.updated_at,
      path: ~p"/manufacturer/shipments/legacy/#{shipment.id}"
    }
  end

  defp packed_batches(shippers) do
    shippers
    |> Enum.flat_map(&(&1.batches || []))
    |> Enum.map(& &1.batch_no)
    |> Enum.reject(&blank?/1)
    |> Enum.uniq()
    |> Enum.join(", ")
  end

  defp packed_unit_count(shippers) do
    pallets = shippers |> Enum.map(& &1.manufacturer_pallet_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    loose = Enum.count(shippers, &is_nil(&1.manufacturer_pallet_id))
    length(pallets) + loose
  end

  defp blank?(value), do: is_nil(value) or String.trim(to_string(value)) == ""

  defp filter_path(socket, changes), do: shipment_path(Map.merge(socket.assigns.filters, changes))
  defp pagination_path(filters), do: shipment_path(filters)

  defp shipment_path(filters),
    do:
      ~p"/manufacturer/shipments?#{filters |> Enum.reject(fn {_k, v} -> v in [nil, ""] end) |> Map.new()}"

  defp page_number(params) do
    case Integer.parse(params["page"] || "1") do
      {n, ""} when n > 0 -> n
      _ -> 1
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
      crumb="Shipments"
    >
      <.td_list_page
        title="Shipments"
        subtitle="Stock that has left the plant."
      >
        <:actions>
          <.td_button
            id="refresh-manufacturer-shipments"
            variant="secondary"
            glyph="arrows-clockwise"
            label="Refresh"
            phx-click="refresh"
            phx-disable-with="Refreshing…"
          />
          <.td_button
            id="create-manufacturer-shipment-from-ssccs"
            variant="primary"
            label="New shipment"
            navigate={~p"/manufacturer/shipments/create"}
          />
        </:actions>
        <:filters>
          <.td_table_search
            id="manufacturer-shipment-search"
            class="is-grow"
            value={@filters["search"]}
            placeholder="Search shipment, order, destination or GLN"
            debounce="300"
          />
          <.td_date_filter
            id="manufacturer-shipments-date"
            label="Date"
            preset={@filters["date"]}
            date_from={@filters["date_from"]}
            date_to={@filters["date_to"]}
          />
        </:filters>

        <div :if={@filters["shipped"] == "7d"} id="shipped-filter-note" class="td-pad td-note">
          Showing shipments dispatched in the last 7 days.
          <.link patch={~p"/manufacturer/shipments"} class="td-table-link">Show all</.link>
        </div>

        <.td_data_table
          id="manufacturer-shipments"
          rows={@streams.shipments}
          row_id={fn {id, _shipment} -> id end}
          row_click={fn {_id, shipment} -> JS.navigate(shipment.path) end}
        >
          <:col :let={{_id, shipment}} label="Shipment">
            <.link
              id={"shipment-#{shipment.id}-link"}
              navigate={shipment.path}
              class="td-table-link td-mono"
            >
              {shipment.reference}
            </.link>
            <div :if={shipment.order_number} class="td-hint">{shipment.order_number}</div>
          </:col>
          <:col :let={{_id, shipment}} label="Batch">{present_or_dash(shipment.batch)}</:col>
          <:col :let={{_id, shipment}} label="Destination">
            <div>{present_or_dash(shipment.destination_company)}</div>
            <div :if={shipment.destination_gln} class="td-hint td-mono">
              {shipment.destination_gln}
            </div>
          </:col>
          <:col :let={{_id, shipment}} label="Units">{shipment.unit_count}</:col>
          <:col :let={{_id, shipment}} label="Dispatched">{date_time(shipment.shipped_at)}</:col>
          <:empty>
            <.td_empty
              icon="truck"
              title="No shipments yet"
              hint="Dispatched shipments show up here."
            >
              <:action>
                <.td_button
                  id="empty-create-manufacturer-shipment-from-ssccs"
                  variant="primary"
                  label="New shipment"
                  navigate={~p"/manufacturer/shipments/create"}
                />
              </:action>
            </.td_empty>
          </:empty>
        </.td_data_table>
      </.td_list_page>
      <.pagination page={@page_info} path={pagination_path(@filters)} />
    </Layouts.manufacturer_shell>
    """
  end

  defp present_or_dash(value) when is_binary(value) and value != "", do: value
  defp present_or_dash(_value), do: "—"
end
