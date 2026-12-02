defmodule ThamaniDawaWeb.DistributorReceiveLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DistributorReceiveLive.ReceivingSite
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.TimeFormat

  @tabs ~w(all incoming review)

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    site =
      case ReceivingSite.fetch(scope) do
        {:ok, site} -> site
        :error -> nil
      end

    {:ok,
     socket
     |> assign(:page_title, "Receive")
     |> assign(:site, site)
     |> assign(:receipts_empty?, true)
     |> assign(:page_info, %{total_entries: 0, page_number: 1, page_size: 25, total_pages: 1})
     |> stream_configure(:receipts, dom_id: &"receipt-#{&1.id}")
     |> stream(:receipts, [])
     |> subscribe_incoming()
     |> load_counts()}
  end

  def handle_params(params, _url, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "all"

    page =
      case Integer.parse(params["page"] || "1") do
        {n, ""} when n > 0 -> n
        _ -> 1
      end

    new_id =
      case Integer.parse(params["new"] || "") do
        {n, ""} -> n
        _ -> nil
      end

    {:noreply,
     socket
     |> assign(:tab, tab)
     |> assign(:page, page)
     |> assign(:new_receipt_id, new_id)
     |> load_tab()}
  end

  def handle_event("receive_consignment", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with %{} = site <- socket.assigns.site,
         {shipment_id, ""} <- Integer.parse(id),
         {:ok, receipt} <- GoodsReceipts.receive_consignment(scope, site, shipment_id) do
      {:noreply,
       socket
       |> put_flash(:info, "Consignment received into stock on #{receipt.number}.")
       |> push_navigate(to: ~p"/distributor/receiving/#{receipt.id}")}
    else
      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply,
         socket |> put_flash(:error, consignment_error(reason)) |> load_counts() |> load_tab()}

      _other ->
        {:noreply, put_flash(socket, :error, "This consignment can't be received here.")}
    end
  end

  def handle_info({:manufacturer_incoming_shipment, _event, _id}, socket) do
    {:noreply, assign(socket, :incoming, incoming(socket))}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp subscribe_incoming(socket) do
    if connected?(socket),
      do: Manufacturing.subscribe_incoming(socket.assigns.current_scope.organization_id)

    socket
  end

  defp load_counts(socket) do
    organization_id = socket.assigns.current_scope.organization_id

    socket
    |> assign(:all_count, GoodsReceipts.count_distributor_receipts(organization_id))
    |> assign(:review_count, GoodsReceipts.count_receipts_to_review(organization_id))
    |> assign(:incoming, incoming(socket))
  end

  defp incoming(%{assigns: %{site: nil}}), do: []

  defp incoming(socket),
    do: Layouts.incoming_shipments(socket.assigns.current_scope, socket.assigns.site.id)

  defp load_tab(%{assigns: %{tab: "incoming"}} = socket), do: socket

  defp load_tab(socket) do
    tab = if socket.assigns.tab == "review", do: :review, else: :all
    organization_id = socket.assigns.current_scope.organization_id

    result =
      GoodsReceipts.paginate_distributor_receipts(organization_id, tab, socket.assigns.page)

    socket
    |> assign(:receipts_empty?, result.entries == [])
    |> assign(:page_info, Map.delete(result, :entries))
    |> stream(:receipts, result.entries, reset: true)
  end

  defp consignment_error(:already_received),
    do: "This consignment, or part of it, has already been received."

  defp consignment_error(:expired_stock),
    do: "This consignment has expired stock, so nothing was received."

  defp consignment_error(:lot_conflict),
    do: "A lot in stock has different details from this consignment, so nothing was received."

  defp consignment_error({:epcis, _reason}),
    do: "The receiving event couldn't be created, so nothing was received."

  defp consignment_error(_reason), do: "The consignment couldn't be received."

  defp units(receipt), do: receipt.items |> Enum.map(& &1.quantity) |> Enum.sum()

  defp method(%{manufacturer_shipment_id: id}) when not is_nil(id), do: "Own-site consignment"
  defp method(%{needs_review: true}), do: "Manual entry"
  defp method(%{reviewed_at: %DateTime{}}), do: "Manual entry"
  defp method(_receipt), do: "SSCC scan"

  defp status(%{needs_review: true}), do: {"warning", "Needs review"}

  defp status(%{discrepancies: [_ | _] = discrepancies} = receipt) do
    case Enum.count(discrepancies, &(&1.status == :open)) do
      0 -> status(%{receipt | discrepancies: []})
      open -> {"warning", "#{open} not confirmed"}
    end
  end

  defp status(_receipt), do: {"success", "Received"}

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/receiving"}
      crumb="Receive"
    >
      <section class="td-recipe td-list-page" id="distributor-receive-page">
        <.td_page_header title="Receive" subtitle="Goods received into your warehouses.">
          <:actions>
            <.td_button
              id="receive-stock"
              variant="primary"
              label="Receive stock"
              glyph="plus"
              navigate={~p"/distributor/receiving/new"}
            />
          </:actions>
        </.td_page_header>

        <nav class="td-tabs" aria-label="Receipts">
          <.td_tab
            id="tab-all"
            label="Receipts"
            count={@all_count}
            active={@tab == "all"}
            patch={~p"/distributor/receiving"}
          />
          <.td_tab
            id="tab-incoming"
            label="Incoming"
            count={length(@incoming)}
            active={@tab == "incoming"}
            patch={~p"/distributor/receiving?tab=incoming"}
          />
          <.td_tab
            id="tab-review"
            label="Needs review"
            count={@review_count}
            active={@tab == "review"}
            patch={~p"/distributor/receiving?tab=review"}
          />
        </nav>

        <%= if @tab == "incoming" do %>
          <div :if={@incoming == []} id="incoming-empty" class="td-pad td-empty-wrap">
            <div class="td-card td-empty-card">
              <p class="td-empty-title">Nothing on the way</p>
              <p class="td-note">
                {if @site,
                  do: "Approved shipments from your own sites appear here until you receive them.",
                  else: "Choose a warehouse to see what is on the way to it."}
              </p>
            </div>
          </div>
          <div :if={@incoming != []} class="td-list-table">
            <table class="td-rows" id="incoming-table">
              <thead>
                <tr>
                  <th>Shipment</th>
                  <th>From</th>
                  <th class="is-num">SSCCs</th>
                  <th>Shipped (EAT)</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={shipment <- @incoming} id={"incoming-#{shipment.id}"}>
                  <td><span class="td-mono">{shipment.reference}</span></td>
                  <td>{shipment.organization && shipment.organization.name}</td>
                  <td class="is-num">{length(shipment.items)}</td>
                  <td>{TimeFormat.datetime(shipment.shipped_at)}</td>
                  <td class="td-row-actions">
                    <.td_button
                      id={"receive-consignment-#{shipment.id}"}
                      label="Receive"
                      phx-click="receive_consignment"
                      phx-value-id={shipment.id}
                      phx-disable-with="Receiving…"
                    />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        <% else %>
          <div :if={@receipts_empty?} id="receipts-empty" class="td-pad td-empty-wrap">
            <div class="td-card td-empty-card">
              <p class="td-empty-title">
                {if @tab == "review", do: "Nothing to review", else: "No receipts yet"}
              </p>
              <p class="td-note">
                {if @tab == "review",
                  do:
                    "Receipts entered by hand, because GS1 Kenya did not know the SSCC, appear here.",
                  else: "Scan a pallet or shipper SSCC to receive stock."}
              </p>
            </div>
          </div>
          <div class="td-list-table" hidden={@receipts_empty?}>
            <table class="td-rows" id="receipts-table">
              <thead>
                <tr>
                  <th>Receipt</th>
                  <th>From</th>
                  <th>Method</th>
                  <th>Status</th>
                  <th>Received (EAT)</th>
                  <th class="is-num">Units</th>
                </tr>
              </thead>
              <tbody id="receipts" phx-update="stream">
                <tr
                  :for={{dom_id, receipt} <- @streams.receipts}
                  id={dom_id}
                  class={["is-link", receipt.id == @new_receipt_id && "is-new"]}
                  phx-click={JS.navigate(~p"/distributor/receiving/#{receipt.id}")}
                >
                  <td><span>{receipt.number}</span></td>
                  <td>{receipt.origin_company || receipt.origin_gln || "—"}</td>
                  <td>{method(receipt)}</td>
                  <td>
                    <% {tone, label} = status(receipt) %>
                    <span id={"receipt-status-#{receipt.id}"}><.td_badge tone={tone} label={label} /></span>
                  </td>
                  <td>{TimeFormat.datetime(receipt.received_at)}</td>
                  <td class="is-num">{units(receipt)}</td>
                </tr>
              </tbody>
            </table>
            <.td_pagination
              page={@page_info}
              path={
                if @tab == "review",
                  do: ~p"/distributor/receiving?tab=review",
                  else: ~p"/distributor/receiving"
              }
              patch
              noun="receipts"
            />
          </div>
        <% end %>
      </section>
    </Layouts.distributor_shell>
    """
  end
end
