defmodule ThamaniDawaWeb.DistributorInventoryLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.Inventory
  alias ThamaniDawaWeb.TimeFormat

  @filters %{"near" => :near, "low" => :low}
  @received %{"today" => :today, "week" => :week, "month" => :month, "quarter" => :quarter}
  @received_options [
    {"Any time", ""},
    {"Today", "today"},
    {"Last 7 days", "week"},
    {"Last 30 days", "month"},
    {"Last 90 days", "quarter"}
  ]
  @page_size 15

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(:page_title, "Inventory")
     |> assign(:counts, Inventory.counts(scope.organization_id, scope.current_site_id))
     |> assign(:rows_empty?, true)
     |> assign(:pagination, %{from: 0, to: 0, total: 0, current: 1, pages: 1})
     |> stream(:rows, [])}
  end

  def handle_params(params, _url, socket) do
    filter = Map.get(@filters, params["filter"], :all)
    received = Map.get(@received, params["received"], :any)
    scope = socket.assigns.current_scope
    rows = Inventory.list(scope.organization_id, scope.current_site_id, filter, received)
    total = length(rows)
    pages = max(ceil(total / @page_size), 1)
    page = params |> page_number() |> min(pages)
    visible = Enum.slice(rows, (page - 1) * @page_size, @page_size)

    {:noreply,
     socket
     |> assign(:filter, filter)
     |> assign(:received, received)
     |> assign(:received_options, @received_options)
     |> assign(:rows_empty?, rows == [])
     |> assign(:pagination, %{
       from: if(total == 0, do: 0, else: (page - 1) * @page_size + 1),
       to: min(page * @page_size, total),
       total: total,
       current: page,
       pages: pages
     })
     |> stream(:rows, visible, reset: true)}
  end

  defp page_number(params) do
    case Integer.parse(params["page"] || "1") do
      {page, ""} when page > 0 -> page
      _ -> 1
    end
  end

  def handle_event("filter_received", %{"received" => received}, socket) do
    {:noreply, push_patch(socket, to: inventory_path(socket.assigns.filter, received))}
  end

  defp received_param(:any), do: ""
  defp received_param(received), do: Atom.to_string(received)

  defp inventory_path(filter, received) do
    query =
      [filter: if(filter == :all, do: nil, else: filter), received: received]
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)

    ~p"/distributor/inventory?#{query}"
  end

  defp receipt_label({:sscc, :pallet}), do: "Pallet SSCC"
  defp receipt_label({:sscc, :case}), do: "Case SSCC"
  defp receipt_label({:sscc, _}), do: "SSCC"
  defp receipt_label(:serials), do: "Individual serials"

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/inventory"}
      crumb="Inventory"
    >
      <section class="td-recipe td-list-page" id="distributor-inventory">
        <.td_page_header title="Inventory" subtitle="Stock on hand by batch." />

        <nav class="td-tabs" aria-label="Inventory">
          <.td_tab
            id="inventory-all"
            label="All stock"
            count={@counts.all}
            active={@filter == :all}
            patch={inventory_path(:all, received_param(@received))}
          />
          <.td_tab
            id="inventory-near"
            label={"Expiring in #{Inventory.near_days()} days"}
            count={@counts.near}
            active={@filter == :near}
            patch={inventory_path(:near, received_param(@received))}
          />
          <.td_tab
            id="inventory-low"
            label="Below reorder"
            count={@counts.low}
            active={@filter == :low}
            patch={inventory_path(:low, received_param(@received))}
          />
        </nav>

        <form id="inventory-received-filter" phx-change="filter_received" class="td-pad mt-4 max-w-xs">
          <.td_select
            id="inventory-received"
            name="received"
            label="Received"
            value={received_param(@received)}
            options={@received_options}
          />
        </form>

        <div :if={@rows_empty?} id="inventory-empty" class="td-pad td-empty-wrap">
          <div class="td-card td-empty-card">
            <p class="td-empty-title">Nothing here</p>
            <p class="td-note">
              {if @filter == :all and @received == :any,
                do: "Stock you receive appears here by batch.",
                else: "No batches match this filter."}
            </p>
          </div>
        </div>

        <div id="inventory-table" class="mt-5" hidden={@rows_empty?}>
          <.table
            id="inventory-rows"
            rows={@streams.rows}
            row_click={fn {_id, row} -> JS.navigate(~p"/distributor/batches/#{row.id}") end}
          >
            <:col :let={{_id, row}} label="Batch">
              <span class="font-mono">{row.batch_no}</span>
            </:col>
            <:col :let={{_id, row}} label="Product">{row.product_name}</:col>
            <:col :let={{_id, row}} label="Expiry">
              <span class="text-thamani-pewter">{TimeFormat.date(row.expiry_date)}</span>
            </:col>
            <:col :let={{_id, row}} label="Received">
              <span class="text-thamani-pewter">{TimeFormat.datetime(row.received_at)}</span>
            </:col>
            <:col :let={{_id, row}} label="Received as">
              <%= case Inventory.receipt_mode(row) do %>
                <% {:sscc, _} = mode -> %>
                  <div class="flex flex-col">
                    <span class="text-xs text-thamani-pewter">{receipt_label(mode)}</span>
                    <span class="font-mono text-sm">{row.sscc}</span>
                  </div>
                <% mode -> %>
                  <span class="text-thamani-pewter">{receipt_label(mode)}</span>
              <% end %>
            </:col>
            <:col :let={{_id, row}} label="Qty">
              {number(row.units)} {if row.units == 1, do: "unit", else: "units"}
            </:col>
            <:col :let={{_id, row}} label="Status" mobile="aside">
              <% {tone, label} = Inventory.status(row) %>
              <.td_badge tone={tone} label={label} />
            </:col>
          </.table>
          <.td_pagination
            id="inventory-pagination"
            from={@pagination.from}
            to={@pagination.to}
            total={@pagination.total}
            current={@pagination.current}
            pages={@pagination.pages}
            path={inventory_path(@filter, received_param(@received))}
            patch
            noun="batches"
          />
        </div>
      </section>
    </Layouts.distributor_shell>
    """
  end
end
