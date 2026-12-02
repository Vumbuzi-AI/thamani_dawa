defmodule ThamaniDawaWeb.DistributorInventoryLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.Inventory
  alias ThamaniDawaWeb.TimeFormat

  @filters %{"near" => :near, "low" => :low}

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(:page_title, "Inventory")
     |> assign(:counts, Inventory.counts(scope.organization_id, scope.current_site_id))
     |> assign(:rows_empty?, true)
     |> stream(:rows, [])}
  end

  def handle_params(params, _url, socket) do
    filter = Map.get(@filters, params["filter"], :all)
    scope = socket.assigns.current_scope
    rows = Inventory.list(scope.organization_id, scope.current_site_id, filter)

    {:noreply,
     socket
     |> assign(:filter, filter)
     |> assign(:rows_empty?, rows == [])
     |> stream(:rows, rows, reset: true)}
  end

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
            patch={~p"/distributor/inventory"}
          />
          <.td_tab
            id="inventory-near"
            label={"Expiring in #{Inventory.near_days()} days"}
            count={@counts.near}
            active={@filter == :near}
            patch={~p"/distributor/inventory?filter=near"}
          />
          <.td_tab
            id="inventory-low"
            label="Below reorder"
            count={@counts.low}
            active={@filter == :low}
            patch={~p"/distributor/inventory?filter=low"}
          />
        </nav>

        <div :if={@rows_empty?} id="inventory-empty" class="td-pad td-empty-wrap">
          <div class="td-card td-empty-card">
            <p class="td-empty-title">Nothing here</p>
            <p class="td-note">
              {if @filter == :all,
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
            <:col :let={{_id, row}} label="Qty">
              {row.units} {if row.units == 1, do: "unit", else: "units"}
            </:col>
            <:col :let={{_id, row}} label="Status" mobile="aside">
              <% {tone, label} = Inventory.status(row) %>
              <.td_badge tone={tone} label={label} />
            </:col>
          </.table>
        </div>
      </section>
    </Layouts.distributor_shell>
    """
  end
end
