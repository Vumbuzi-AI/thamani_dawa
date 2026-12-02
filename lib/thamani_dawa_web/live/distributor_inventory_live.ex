defmodule ThamaniDawaWeb.DistributorInventoryLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.Inventory
  alias ThamaniDawaWeb.TimeFormat

  @filters %{"near" => :near, "low" => :low}

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Inventory")
     |> assign(:counts, Inventory.counts(socket.assigns.current_scope.organization_id))
     |> assign(:rows_empty?, true)
     |> stream(:rows, [])}
  end

  def handle_params(params, _url, socket) do
    filter = Map.get(@filters, params["filter"], :all)
    rows = Inventory.list(socket.assigns.current_scope.organization_id, filter)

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

        <div class="td-list-table" hidden={@rows_empty?}>
          <table class="td-rows" id="inventory-table">
            <thead>
              <tr>
                <th>Product</th>
                <th>Batch</th>
                <th>Site</th>
                <th>Expiry</th>
                <th>Packed as</th>
                <th>Status</th>
                <th class="is-num">Units</th>
              </tr>
            </thead>
            <tbody id="inventory-rows" phx-update="stream">
              <tr
                :for={{dom_id, row} <- @streams.rows}
                id={dom_id}
                class="is-link"
                phx-click={JS.navigate(~p"/distributor/batches/#{row.id}")}
              >
                <td>{row.product_name}</td>
                <td><span class="td-mono">{row.batch_no}</span></td>
                <td>{row.site_name || "—"}</td>
                <td>{TimeFormat.date(row.expiry_date)}</td>
                <td>{row.packed_as}</td>
                <td>
                  <% {tone, label} = Inventory.status(row) %>
                  <.td_badge tone={tone} label={label} />
                </td>
                <td class="is-num">{row.units}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.distributor_shell>
    """
  end
end
