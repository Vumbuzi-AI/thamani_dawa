defmodule ThamaniDawaWeb.ManufacturerShipmentLive.List do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DateRangeFilter

  @tabs [
    {"", "All"},
    {"submitted", "Awaiting review"},
    {"draft", "Drafts"},
    {"approved", "Approved"},
    {"rejected", "Rejected"},
    {"cancelled", "Cancelled"}
  ]

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Shipments")
     |> assign(:tabs, @tabs)
     |> stream(:shipments, [])}
  end

  def handle_params(params, _url, socket) do
    filters = %{
      "status" => valid_status(params["status"]),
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

  def handle_event("set_filter", %{"field" => "status", "value" => value}, socket),
    do: {:noreply, push_patch(socket, to: filter_path(socket, %{"status" => value}))}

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

  defp load_shipments(socket) do
    f = socket.assigns.filters
    organization_id = socket.assigns.current_scope.organization_id
    {date_from, date_to} = DateRangeFilter.resolve(f["date"], f["date_from"], f["date_to"])

    opts = %{
      status: f["status"],
      search: f["search"],
      date_from: date_from,
      date_to: date_to,
      shipped_since: if(f["shipped"] == "7d", do: Manufacturing.recent_dispatch_cutoff()),
      page: socket.assigns.page
    }

    packed = Manufacturing.list_shipments_page(organization_id, opts)

    reporting_statuses =
      Manufacturing.shipment_reporting_statuses(
        organization_id,
        Enum.map(packed.entries, & &1.id)
      )

    rows =
      (Enum.map(packed.entries, &packed_row(&1, reporting_statuses)) ++
         Enum.map(legacy_shipments(organization_id, opts), &legacy_row/1))
      |> Enum.sort_by(& &1.updated_at, {:desc, DateTime})

    socket
    |> assign(:page_info, Map.delete(packed, :entries))
    |> stream(:shipments, rows, reset: true)
  end

  defp legacy_shipments(_organization_id, %{shipped_since: %DateTime{}}), do: []

  defp legacy_shipments(organization_id, opts) do
    opts = opts |> Map.put(:participant_tier, "manufacturer") |> Map.put(:page, 1)

    Distributor.list_shipments(organization_id, opts).entries
  end

  defp packed_row(shipment, reporting_statuses) do
    %{
      id: "m-#{shipment.id}",
      reference: shipment.reference,
      order_number: shipment.order_number,
      status: physical_status(shipment),
      reporting_status: Map.get(reporting_statuses, shipment.id, "not_submitted"),
      legacy?: false,
      origin_company: shipment.origin_company,
      destination_company: shipment.destination_company,
      shipper_count: length(shipment.shipper_ssccs),
      updated_at: shipment.updated_at,
      path: ~p"/manufacturer/shipments/#{shipment.id}"
    }
  end

  defp legacy_row(shipment) do
    %{
      id: "d-#{shipment.id}",
      reference: shipment.reference,
      order_number: shipment.order_number,
      status: legacy_status(shipment.status),
      reporting_status: nil,
      legacy?: true,
      origin_company: shipment.origin_company,
      destination_company: shipment.destination_company,
      shipper_count: length(shipment.shippers),
      updated_at: shipment.updated_at,
      path: ~p"/manufacturer/shipments/legacy/#{shipment.id}"
    }
  end

  defp physical_status(%{goods_receipt: %{number: number}})
       when is_binary(number) and number != "",
       do: "received"

  defp physical_status(shipment), do: legacy_status(shipment.status)

  defp legacy_status("submitted"), do: "ready to dispatch"
  defp legacy_status("approved"), do: "dispatched"
  defp legacy_status(status), do: status

  defp filter_path(socket, changes), do: shipment_path(Map.merge(socket.assigns.filters, changes))
  defp pagination_path(filters), do: shipment_path(filters)

  defp shipment_path(filters),
    do:
      ~p"/manufacturer/shipments?#{filters |> Enum.reject(fn {_k, v} -> v in [nil, ""] end) |> Map.new()}"

  defp valid_status(status) when status in ~w(draft submitted approved rejected cancelled),
    do: status

  defp valid_status(_), do: ""

  defp page_number(params) do
    case Integer.parse(params["page"] || "1") do
      {n, ""} when n > 0 -> n
      _ -> 1
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
      crumb="Shipments"
    >
      <:search>
        <form id="manufacturer-shipment-search" phx-change="search" phx-submit="search">
          <.td_search
            name="search"
            value={@filters["search"]}
            placeholder="Search order, reference, GLN, customer, GTIN or SSCC"
            shortcut="⌘K"
            phx-debounce="300"
          />
        </form>
      </:search>
      <.td_list_page
        title="Shipments"
        subtitle="Create a consignment from packed stock, then dispatch it when it leaves the plant."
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
          <.td_filter_menu
            id="manufacturer-shipments"
            field="status"
            label="Status"
            value={@filters["status"]}
            options={@tabs}
          />
          <.td_date_filter
            id="manufacturer-shipments-date"
            label="Date"
            preset={@filters["date"]}
            date_from={@filters["date_from"]}
            date_to={@filters["date_to"]}
          />
          <span class="flex-1"></span>
        </:filters>

        <div :if={@filters["shipped"] == "7d"} id="shipped-filter-note" class="td-pad td-note">
          Showing shipments dispatched in the last 7 days.
          <.link patch={~p"/manufacturer/shipments"} class="td-table-link">Show all</.link>
        </div>

        <.td_data_table
          id="manufacturer-shipments"
          rows={@streams.shipments}
          row_id={fn {id, _shipment} -> id end}
        >
          <:col :let={{_id, shipment}} label="Order">
            <.td_pid
              id={"shipment-#{shipment.id}-order"}
              label={shipment.order_number}
              mono
              navigate={shipment.path}
            >
              <:peek>
                <.td_peek
                  kind="Order"
                  title={shipment.order_number}
                  subtitle={shipment.reference}
                  icon="clipboard-text"
                >
                  <:row label="From">{shipment.origin_company}</:row>
                  <:row label="To">{shipment.destination_company}</:row>
                  <:row label="Shippers">{shipment.shipper_count}</:row>
                  <:action>
                    <.td_button label="Review" navigate={shipment.path} />
                  </:action>
                </.td_peek>
              </:peek>
            </.td_pid>
          </:col>
          <:col :let={{_id, shipment}} label="Status">
            <div class="flex flex-wrap items-center gap-2">
              <.td_badge
                tone={status_tone(shipment.status)}
                label={Phoenix.Naming.humanize(shipment.status)}
              />
              <.td_badge :if={shipment.legacy?} tone="neutral" label="Legacy" />
            </div>
          </:col>
          <:col :let={{_id, shipment}} label="EPCIS">
            <.td_badge
              :if={shipment.reporting_status}
              tone={reporting_tone(shipment.reporting_status)}
              label={Phoenix.Naming.humanize(shipment.reporting_status)}
            />
            <span :if={!shipment.reporting_status} class="td-note">—</span>
          </:col>
          <:col :let={{_id, shipment}} label="From">{shipment.origin_company}</:col>
          <:col :let={{_id, shipment}} label="To">{shipment.destination_company}</:col>
          <:col :let={{_id, shipment}} label="Last updated">{date_time(shipment.updated_at)}</:col>
          <:action :let={{_id, shipment}}>
            <.td_button
              id={"review-#{shipment.id}"}
              variant="secondary"
              label={if(shipment.legacy?, do: "View", else: "Review")}
              navigate={shipment.path}
            />
          </:action>
          <:empty>
            <.td_empty
              icon="truck"
              title="No shipments here"
              hint="Nothing matches this status and filter combination yet."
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

  defp status_tone("approved"), do: "success"
  defp status_tone("received"), do: "success"
  defp status_tone("dispatched"), do: "success"
  defp status_tone("submitted"), do: "warning"
  defp status_tone("ready to dispatch"), do: "warning"
  defp status_tone("rejected"), do: "danger"
  defp status_tone(_), do: "neutral"

  defp reporting_tone(status) when status in ~w(accepted warning), do: "success"
  defp reporting_tone(status) when status in ~w(pending blocked), do: "warning"
  defp reporting_tone(status) when status in ~w(rejected dead), do: "danger"
  defp reporting_tone(_status), do: "neutral"
end
