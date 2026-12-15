defmodule ThamaniDawaWeb.DistributorReceiveLive.Index do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DistributorReceiveLive.ReceivingSite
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
    tab =
      cond do
        params["tab"] in @tabs -> params["tab"]
        true -> "all"
      end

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

  defp ssccs(shipment) do
    shipment.items
    |> Enum.map(& &1.shipper_sscc)
    |> Enum.reject(&is_nil/1)
    |> Enum.map(& &1.code)
  end

  defp batches(shipment) do
    shipment.items
    |> Enum.map(& &1.shipper_sscc)
    |> Enum.reject(&is_nil/1)
    |> Enum.flat_map(&sscc_batches/1)
    |> Enum.uniq_by(&elem(&1, 0))
  end

  defp sscc_batches(%{batches: [_ | _] = batches}),
    do: Enum.map(batches, &{&1.batch_no, &1.product && &1.product.name})

  defp sscc_batches(%{batch: batch}) when is_binary(batch), do: [{batch, nil}]
  defp sscc_batches(_sscc), do: []

  defp receipt_sscc(receipt) do
    receipt.sscc || Enum.find_value(receipt.items, & &1.sscc)
  end

  defp receipt_batches(receipt) do
    receipt.items |> Enum.map(& &1.batch_no) |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq()
  end

  defp receipt_serial(receipt) do
    Enum.find_value(receipt.items, fn item -> item.serial || List.first(item.serials || []) end)
  end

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
            patch={~p"/distributor/receiving?tab=all"}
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
                  <th>SSCC</th>
                  <th>From</th>
                  <th>Batches</th>
                  <th>Shipped (EAT)</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={shipment <- @incoming} id={"incoming-#{shipment.id}"}>
                  <td id={"incoming-ssccs-#{shipment.id}"}>
                    <.link
                      :for={code <- ssccs(shipment)}
                      navigate={~p"/distributor/receiving/incoming/#{shipment.id}"}
                      class="td-mono block"
                    >
                      {code}
                    </.link>
                  </td>
                  <td>
                    {shipment.origin_company ||
                      (shipment.organization && shipment.organization.name)}
                  </td>
                  <td id={"incoming-batches-#{shipment.id}"}>
                    <div :for={{batch_no, product} <- batches(shipment)}>
                      <span class="td-mono">{batch_no}</span>
                      <span :if={product} class="td-note">· {product}</span>
                    </div>
                  </td>
                  <td>{TimeFormat.datetime(shipment.shipped_at)}</td>
                  <td class="td-row-actions">
                    <.td_button
                      id={"view-incoming-#{shipment.id}"}
                      label="View"
                      navigate={~p"/distributor/receiving/incoming/#{shipment.id}"}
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
                  <th>SSCC</th>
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
                  <td id={"receipt-id-#{receipt.id}"}>
                    <% sscc = receipt_sscc(receipt) %>
                    <% batches = receipt_batches(receipt) %>
                    <span :if={sscc} class="td-mono block">{sscc}</span>
                    <span :if={!sscc} class="td-mono block">
                      {receipt_serial(receipt) || "—"}
                    </span>
                    <span :if={batches != []} class="td-note block">
                      Batch {Enum.join(batches, ", ")}
                    </span>
                  </td>
                  <td>{receipt.origin_company || receipt.origin_gln || "—"}</td>
                  <td>{method(receipt)}</td>
                  <td>
                    <% {tone, label} = status(receipt) %>
                    <span id={"receipt-status-#{receipt.id}"}><.td_badge tone={tone} label={label} /></span>
                  </td>
                  <td>{TimeFormat.datetime(receipt.received_at)}</td>
                  <td class="is-num">{number(units(receipt))}</td>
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
