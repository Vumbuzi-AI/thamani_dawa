defmodule ThamaniDawaWeb.DistributorReceiveLive.Incoming do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DistributorReceiveLive.ReceivingSite
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.TimeFormat

  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.current_scope

    with {:ok, site} <- ReceivingSite.fetch(scope),
         {shipment_id, ""} <- Integer.parse(id) do
      case find_incoming(scope, site, shipment_id) do
        %{} = shipment ->
          {:ok,
           socket
           |> assign(:page_title, "Incoming #{sscc_label(shipment)}")
           |> assign(:sscc_label, sscc_label(shipment))
           |> assign(:site, site)
           |> assign(:shipment, shipment)
           |> assign(:rows, rows(shipment))
           |> assign(:confirming, false)}

        nil ->
          {:ok, leave(socket, unavailable_message(scope, shipment_id))}
      end
    else
      _other ->
        {:ok, leave(socket, "This shipment isn't waiting to be received here.")}
    end
  end

  defp leave(socket, message) do
    socket
    |> put_flash(:error, message)
    |> push_navigate(to: ~p"/distributor/receiving?tab=incoming")
  end

  defp unavailable_message(scope, shipment_id) do
    if GoodsReceipts.shipment_received_by_scan?(scope.organization_id, shipment_id) do
      "This consignment was already received."
    else
      "This shipment isn't waiting to be received here."
    end
  end

  def handle_event("confirm_receive", _params, socket),
    do: {:noreply, assign(socket, :confirming, true)}

  def handle_event("cancel_receive", _params, socket),
    do: {:noreply, assign(socket, :confirming, false)}

  def handle_event("receive_consignment", _params, socket) do
    %{current_scope: scope, site: site, shipment: shipment} = socket.assigns

    case GoodsReceipts.receive_consignment(scope, site, shipment.id) do
      {:ok, receipt} ->
        {:noreply,
         socket
         |> put_flash(:info, "Consignment received into stock on #{receipt.number}.")
         |> push_navigate(to: ~p"/distributor/receiving/#{receipt.id}")}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply,
         socket |> assign(:confirming, false) |> put_flash(:error, consignment_error(reason))}
    end
  end

  defp find_incoming(scope, site, shipment_id) do
    scope
    |> Manufacturing.list_incoming_shipments(site_id: site.id)
    |> Enum.find(&(&1.id == shipment_id))
  end

  defp rows(shipment) do
    Enum.map(shipment.items, fn item ->
      sscc = item.shipper_sscc

      %{
        id: item.id,
        code: sscc.code,
        pallet: sscc.pallet && sscc.pallet.code,
        products: sscc.batches |> Enum.map(&(&1.product && &1.product.name)) |> joined(),
        batches: sscc.batches |> Enum.map(& &1.batch_no) |> joined(sscc.batch),
        expiry: expiry(sscc),
        units: units(sscc),
        gtin: sscc.gtin,
        serials: serial_codes(sscc)
      }
    end)
  end

  defp sscc_label(shipment) do
    case shipment.items |> Enum.map(& &1.shipper_sscc) |> Enum.reject(&is_nil/1) do
      [] -> "SSCC"
      [only] -> only.code
      [first | rest] -> "#{first.code} +#{number(length(rest))}"
    end
  end

  defp serial_codes(sscc) do
    case sscc.serials do
      [_ | _] = serials -> Enum.map(serials, & &1.serial)
      _other -> sscc.packed_serials || []
    end
  end

  defp joined(values, fallback \\ nil) do
    case values |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq() do
      [] -> fallback || "—"
      list -> Enum.join(list, ", ")
    end
  end

  defp expiry(sscc) do
    dates = sscc.batches |> Enum.map(& &1.expiry_date) |> Enum.reject(&is_nil/1)

    case dates do
      [] -> format_date(sscc.expiry_date)
      dates -> dates |> Enum.min(Date) |> format_date()
    end
  end

  defp format_date(nil), do: "—"
  defp format_date(%Date{} = date), do: Calendar.strftime(date, "%d %b %Y")

  defp units(sscc) do
    case sscc.serials do
      [_ | _] = serials -> length(serials)
      _other -> sscc.count_of_trade_items || 0
    end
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

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/receiving"}
      back={~p"/distributor/receiving?tab=incoming"}
      back_label="Incoming"
      crumb_parent="Receive"
      crumb={@sscc_label}
    >
      <section class="td-recipe" id="incoming-shipment-page">
        <.td_page_header
          title={"SSCC #{@sscc_label}"}
          subtitle="Check the contents against what arrived, then receive it into stock."
        >
          <:actions>
            <.td_badge tone="info" label="On the way" />
            <.td_button
              id="receive-consignment"
              variant="primary"
              label="Receive into stock"
              glyph="check"
              phx-click="confirm_receive"
            />
          </:actions>
        </.td_page_header>

        <div class="td-kv-grid is-4">
          <.td_key_value
            label="From"
            value={
              @shipment.origin_company || (@shipment.organization && @shipment.organization.name)
            }
          />
          <.td_key_value label="To" value={@site.name} />
          <.td_key_value label="Order" value={@shipment.order_number || "—"} mono />
          <.td_key_value label="Shipped (EAT)" value={TimeFormat.datetime(@shipment.shipped_at)} />
        </div>

        <section class="mt-6">
          <.td_card_header
            title="Contents"
            subtitle={"#{number(length(@rows))} SSCCs · #{number(Enum.sum(Enum.map(@rows, & &1.units)))} units"}
          />
          <div class="td-list-table">
            <table class="td-rows" id="incoming-contents">
              <thead>
                <tr>
                  <th>SSCC</th>
                  <th>Product</th>
                  <th>Batch</th>
                  <th>Expiry</th>
                  <th>Pallet</th>
                  <th class="is-num">Units</th>
                </tr>
              </thead>
              <tbody>
                <%= for row <- @rows do %>
                  <tr id={"incoming-sscc-#{row.id}"}>
                    <td>
                      <button
                        id={"toggle-sscc-#{row.id}"}
                        type="button"
                        class="td-table-link td-mono"
                        aria-controls={"incoming-sscc-details-#{row.id}"}
                        phx-click={JS.toggle(to: "#incoming-sscc-details-#{row.id}")}
                      >
                        {row.code}
                      </button>
                    </td>
                    <td>{row.products}</td>
                    <td><span class="td-mono">{row.batches}</span></td>
                    <td>{row.expiry}</td>
                    <td><span class="td-mono">{row.pallet || "—"}</span></td>
                    <td class="is-num">{number(row.units)}</td>
                  </tr>
                  <tr id={"incoming-sscc-details-#{row.id}"} class="hidden">
                    <td colspan="6">
                      <div class="td-kv-grid is-4">
                        <.td_key_value label="SSCC" value={row.code} mono />
                        <.td_key_value label="GTIN" value={row.gtin || "—"} mono />
                        <.td_key_value label="Batch" value={row.batches} mono />
                        <.td_key_value label="Expiry" value={row.expiry} />
                      </div>
                      <p :if={row.serials == []} class="td-note mt-3">
                        No unit serials recorded for this SSCC.
                      </p>
                      <div :if={row.serials != []} class="mt-3">
                        <p class="td-k">Serials ({number(length(row.serials))})</p>
                        <div
                          id={"incoming-sscc-serials-#{row.id}"}
                          class="mt-1 flex flex-wrap gap-x-4 gap-y-1"
                        >
                          <span :for={serial <- row.serials} class="td-mono">{serial}</span>
                        </div>
                      </div>
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          </div>
        </section>
      </section>
      <.td_modal
        :if={@confirming}
        id="receive-confirm-modal"
        show
        title={"Receive #{@sscc_label}?"}
        on_cancel={JS.push("cancel_receive")}
      >
        <:body>
          <p class="td-note">
            {number(length(@rows))} SSCCs and {number(Enum.sum(Enum.map(@rows, & &1.units)))} units go into stock at {@site.name}, and a receiving event is sent to PPB.
          </p>
        </:body>
        <:footer>
          <.td_button
            id="cancel-receive"
            type="button"
            label="Cancel"
            phx-click={JS.push("cancel_receive")}
          />
          <.td_button
            id="confirm-receive"
            type="button"
            variant="primary"
            label="Receive into stock"
            phx-click="receive_consignment"
            phx-disable-with="Receiving…"
          />
        </:footer>
      </.td_modal>
    </Layouts.distributor_shell>
    """
  end
end
