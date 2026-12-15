defmodule ThamaniDawaWeb.DistributorReturnsLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.CustomerReturns
  alias ThamaniDawa.Distributor
  alias ThamaniDawaWeb.TimeFormat

  @directions ~w(customer supplier)

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    rows =
      (Enum.map(CustomerReturns.list_returns(organization_id), &customer_row/1) ++
         Enum.map(Distributor.list_supplier_returns(organization_id), &supplier_row/1))
      |> Enum.sort_by(& &1.created_at, {:desc, DateTime})

    {:ok,
     socket
     |> assign(:page_title, "Returns")
     |> assign(:all_rows, rows)}
  end

  def handle_params(params, _url, socket) do
    direction = if params["direction"] in @directions, do: params["direction"], else: "all"

    rows =
      if direction == "all",
        do: socket.assigns.all_rows,
        else: Enum.filter(socket.assigns.all_rows, &(&1.direction == direction))

    {:noreply, socket |> assign(:direction, direction) |> assign(:rows, rows)}
  end

  defp customer_row(customer_return) do
    %{
      dom_id: "return-customer-#{customer_return.id}",
      direction: "customer",
      reference: "CR-#{customer_return.id}",
      party: customer_return.customer && customer_return.customer.name,
      reason: humanize(customer_return.reason),
      status: humanize(customer_return.status),
      created_at: customer_return.inserted_at,
      units: customer_return.items |> Enum.map(&(&1.quantity || 0)) |> Enum.sum(),
      path: ~p"/distributor/returns/customer/#{customer_return.id}"
    }
  end

  defp supplier_row(shipment) do
    %{
      dom_id: "return-supplier-#{shipment.id}",
      direction: "supplier",
      reference: shipment.order_number || shipment.reference,
      party: shipment.destination_company || shipment.destination_gln,
      reason: humanize(shipment.return_reason),
      status: humanize(shipment.status),
      created_at: shipment.inserted_at,
      units: shipment.shippers |> Enum.flat_map(& &1.items) |> length(),
      path: ~p"/distributor/shipments/#{shipment.id}"
    }
  end

  defp humanize(nil), do: "—"

  defp humanize(value),
    do: value |> to_string() |> String.replace("_", " ") |> String.capitalize()

  defp count(rows, direction), do: Enum.count(rows, &(&1.direction == direction))

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/returns"}
      crumb="Returns"
    >
      <section class="td-recipe td-list-page" id="distributor-returns">
        <.td_page_header
          title="Returns"
          subtitle="Stock coming back from customers and going back to suppliers."
        >
          <:actions>
            <.td_button
              id="new-return"
              variant="primary"
              label="New return"
              glyph="plus"
              navigate={~p"/distributor/returns/new"}
            />
          </:actions>
        </.td_page_header>

        <nav class="td-tabs" aria-label="Returns">
          <.td_tab
            id="returns-all"
            label="All"
            count={length(@all_rows)}
            active={@direction == "all"}
            patch={~p"/distributor/returns"}
          />
          <.td_tab
            id="returns-customer"
            label="From customers"
            count={count(@all_rows, "customer")}
            active={@direction == "customer"}
            patch={~p"/distributor/returns?direction=customer"}
          />
          <.td_tab
            id="returns-supplier"
            label="To suppliers"
            count={count(@all_rows, "supplier")}
            active={@direction == "supplier"}
            patch={~p"/distributor/returns?direction=supplier"}
          />
        </nav>

        <div :if={@rows == []} id="returns-empty" class="td-pad td-empty-wrap">
          <div class="td-card td-empty-card">
            <p class="td-empty-title">No returns yet</p>
            <p class="td-note">Customer returns and returns to suppliers appear here.</p>
          </div>
        </div>

        <div :if={@rows != []} class="td-list-table">
          <table class="td-rows" id="returns-table">
            <thead>
              <tr>
                <th>Return</th>
                <th>Direction</th>
                <th>Customer or supplier</th>
                <th>Reason</th>
                <th>Status</th>
                <th>Created (EAT)</th>
                <th class="is-num">Units</th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={row <- @rows}
                id={row.dom_id}
                class="is-link"
                phx-click={JS.navigate(row.path)}
              >
                <td><span>{row.reference}</span></td>
                <td>
                  <.td_badge
                    tone={if row.direction == "customer", do: "info", else: "neutral"}
                    label={if row.direction == "customer", do: "From customer", else: "To supplier"}
                  />
                </td>
                <td>{row.party || "—"}</td>
                <td>{row.reason}</td>
                <td>{row.status}</td>
                <td>{TimeFormat.datetime(row.created_at)}</td>
                <td class="is-num">{number(row.units)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.distributor_shell>
    """
  end
end
