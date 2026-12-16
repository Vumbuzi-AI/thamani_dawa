defmodule ThamaniDawaWeb.DistributorGoodsReceiptLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.Products
  alias ThamaniDawaWeb.LiveAuthorization

  def mount(%{"id" => id} = params, _session, socket) do
    receipt = GoodsReceipts.get_receipt!(socket.assigns.current_scope.organization_id, id)

    portal = if socket.assigns.live_action == :org_show, do: :organization, else: :distributor

    index_path =
      if portal == :organization, do: ~p"/org/receiving", else: ~p"/distributor/receiving"

    {:ok,
     socket
     |> assign(:receipt, receipt)
     |> assign(:consignment, GoodsReceipts.consignment_context(receipt))
     |> assign(:tab, "contents")
     |> assign(:receiving_portal, portal)
     |> assign(:receiving_index_path, index_path)
     |> assign(:back_path, ThamaniDawaWeb.ReturnTo.path(params, index_path))
     |> assign(:resolving_id, nil)
     |> assign(:resolving_status, nil)
     |> assign(:resolving_quantity, 1)
     |> assign(:resolution_reference, "")
     |> assign(:print, nil)
     |> assign(:grn_preview, false)
     |> assign(:open, MapSet.new())
     |> assign(:download_ready, nil)}
  end

  def handle_event("tab", %{"tab" => tab}, socket) when tab in ~w(contents documents activity) do
    {:noreply, assign(socket, :tab, tab)}
  end

  def handle_event("toggle_row", %{"key" => key}, socket) do
    open = socket.assigns.open

    open = if MapSet.member?(open, key), do: MapSet.delete(open, key), else: MapSet.put(open, key)

    {:noreply, assign(socket, :open, open)}
  end

  def handle_event("toggle_all", _params, socket) do
    groups = receipt_groups(socket.assigns.receipt)

    open =
      if all_rows_open?(groups, socket.assigns.open),
        do: MapSet.new(),
        else: MapSet.new(serial_keys(groups))

    {:noreply, assign(socket, :open, open)}
  end

  def handle_event("open_resolve", %{"id" => id, "status" => status}, socket)
      when status in ["found", "lost", "stolen"] do
    {:noreply,
     socket
     |> assign(:resolving_id, String.to_integer(id))
     |> assign(:resolving_status, status)
     |> assign(:resolving_quantity, discrepancy_quantity(socket.assigns.receipt, id))
     |> assign(:resolution_reference, "")}
  end

  def handle_event("mark_reviewed", _params, socket) do
    case GoodsReceipts.mark_reviewed(socket.assigns.current_scope, socket.assigns.receipt) do
      {:ok, _receipt} ->
        receipt =
          GoodsReceipts.get_receipt!(
            socket.assigns.current_scope.organization_id,
            socket.assigns.receipt.id
          )

        {:noreply,
         socket |> assign(:receipt, receipt) |> put_flash(:info, "Receipt marked reviewed.")}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "This receipt couldn't be marked reviewed.")}
    end
  end

  def handle_event("close_resolve", _params, socket) do
    {:noreply, assign(socket, :resolving_id, nil)}
  end

  def handle_event(
        "confirm_resolve",
        %{"resolution_reference" => reference} = params,
        %{assigns: %{resolving_id: id, resolving_status: status}} = socket
      )
      when not is_nil(id) and status in ["found", "lost", "stolen"] do
    case LiveAuthorization.authorize(socket, :dist_receive) do
      :ok -> resolve_open_discrepancy(socket, id, status, reference, params)
      {:error, :forbidden} -> LiveAuthorization.deny(socket)
    end
  end

  def handle_event("open_print", %{"id" => id}, socket) do
    {:noreply, assign(socket, :print, print_target(socket, id))}
  end

  def handle_event("open_print", _params, socket) do
    {:noreply, assign(socket, :grn_preview, true)}
  end

  def handle_event("close_grn", _params, socket) do
    {:noreply, assign(socket, :grn_preview, false)}
  end

  def handle_event("print_grn", _params, socket) do
    {:noreply, push_event(socket, "td:print", %{url: nil})}
  end

  def handle_event("close_print", _params, socket) do
    {:noreply, assign(socket, :print, nil)}
  end

  def handle_event("confirm_print", _params, socket) do
    url = socket.assigns.print && socket.assigns.print[:url]

    {:noreply,
     socket
     |> assign(:print, nil)
     |> push_event("td:print", %{url: url})}
  end

  def handle_event("download_document", %{"id" => id}, socket) do
    case find_attachment(socket.assigns.receipt, id) do
      nil ->
        {:noreply, put_flash(socket, :error, "That document is not on this receipt.")}

      attachment ->
        {:noreply,
         socket
         |> assign(:download_ready, %{
           filename: attachment.filename,
           bytes: attachment.byte_size
         })
         |> push_event("td:file", %{url: attachment.path, filename: attachment.filename})}
    end
  end

  def handle_event("close_download_ready", _params, socket) do
    {:noreply, assign(socket, :download_ready, nil)}
  end

  defp discrepancy_quantity(receipt, id) do
    case Enum.find(receipt.discrepancies, &(to_string(&1.id) == to_string(id))) do
      %{quantity: quantity} -> quantity
      nil -> 1
    end
  end

  defp resolve_open_discrepancy(socket, id, status, reference, params) do
    organization_id = socket.assigns.current_scope.organization_id
    discrepancy = GoodsReceipts.get_discrepancy!(organization_id, id)

    if discrepancy.goods_receipt_id == socket.assigns.receipt.id and
         discrepancy.status == :open do
      apply_discrepancy_resolution(socket, discrepancy, status, reference, params)
    else
      {:noreply,
       put_flash(socket, :error, "That line is not an open discrepancy on this receipt.")}
    end
  end

  defp closed_message("found", _organization_id), do: "Line closed as found."

  defp closed_message(status, organization_id),
    do: "Line closed as #{status}. #{ThamaniDawaWeb.TntNotice.report_note(organization_id)}"

  defp apply_discrepancy_resolution(socket, discrepancy, status, reference, params) do
    case GoodsReceipts.resolve_discrepancy(
           discrepancy,
           socket.assigns.current_scope.user.id,
           %{
             "status" => status,
             "resolution_reference" => reference,
             "quantity" => params["quantity"],
             "resolution_note" => blank_to_nil(params["resolution_note"])
           }
         ) do
      {:ok, _discrepancy} ->
        {:noreply,
         socket
         |> put_flash(:info, closed_message(status, socket.assigns.current_scope.organization_id))
         |> assign(:resolving_id, nil)
         |> reload_receipt()}

      {:error, changeset} ->
        {:noreply,
         put_flash(socket, :error, "Could not close this line: #{format_errors(changeset)}")}
    end
  end

  defp print_target(socket, id) do
    case find_attachment(socket.assigns.receipt, id) do
      nil -> nil
      attachment -> %{filename: attachment.filename, url: attachment.path, paper: "a4"}
    end
  end

  defp find_attachment(receipt, id) do
    Enum.find(receipt.attachments || [], &(to_string(&1.id) == to_string(id)))
  end

  defp reload_receipt(socket) do
    receipt =
      GoodsReceipts.get_receipt!(
        socket.assigns.current_scope.organization_id,
        socket.assigns.receipt.id
      )

    assign(socket, :receipt, receipt)
  end

  defp format_errors(changeset) do
    changeset.errors
    |> Enum.map_join(", ", fn {field, {message, _opts}} -> "#{field} #{message}" end)
  end

  defp product_name(nil), do: "Unknown product"
  defp product_name(product), do: product.generic_name || product.brand_name || "Unknown product"

  defp receipt_lines(receipt) do
    received = Enum.map(receipt.items, &batch_line/1)
    missing = Enum.map(receipt.discrepancies, &discrepancy_line/1)
    received ++ missing
  end

  defp receipt_groups(receipt) do
    receipt
    |> receipt_lines()
    |> Enum.group_by(& &1.sscc)
    |> Enum.sort_by(fn {sscc, _lines} -> if(sscc, do: {0, sscc}, else: {1, ""}) end)
    |> Enum.map(fn {sscc, lines} ->
      batches =
        lines
        |> Enum.group_by(&{&1.product_name, &1.gtin, &1.batch_no, &1.expiry, &1.uom})
        |> Enum.map(fn {{product_name, gtin, batch_no, expiry, uom}, batch_lines} ->
          %{
            product_name: product_name,
            gtin: gtin,
            batch_no: batch_no,
            expiry: expiry,
            uom: uom,
            quantity: batch_lines |> Enum.map(&(&1.quantity || 0)) |> Enum.sum(),
            location:
              batch_lines |> Enum.map(& &1.location) |> Enum.find(&(&1 not in [nil, "—"])) || "—",
            lines: batch_lines
          }
        end)

      logistic_unit_id =
        lines |> Enum.map(& &1[:logistic_unit_id]) |> Enum.find(&(&1 != nil))

      %{sscc: sscc, logistic_unit_id: logistic_unit_id, batches: batches}
    end)
  end

  defp batch_line(batch) do
    %{
      id: "batch-#{batch.id}",
      product_name: product_name(batch.product),
      gtin: batch.gtin,
      batch_no: batch.batch_no,
      serials: batch.serials || [],
      expiry: batch.expiry_date,
      quantity: batch.quantity,
      uom: batch.product && batch.product.uom,
      condition: batch_condition(batch.status),
      sscc: batch.sscc,
      logistic_unit_id: batch.logistic_unit_id,
      location: if(batch.site, do: batch.site.name, else: "—"),
      discrepancy_id: nil,
      resolvable: false,
      resolution_reference: nil
    }
  end

  defp discrepancy_line(discrepancy) do
    %{
      id: "discrepancy-#{discrepancy.id}",
      product_name:
        if(discrepancy.product, do: product_name(discrepancy.product), else: discrepancy.gtin),
      gtin: discrepancy.gtin,
      batch_no: discrepancy.batch_no,
      serials: if(is_binary(discrepancy.serial), do: [discrepancy.serial], else: []),
      expiry: discrepancy.expiry_date,
      quantity: discrepancy.quantity,
      uom: discrepancy.product && discrepancy.product.uom,
      condition: discrepancy_condition(discrepancy),
      sscc: discrepancy.sscc,
      logistic_unit_id: nil,
      location: "—",
      discrepancy_id: discrepancy.id,
      resolvable: discrepancy.status == :open,
      resolution_reference: discrepancy.resolution_reference
    }
  end

  defp discrepancy_condition(%{status: :open}), do: :missing
  defp discrepancy_condition(%{status: status}), do: status

  defp batch_condition(:active), do: nil
  defp batch_condition(:quarantined), do: :damaged
  defp batch_condition(:damaged), do: :damaged
  defp batch_condition(status), do: status

  defp condition_label(:damaged), do: "Damaged"
  defp condition_label(:missing), do: "Missing"
  defp condition_label(:found), do: "Found"
  defp condition_label(:lost), do: "Lost"
  defp condition_label(:expired), do: "Expired"
  defp condition_label(:recalled), do: "Recalled"
  defp condition_label(:stolen), do: "Stolen"
  defp condition_label(:inactive), do: "Inactive"
  defp condition_label(:non_sellable_other), do: "Not sellable"
  defp condition_label(:destroyed), do: "Destroyed"
  defp condition_label(:returned), do: "Returned"
  defp condition_label(status), do: Phoenix.Naming.humanize(status)

  defp condition_classes(:damaged), do: "bg-amber-900 text-amber-50"
  defp condition_classes(:missing), do: "bg-thamani-error text-td-on-danger"
  defp condition_classes(:found), do: "bg-emerald-100 text-emerald-800"
  defp condition_classes(:lost), do: "bg-amber-100 text-amber-800"
  defp condition_classes(:expired), do: "bg-amber-900 text-amber-50"

  defp condition_classes(status) when status in [:stolen, :destroyed, :recalled],
    do: "bg-thamani-error text-td-on-danger"

  defp condition_classes(_status), do: "bg-thamani-stone text-thamani-forest"

  defp format_expiry(nil), do: "—"
  defp format_expiry(%Date{} = date), do: ThamaniDawaWeb.TimeFormat.date(date)

  defp received_lines(lines), do: Enum.reject(lines, & &1.discrepancy_id)
  defp follow_up_lines(lines), do: Enum.filter(lines, & &1.discrepancy_id)

  defp unconfirmed_count(lines) do
    lines
    |> Enum.filter(&is_nil(&1.condition))
    |> Enum.map(&max((&1.quantity || 0) - length(&1.serials), 0))
    |> Enum.sum()
  end

  defp serial_entries(lines) do
    Enum.flat_map(lines, fn line ->
      Enum.map(line.serials, fn serial -> %{serial: serial, condition: line.condition} end)
    end)
  end

  attr :key, :string, required: true
  attr :sscc, :string, default: nil
  attr :batch, :map, required: true
  attr :nested, :boolean, default: false
  attr :open, :boolean, default: false

  defp receipt_row(assigns) do
    received = received_lines(assigns.batch.lines)

    assigns =
      assigns
      |> assign(:serial_entries, serial_entries(Enum.filter(received, &(&1.serials != []))))
      |> assign(:received_qty, received |> Enum.map(&(&1.quantity || 0)) |> Enum.sum())
      |> assign(:show_main, received != [])
      |> assign(:unconfirmed, unconfirmed_count(received))
      |> assign(:follow_up, follow_up_lines(assigns.batch.lines))

    ~H"""
    <tr :if={@show_main} id={"receipt-row-#{@key}"} class="td-sscc-row">
      <td>
        <span class={["td-sscc-unit", @nested && "is-nested"]}>
          <button
            :if={@serial_entries != [] or @unconfirmed > 0}
            type="button"
            class="td-sscc-caret"
            aria-expanded={to_string(@open)}
            aria-label="Show serial numbers"
            phx-click="toggle_row"
            phx-value-key={@key}
          >
            <.td_icon name="caret-right" />
          </button>
          <span :if={@serial_entries == [] and @unconfirmed == 0} class="td-sscc-caret-spacer"></span>
          <span class="td-mono">{@sscc || "No case label"}</span>
        </span>
      </td>
      <td>
        <span class="td-sscc-product">{@batch.product_name}</span>
        <span :if={@batch.gtin} class="td-sscc-sub td-mono">GTIN {@batch.gtin}</span>
      </td>
      <td class="td-mono">{@batch.batch_no || "—"}</td>
      <td>{format_expiry(@batch.expiry)}</td>
      <td class="is-num">{number(@received_qty)}</td>
    </tr>
    <tr :if={@show_main and @open} id={"receipt-serials-#{@key}"} class="td-sscc-serials">
      <td colspan="5">
        <div class="td-sscc-serial-group">
          <p :if={@unconfirmed > 0} class="td-note" id={"receipt-unconfirmed-#{@key}"}>
            {number(@unconfirmed)} {if @unconfirmed == 1,
              do: "pack's serial isn't",
              else: "packs' serials aren't"} confirmed yet. This shipper was short, so its serials are confirmed as packs are scanned out.
          </p>
          <div :if={@serial_entries != []} class="td-sscc-chips">
            <span :for={entry <- @serial_entries} class="td-sscc-chip">
              {entry.serial}
              <.td_badge
                :if={entry.condition}
                tone={condition_tone(entry.condition)}
                label={condition_label(entry.condition)}
              />
            </span>
          </div>
        </div>
      </td>
    </tr>
    <tr
      :for={line <- @follow_up}
      id={"goods-receipt-line-#{line.id}"}
      class="td-sscc-row is-follow-up"
    >
      <td>
        <span class={["td-sscc-unit", @nested && "is-nested"]}>
          <span class="td-sscc-caret-spacer"></span>
          <span class="td-mono">{@sscc || "No case label"}</span>
        </span>
      </td>
      <td>
        <span class="td-sscc-product">{line.product_name}</span>
        <span class="td-sscc-sub">
          {if line.serials == [], do: "No serial", else: Enum.join(line.serials, ", ")}
          <.td_badge
            :if={line.condition}
            tone={condition_tone(line.condition)}
            label={condition_label(line.condition)}
          />
          <span :if={line.resolution_reference not in [nil, ""]}>
            · Reference {line.resolution_reference}
          </span>
        </span>
      </td>
      <td class="td-mono">{line.batch_no || "—"}</td>
      <td>{format_expiry(line.expiry)}</td>
      <td class="is-num">
        <div
          :if={line.resolvable}
          id={"discrepancy-actions-#{line.discrepancy_id}"}
          class="td-receipt-resolve"
        >
          <.td_button
            :for={status <- ["found", "lost", "stolen"]}
            id={"discrepancy-#{line.discrepancy_id}-#{status}"}
            label={condition_label(String.to_existing_atom(status))}
            phx-click="open_resolve"
            phx-value-id={line.discrepancy_id}
            phx-value-status={status}
          />
        </div>
        <span :if={!line.resolvable}>{number(line.quantity)}</span>
      </td>
    </tr>
    """
  end

  attr :receipt, :map, required: true
  attr :consignment, :map, required: true
  attr :groups, :list, required: true
  attr :open, :any, required: true
  attr :tab, :string, required: true
  attr :back_path, :string, required: true

  defp consignment_receipt(assigns) do
    assigns =
      assigns
      |> assign(:shipment, assigns.consignment.shipment)
      |> assign(:event, assigns.consignment.reporting_event)
      |> assign(:open_count, open_count(assigns.receipt))
      |> assign(:expiry, receipt_earliest_expiry(assigns.groups))

    ~H"""
    <.td_back_link
      id="receipt-back"
      to={@back_path}
      label={ThamaniDawaWeb.ReturnTo.label(@back_path, "Back to Receiving")}
    />
    <.td_page_header title={@receipt.number}>
      <:status>
        <div id="receipt-status" class="flex flex-wrap items-center gap-2">
          <.td_badge :if={@open_count == 0} tone="success" label="Received" />
          <.td_badge
            :if={@open_count > 0}
            tone="warning"
            label={"#{number(@open_count)} open #{if @open_count == 1, do: "discrepancy", else: "discrepancies"}"}
          />
        </div>
      </:status>
      <:meta>
        <div id="receipt-route" class="td-shipment-route-line">
          <span>{supplier_summary(@receipt)}</span>
          <.td_icon name="arrow-right" class="size-3.5" />
          <b class="font-medium">{warehouse_summary(@receipt.items)}</b>
          <span :if={warehouse_gln(@receipt.items)} class="td-mono">
            GLN {warehouse_gln(@receipt.items)}
          </span>
        </div>
      </:meta>
      <:actions>
        <.td_button
          id="goods-receipt-print"
          type="button"
          label="Print GRN"
          glyph="printer"
          phx-click="open_print"
        />
      </:actions>
    </.td_page_header>

    <div class="td-recipe td-list-page td-detail-page" id="distributor-receipt">
      <div class="td-pad td-stack">
        <div :if={@open_count > 0} class="td-ban is-warning" id="receipt-open-banner">
          <.td_icon name="warning" />
          <span>Resolve each open line once you have agreed it with the sender.</span>
        </div>

        <.td_glance_strip id="receipt-glance">
          <.td_glance_cell
            id="receipt-total-ssccs"
            caption="SSCCs"
            value={number(sscc_count(@groups))}
          >
            <:icon><.td_icon name="package" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="receipt-total-units"
            caption="Units"
            value={ThamaniDawaWeb.DistributorComponents.number(received_units(@receipt))}
          >
            <:icon><.td_icon name="pill" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="receipt-total-products"
            caption="Products"
            value={"#{number(receipt_product_count(@groups))} · #{number(receipt_batch_count(@groups))} #{if receipt_batch_count(@groups) == 1, do: "batch", else: "batches"}"}
          >
            <:icon><.td_icon name="barcode" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="receipt-total-expiry"
            caption="Earliest expiry"
            value={format_month(@expiry)}
          >
            <:icon><.td_icon name="calendar-blank" /></:icon>
          </.td_glance_cell>
        </.td_glance_strip>
      </div>

      <nav id="receipt-tabs" class="td-tabs" aria-label="Receipt sections">
        <.td_tab
          id="receipt-tab-contents"
          label="Contents"
          active={@tab == "contents"}
          phx-click="tab"
          phx-value-tab="contents"
        />
        <.td_tab
          id="receipt-tab-documents"
          label="Documents"
          count={length(@receipt.attachments)}
          active={@tab == "documents"}
          phx-click="tab"
          phx-value-tab="documents"
        />
        <.td_tab
          id="receipt-tab-activity"
          label="Activity"
          active={@tab == "activity"}
          phx-click="tab"
          phx-value-tab="activity"
        />
      </nav>

      <div :if={@tab == "contents"} class="td-pad td-receive-main" id="receipt-contents">
        <div class="td-receive-layout">
          <div class="td-receive-main"></div>

          <aside class="td-receive-rail">
            <section class="td-card" id="receipt-details">
              <.td_card_header title="Details" />
              <div class="td-receive-rail-body">
                <dl class="td-kv-list">
                  <div>
                    <dt>Received</dt>
                    <dd>
                      {ThamaniDawaWeb.TimeFormat.datetime(@receipt.received_at)}
                      <small class="td-note block">by {received_by_label(@receipt)}</small>
                    </dd>
                  </div>
                  <div>
                    <dt>From shipment</dt>
                    <dd class="td-mono" id="receipt-source-shipment">
                      {(@shipment && @shipment.reference) || "—"}
                    </dd>
                  </div>
                  <div>
                    <dt>Order</dt>
                    <dd class="td-mono">{(@shipment && @shipment.order_number) || "—"}</dd>
                  </div>
                  <div>
                    <dt>Reported to PPB</dt>
                    <dd id="receipt-reporting">
                      <.td_badge tone={epcis_tone(@event)} label={epcis_status_label(@event)} />
                    </dd>
                  </div>
                </dl>
              </div>
            </section>
          </aside>
        </div>
        <section class="td-card" id="receipt-items-card">
          <.td_card_header title="Received" subtitle="Open an SSCC to see its serials.">
            <:actions>
              <.td_button
                :if={serial_keys(@groups) != []}
                id="toggle-all-receipt-rows"
                label={if all_rows_open?(@groups, @open), do: "Collapse all", else: "Expand all"}
                phx-click="toggle_all"
              />
            </:actions>
          </.td_card_header>
          <div class="td-list-table td-sscc-tree" id="goods-receipt-items">
            <table class="td-rows">
              <thead>
                <tr>
                  <th>SSCC</th>
                  <th>Product</th>
                  <th>Batch</th>
                  <th>Expiry</th>
                  <th class="is-num">Units</th>
                </tr>
              </thead>
              <tbody>
                <%= for {group, gi} <- Enum.with_index(@groups), {batch, bi} <- Enum.with_index(group.batches) do %>
                  <.receipt_row
                    key={"#{gi}-#{bi}"}
                    sscc={group.sscc}
                    batch={batch}
                    nested={false}
                    open={MapSet.member?(@open, "#{gi}-#{bi}")}
                  />
                <% end %>
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <div :if={@tab == "documents"} class="td-pad" id="receipt-documents">
        <section class="td-card" id="receipt-documents-card">
          <.td_card_header title="Documents" subtitle={documents_subtitle(@receipt.attachments)} />
          <div class="td-receive-rail-body">
            <p :if={@receipt.attachments == []} class="td-note">No documents attached.</p>
            <ul :if={@receipt.attachments != []} id="goods-receipt-documents" class="td-receipt-docs">
              <li
                :for={attachment <- @receipt.attachments}
                id={"goods-receipt-document-#{attachment.id}"}
                class="td-receipt-doc"
              >
                <span class="td-receipt-doc-kind">{document_short_kind(attachment)}</span>
                <span class="td-receipt-doc-name" title={attachment.filename}>
                  {attachment.filename}
                  <small>
                    {doc_type_label(attachment.doc_type)} · {format_file_size(attachment.byte_size)}
                  </small>
                </span>
                <.td_icon_button
                  href={attachment.path}
                  id={"goods-receipt-document-#{attachment.id}-preview"}
                  label={"Preview #{attachment.filename}"}
                >
                  <:icon><.td_icon name="eye" /></:icon>
                </.td_icon_button>
                <.td_icon_button
                  id={"goods-receipt-document-#{attachment.id}-download"}
                  label={"Download #{attachment.filename}"}
                  phx-click={JS.push("download_document", value: %{id: attachment.id})}
                >
                  <:icon><.td_icon name="download-simple" /></:icon>
                </.td_icon_button>
              </li>
            </ul>
          </div>
        </section>
      </div>

      <div :if={@tab == "activity"} class="td-pad" id="receipt-activity">
        <section class="td-card" id="receipt-lifecycle">
          <.td_card_header title="Activity" subtitle="Times in EAT" />
          <ol class="td-list">
            <li :if={@shipment && @shipment.shipped_at} class="td-li">
              <.td_orb seed="dispatch" size={24} />
              <div class="td-li-g">
                <b>Dispatched from {@shipment.origin_company || "the sender"}</b>
                <span>{ThamaniDawaWeb.TimeFormat.datetime(@shipment.shipped_at)}</span>
              </div>
            </li>
            <li class="td-li">
              <.td_orb seed={received_by_label(@receipt)} size={24} />
              <div class="td-li-g">
                <b>Received into {warehouse_summary(@receipt.items)}</b>
                <span>
                  {received_by_label(@receipt)} · {ThamaniDawaWeb.TimeFormat.datetime(
                    @receipt.received_at
                  )}
                </span>
              </div>
            </li>
            <li class="td-li" id="receipt-epcis">
              <.td_orb seed="epcis" size={24} />
              <div class="td-li-g">
                <b>EPCIS receiving event</b>
                <span>
                  {if @event,
                    do: ThamaniDawaWeb.TimeFormat.datetime(@event.updated_at),
                    else: "Not reported to PPB yet"}
                </span>
              </div>
              <.td_badge tone={epcis_tone(@event)} label={epcis_status_label(@event)} />
            </li>
          </ol>
        </section>
      </div>
    </div>
    """
  end

  defp sscc_count(groups),
    do: groups |> Enum.map(& &1.sscc) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> length()

  defp epcis_status_label(nil), do: "Not submitted"
  defp epcis_status_label(%{status: "accepted"}), do: "Accepted"
  defp epcis_status_label(%{status: "warning"}), do: "Sent with warnings"
  defp epcis_status_label(%{status: "pending"}), do: "Sending"
  defp epcis_status_label(%{status: "blocked"}), do: "Blocked"
  defp epcis_status_label(%{status: status}) when status in ["rejected", "dead"], do: "Failed"
  defp epcis_status_label(%{status: status}), do: Phoenix.Naming.humanize(status)

  defp epcis_tone(nil), do: "neutral"
  defp epcis_tone(%{status: "accepted"}), do: "success"
  defp epcis_tone(%{status: status}) when status in ~w(pending warning blocked), do: "warning"
  defp epcis_tone(%{status: status}) when status in ~w(rejected dead), do: "danger"
  defp epcis_tone(_event), do: "neutral"

  attr :receipt, :map, required: true
  attr :groups, :list, required: true

  defp grn_paper(assigns) do
    assigns =
      assigns
      |> assign(:lines, grn_lines(assigns.groups))
      |> assign(:warehouse, warehouse_summary(assigns.receipt.items))
      |> assign(:warehouse_gln, warehouse_gln(assigns.receipt.items))

    ~H"""
    <article class="td-paper td-print-doc" id="grn-document">
      <header class="td-paper-head">
        <div>
          <div class="td-paper-org">{@warehouse}</div>
          <div :if={@warehouse_gln} class="td-paper-muted td-paper-mono">GLN {@warehouse_gln}</div>
        </div>
        <div class="td-paper-title">
          <h1>Goods received note</h1>
          <dl class="td-paper-meta">
            <dt>GRN</dt>
            <dd class="td-paper-mono">{@receipt.number}</dd>
            <dt>Received</dt>
            <dd>{ThamaniDawaWeb.TimeFormat.datetime(@receipt.received_at)}</dd>
            <dt>Method</dt>
            <dd>{receipt_source_label(@receipt)}</dd>
          </dl>
        </div>
      </header>

      <section class="td-paper-parties">
        <div>
          <h2>Received from</h2>
          <p class="td-paper-strong">{supplier_summary(@receipt)}</p>
          <p :if={@receipt.origin_gln} class="td-paper-mono">GLN {@receipt.origin_gln}</p>
        </div>
        <div>
          <h2>Received into</h2>
          <p class="td-paper-strong">{@warehouse}</p>
          <p :if={@warehouse_gln} class="td-paper-mono">GLN {@warehouse_gln}</p>
        </div>
      </section>

      <table class="td-paper-table" id="grn-lines">
        <thead>
          <tr>
            <th class="is-n">#</th>
            <th>SSCC</th>
            <th>Product</th>
            <th>GTIN</th>
            <th>Batch</th>
            <th>Expiry</th>
            <th class="is-num">Quantity</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={{line, index} <- Enum.with_index(@lines, 1)} id={"grn-line-#{index}"}>
            <td class="is-n">{index}</td>
            <td class="td-paper-mono">{line.sscc || "—"}</td>
            <td>{line.product_name}</td>
            <td class="td-paper-mono">{line.gtin || "—"}</td>
            <td>{line.batch_no || "—"}</td>
            <td>{format_expiry(line.expiry)}</td>
            <td class="is-num">{number(line.quantity)}</td>
          </tr>
        </tbody>
        <tfoot>
          <tr>
            <td colspan="6">Total units</td>
            <td class="is-num">{number(Enum.sum(Enum.map(@lines, & &1.quantity)))}</td>
          </tr>
        </tfoot>
      </table>

      <section class="td-paper-sign">
        <div>
          <h2>Received by</h2>
          <div class="td-paper-line">Name<b>{received_by_label(@receipt)}</b></div>
          <div class="td-paper-line">Signature</div>
          <div class="td-paper-line">
            Date<b>{ThamaniDawaWeb.TimeFormat.datetime(@receipt.received_at)}</b>
          </div>
        </div>
        <div>
          <h2>Checked by</h2>
          <div class="td-paper-line">Name</div>
          <div class="td-paper-line">Signature</div>
          <div class="td-paper-line">Date</div>
        </div>
      </section>
    </article>
    """
  end

  defp grn_lines(groups) do
    for group <- groups,
        batch <- group.batches,
        received = received_lines(batch.lines),
        received != [] do
      %{
        sscc: group.sscc,
        product_name: batch.product_name,
        gtin: batch.gtin,
        batch_no: batch.batch_no,
        expiry: batch.expiry,
        quantity: received |> Enum.map(&(&1.quantity || 0)) |> Enum.sum()
      }
    end
  end

  defp condition_tone(status) when status in [:found], do: "success"

  defp condition_tone(status) when status in [:missing, :stolen, :destroyed, :recalled],
    do: "danger"

  defp condition_tone(_status), do: "warning"

  defp serial_keys(groups) do
    for {group, gi} <- Enum.with_index(groups),
        {batch, bi} <- Enum.with_index(group.batches),
        Enum.any?(received_lines(batch.lines), &(&1.serials != [])),
        do: "#{gi}-#{bi}"
  end

  defp all_rows_open?(groups, open) do
    keys = serial_keys(groups)
    keys != [] and Enum.all?(keys, &MapSet.member?(open, &1))
  end

  defp received_units(receipt), do: Enum.sum(Enum.map(receipt.items, &(&1.quantity || 0)))

  defp outcome_counts(receipt) do
    by_status = fn status ->
      receipt.items
      |> Enum.filter(&(&1.status == status))
      |> Enum.map(&(&1.quantity || 0))
      |> Enum.sum()
    end

    lines = if is_list(receipt.discrepancies), do: receipt.discrepancies, else: []

    by_line = fn status ->
      lines |> Enum.filter(&(&1.status == status)) |> Enum.map(& &1.quantity) |> Enum.sum()
    end

    counts = [
      {"Damaged", by_status.(:damaged)},
      {"Expired", by_status.(:expired)},
      {"Missing", by_line.(:open)},
      {"Lost", by_line.(:lost)},
      {"Stolen", by_line.(:stolen)}
    ]

    expected = received_units(receipt) + by_line.(:open) + by_line.(:lost) + by_line.(:stolen)

    [{"Expected", expected, nil}, {"In stock", by_status.(:active), found_note(by_line.(:found))}] ++
      for {label, n} <- counts, n > 0, do: {label, n, nil}
  end

  defp found_note(0), do: nil
  defp found_note(n), do: "· #{n} found later"

  defp shipper_count(groups, receipt) do
    groups
    |> Enum.map(& &1.sscc)
    |> Enum.reject(&(is_nil(&1) or (receipt.sscc_kind == :pallet and &1 == receipt.sscc)))
    |> Enum.uniq()
    |> length()
  end

  defp all_batches(groups), do: Enum.flat_map(groups, & &1.batches)

  defp receipt_product_count(groups),
    do: groups |> all_batches() |> Enum.uniq_by(&(&1.gtin || &1.product_name)) |> length()

  defp receipt_batch_count(groups),
    do: groups |> all_batches() |> Enum.uniq_by(&{&1.gtin, &1.batch_no}) |> length()

  defp receipt_earliest_expiry(groups) do
    groups
    |> all_batches()
    |> Enum.map(& &1.expiry)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(Date, fn -> nil end)
  end

  defp format_month(nil), do: "—"
  defp format_month(date), do: Calendar.strftime(date, "%b %Y")

  defp months_left(date) do
    today = Date.utc_today()
    months = (date.year - today.year) * 12 + date.month - today.month
    if months < 0, do: "expired", else: "#{months} mo"
  end

  defp receipt_unit_title(%{sscc: sscc, sscc_kind: :pallet}) when is_binary(sscc),
    do: "Pallet #{sscc}"

  defp receipt_unit_title(%{sscc: sscc}) when is_binary(sscc), do: "Shipper #{sscc}"
  defp receipt_unit_title(_receipt), do: "Delivery"

  defp receipt_source_label(%{needs_review: true}), do: "Entered by hand"

  defp receipt_source_label(%{manufacturer_shipment_id: id}) when not is_nil(id),
    do: "Received from the dispatch record on Thamani Dawa"

  defp receipt_source_label(%{sscc: sscc}) when is_binary(sscc), do: "Received by SSCC scan"
  defp receipt_source_label(_receipt), do: "Received"

  defp warehouse_gln(items) do
    case items |> Enum.map(& &1.site) |> Enum.reject(&is_nil/1) |> Enum.uniq_by(& &1.id) do
      [site] -> site.gln
      _ -> nil
    end
  end

  defp documents_subtitle([]), do: "Delivery note, invoice, CoA"
  defp documents_subtitle([_]), do: "1 attached"
  defp documents_subtitle(list), do: "#{number(length(list))} attached"

  defp document_short_kind(%{content_type: "application/pdf"}), do: "PDF"
  defp document_short_kind(%{content_type: "image/" <> _}), do: "IMG"
  defp document_short_kind(_attachment), do: "DOC"

  defp supplier_summary(%{origin_gln: origin_gln} = receipt) when is_binary(origin_gln),
    do: receipt.origin_company || "—"

  defp supplier_summary(receipt),
    do: summary(receipt.items, :supplier_id, :supplier, "Multiple suppliers")

  defp warehouse_summary(items), do: summary(items, :site_id, :site, "Multiple warehouses")

  defp summary(items, id_field, association, multiple) do
    case items |> Enum.map(&Map.get(&1, id_field)) |> Enum.uniq() do
      [nil] -> "—"
      [_id] -> items |> hd() |> Map.get(association) |> then(&if(&1, do: &1.name, else: "—"))
      _ -> multiple
    end
  end

  defp received_by_label(%{received_by: %{name: name}}) when is_binary(name) and name != "",
    do: name

  defp received_by_label(%{received_by: %{email: email}}) when is_binary(email), do: email
  defp received_by_label(_receipt), do: "—"

  defp receipt_received_at(dt) do
    ThamaniDawaWeb.TimeFormat.datetime(dt) <> " EAT"
  end

  defp follow_up_from_groups(groups) do
    groups
    |> Enum.flat_map(& &1.batches)
    |> Enum.flat_map(&follow_up_lines(&1.lines))
  end

  def render(assigns) do
    groups = receipt_groups(assigns.receipt)

    assigns =
      assigns
      |> assign(:receipt_groups, groups)
      |> assign(:receipt_follow_up, follow_up_from_groups(groups))

    ~H"""
    <.receipt_shell
      portal={@receiving_portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={@receiving_index_path}
    >
      <%= if @receiving_portal == :organization do %>
        <div class="td-recipe">
          <.td_page_header title="Goods receipt" subtitle={receipt_received_at(@receipt.received_at)}>
            <:actions>
              <.td_badge tone="success" label="Received" />
              <.td_button
                id="goods-receipt-print"
                type="button"
                variant="secondary"
                label="Print"
                glyph="printer"
                phx-click="open_print"
              />
            </:actions>
          </.td_page_header>
          <div class="td-kv-grid">
            <.td_key_value label="Receipt" value={@receipt.number} mono />
            <.td_key_value label="Supplier" value={supplier_summary(@receipt)} />
            <.td_key_value label="Warehouse" value={warehouse_summary(@receipt.items)} />
            <.td_key_value label="Received by" value={received_by_label(@receipt)} />
          </div>

          <section class="mt-6">
            <.td_card_header title="Items" subtitle="Batches checked in on this receipt." />
            <table :if={@receipt_groups != []} id="goods-receipt-items" class="td-rows">
              <thead>
                <tr>
                  <th>Product</th>
                  <th>Batch</th>
                  <th>Expiry</th>
                  <th>Location</th>
                  <th class="is-num">Quantity</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={batch <- Enum.flat_map(@receipt_groups, & &1.batches)}>
                  <td>{batch.product_name}</td>
                  <td class="is-num">{batch.batch_no || "—"}</td>
                  <td>{format_expiry(batch.expiry)}</td>
                  <td>{batch.location}</td>
                  <td class="is-num">
                    {number(batch.quantity)} {Products.unit_label(batch.uom)}
                  </td>
                </tr>
              </tbody>
            </table>
            <.blank_state
              :if={@receipt_groups == []}
              icon="hero-archive-box"
              title="Nothing on this receipt"
            >
              Received batches and missing lines will show here.
            </.blank_state>

            <div :if={@receipt_follow_up != []} class="mt-4">
              <p class="td-muted">Not confirmed</p>
              <ul class="mt-3 grid gap-3 sm:grid-cols-2">
                <li
                  :for={line <- @receipt_follow_up}
                  id={"goods-receipt-line-#{line.id}"}
                  class="rounded-xl border border-thamani-stone bg-td-surface p-3"
                >
                  <div class="flex items-start justify-between gap-3">
                    <p class="min-w-0 text-sm font-medium">{line.product_name}</p>
                    <span
                      :if={line.condition}
                      class={[
                        "inline-flex shrink-0 items-center rounded-full px-2 py-0.5 text-xs font-medium",
                        condition_classes(line.condition)
                      ]}
                    >
                      {condition_label(line.condition)}
                    </span>
                  </div>
                  <p
                    :if={line.resolution_reference not in [nil, ""]}
                    class="mt-2 text-xs text-thamani-pewter"
                  >
                    Reference <span class="font-medium">{line.resolution_reference}</span>
                  </p>
                  <div
                    :if={line.resolvable}
                    id={"discrepancy-actions-#{line.discrepancy_id}"}
                    class="mt-3 flex flex-wrap gap-2"
                  >
                    <button
                      :for={status <- ["found", "lost", "stolen"]}
                      type="button"
                      id={"discrepancy-#{line.discrepancy_id}-#{status}"}
                      phx-click="open_resolve"
                      phx-value-id={line.discrepancy_id}
                      phx-value-status={status}
                      class="td-chip"
                    >
                      {condition_label(String.to_existing_atom(status))}
                    </button>
                  </div>
                </li>
              </ul>
            </div>
          </section>

          <section class="mt-6">
            <.td_card_header
              title="Documents"
              subtitle="GRN, invoice, and any other documents attached to this delivery."
            />
            <p :if={@receipt.attachments == []} class="td-muted mt-3">No documents attached.</p>
            <ul
              :if={@receipt.attachments != []}
              id="goods-receipt-documents"
              class="mt-3 grid gap-3 sm:grid-cols-2 xl:grid-cols-3"
            >
              <li
                :for={attachment <- @receipt.attachments}
                id={"goods-receipt-document-#{attachment.id}"}
                class="td-doc-card"
              >
                <p class="td-doc-name" title={attachment.filename}>{attachment.filename}</p>
                <p class="td-muted">
                  {doc_type_label(attachment.doc_type)} · {document_kind(attachment)} · {format_file_size(
                    attachment.byte_size
                  )}
                </p>
                <div class="td-doc-actions">
                  <a
                    href={attachment.path}
                    target="_blank"
                    rel="noopener"
                    aria-label={"Preview #{attachment.filename}"}
                    class="td-btn is-secondary"
                  >
                    Preview
                  </a>
                  <button
                    type="button"
                    id={"goods-receipt-document-#{attachment.id}-print"}
                    class="td-btn is-secondary"
                    phx-click="open_print"
                    phx-value-id={attachment.id}
                    aria-label={"Print #{attachment.filename}"}
                  >
                    Print
                  </button>
                  <button
                    type="button"
                    id={"goods-receipt-document-#{attachment.id}-download"}
                    class="td-btn is-primary"
                    phx-click="download_document"
                    phx-value-id={attachment.id}
                    aria-label={"Download #{attachment.filename}"}
                  >
                    Download
                  </button>
                </div>
              </li>
            </ul>
          </section>

          <.td_browser_file id="goods-receipt-browser-file" />
          <.td_print
            :if={@print}
            id="goods-receipt-print-dialog"
            paper={@print.paper}
            on_cancel={JS.push("close_print")}
          />
          <.td_download_ready
            :if={@download_ready}
            id="goods-receipt-download-ready"
            filename={@download_ready.filename}
            bytes={@download_ready.bytes || 0}
            on_cancel={JS.push("close_download_ready")}
          />
        </div>
      <% else %>
        <%= if @consignment do %>
          <.consignment_receipt
            receipt={@receipt}
            consignment={@consignment}
            groups={@receipt_groups}
            open={@open}
            tab={@tab}
            back_path={@back_path}
          />
        <% else %>
          <.td_back_link
            id="receipt-back"
            to={@back_path}
            label={ThamaniDawaWeb.ReturnTo.label(@back_path, "Back to Receiving")}
          />
          <div class="td-recipe td-detail-page" id="distributor-receipt">
            <header class="td-idh">
              <div class="td-idh-text">
                <h1 class="td-idh-title">
                  <span>{@receipt.number}</span>
                  <.td_badge
                    :if={open_count(@receipt) > 0}
                    tone="warning"
                    label={"#{open_count(@receipt)} open #{if open_count(@receipt) == 1, do: "discrepancy", else: "discrepancies"}"}
                  />
                  <.td_badge :if={open_count(@receipt) == 0} tone="success" label="Received" />
                  <.td_badge :if={@receipt.needs_review} tone="warning" label="Needs review" />
                </h1>
                <p :if={@receipt.needs_review} class="td-idh-sub" id="receipt-review-note">
                  Entered by hand because GS1 Kenya didn't know the SSCC. Check it against the documents, then mark it reviewed.
                </p>
                <p class="td-idh-sub">
                  Accepted by {received_by_label(@receipt)} · {receipt_received_at(
                    @receipt.received_at
                  )}
                </p>
              </div>
              <div class="td-actions">
                <.td_button
                  id="goods-receipt-print"
                  type="button"
                  label="Print GRN"
                  glyph="printer"
                  phx-click="open_print"
                />
                <.td_button
                  :if={@receipt.needs_review}
                  id="mark-reviewed"
                  variant="primary"
                  label="Mark reviewed"
                  phx-click="mark_reviewed"
                  phx-disable-with="Saving…"
                />
              </div>
            </header>

            <div class="td-pad td-receive-main">
              <div :if={open_count(@receipt) > 0} class="td-ban is-warning" id="receipt-open-banner">
                <.td_icon name="warning" class="size-4" />
                <span>Resolve each open line once you have agreed it with the supplier.</span>
              </div>

              <div class="td-receive-layout">
                <div class="td-receive-main">
                  <section class="td-card" id="receipt-summary">
                    <.td_card_header
                      title={receipt_unit_title(@receipt)}
                      subtitle={receipt_source_label(@receipt)}
                    />
                    <div class="td-receive-route" id="receipt-route">
                      <div class="td-receive-party">
                        <span class="td-receive-party-icon"><.td_icon name="factory" /></span>
                        <div>
                          <span>Received from</span>
                          <strong>{supplier_summary(@receipt)}</strong>
                          <small :if={@receipt.origin_gln} class="td-mono">GLN {@receipt.origin_gln}</small>
                        </div>
                      </div>
                      <span class="td-receive-route-arrow" aria-hidden="true"><.td_icon name="arrow-right" /></span>
                      <div class="td-receive-party">
                        <span class="td-receive-party-icon is-destination"><.td_icon name="warehouse" /></span>
                        <div>
                          <span>Into</span>
                          <strong>{warehouse_summary(@receipt.items)}</strong>
                          <small :if={warehouse_gln(@receipt.items)} class="td-mono">
                            GLN {warehouse_gln(@receipt.items)}
                          </small>
                        </div>
                      </div>
                    </div>
                    <div class="td-receive-glance" id="receipt-outcome">
                      <div :for={{label, count, note} <- outcome_counts(@receipt)}>
                        <span>{label}</span>
                        <strong>{number(count)}<small :if={note}>{note}</small></strong>
                      </div>
                    </div>
                    <div class="td-receive-glance" id="receipt-glance">
                      <div>
                        <span>Shippers</span>
                        <strong>{number(shipper_count(@receipt_groups, @receipt))}</strong>
                      </div>
                      <div>
                        <span>Products</span>
                        <strong>
                          {number(receipt_product_count(@receipt_groups))}<small>· {number(
                            receipt_batch_count(@receipt_groups)
                          )} {if receipt_batch_count(@receipt_groups) == 1,
                            do: "batch",
                            else: "batches"}</small>
                        </strong>
                      </div>
                      <div>
                        <span>Earliest expiry</span>
                        <strong>
                          {format_month(receipt_earliest_expiry(@receipt_groups))}<small :if={
                            receipt_earliest_expiry(@receipt_groups)
                          }>{months_left(receipt_earliest_expiry(@receipt_groups))}</small>
                        </strong>
                      </div>
                    </div>
                  </section>
                </div>

                <aside class="td-receive-rail">
                  <section class="td-card" id="receipt-details">
                    <.td_card_header title="Receipt" />
                    <div class="td-receive-rail-body">
                      <dl class="td-kv-list">
                        <div>
                          <dt>Number</dt>
                          <dd class="td-mono">{@receipt.number}</dd>
                        </div>
                        <div>
                          <dt>Received by</dt>
                          <dd>{received_by_label(@receipt)}</dd>
                        </div>
                        <div>
                          <dt>Received</dt>
                          <dd>{ThamaniDawaWeb.TimeFormat.datetime(@receipt.received_at)}</dd>
                        </div>
                        <div :if={@receipt.sscc}>
                          <dt>SSCC</dt>
                          <dd class="td-mono">{@receipt.sscc}</dd>
                        </div>
                      </dl>
                    </div>
                  </section>

                  <section class="td-card" id="receipt-documents-card">
                    <.td_card_header
                      title="Documents"
                      subtitle={documents_subtitle(@receipt.attachments)}
                    />
                    <div class="td-receive-rail-body">
                      <p :if={@receipt.attachments == []} class="td-note">No documents attached.</p>
                      <ul
                        :if={@receipt.attachments != []}
                        id="goods-receipt-documents"
                        class="td-receipt-docs"
                      >
                        <li
                          :for={attachment <- @receipt.attachments}
                          id={"goods-receipt-document-#{attachment.id}"}
                          class="td-receipt-doc"
                        >
                          <span class="td-receipt-doc-kind">{document_short_kind(attachment)}</span>
                          <span class="td-receipt-doc-name" title={attachment.filename}>
                            {attachment.filename}
                            <small>{doc_type_label(attachment.doc_type)} · {format_file_size(
                              attachment.byte_size
                            )}</small>
                          </span>
                          <.td_icon_button
                            href={attachment.path}
                            id={"goods-receipt-document-#{attachment.id}-preview"}
                            label={"Preview #{attachment.filename}"}
                          >
                            <:icon><.td_icon name="eye" /></:icon>
                          </.td_icon_button>
                          <.td_icon_button
                            id={"goods-receipt-document-#{attachment.id}-download"}
                            label={"Download #{attachment.filename}"}
                            phx-click={JS.push("download_document", value: %{id: attachment.id})}
                          >
                            <:icon><.td_icon name="download-simple" /></:icon>
                          </.td_icon_button>
                        </li>
                      </ul>
                    </div>
                  </section>
                </aside>
              </div>
              <section class="td-card" id="receipt-items-card">
                <.td_card_header
                  title="Items received"
                  subtitle="Expand a row to see its serial numbers."
                >
                  <:actions>
                    <.td_button
                      :if={serial_keys(@receipt_groups) != []}
                      id="toggle-all-receipt-rows"
                      label={
                        if all_rows_open?(@receipt_groups, @open),
                          do: "Collapse all",
                          else: "Expand all"
                      }
                      phx-click="toggle_all"
                    />
                  </:actions>
                </.td_card_header>
                <.td_empty
                  :if={@receipt_groups == []}
                  title="Nothing on this receipt"
                  hint="Received batches and missing lines will show here."
                />
                <div
                  :if={@receipt_groups != []}
                  class="td-list-table td-sscc-tree"
                  id="goods-receipt-items"
                >
                  <table class="td-rows">
                    <thead>
                      <tr>
                        <th>Unit</th>
                        <th>Product</th>
                        <th>Batch</th>
                        <th>Expiry</th>
                        <th class="is-num">Qty</th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr
                        :if={@receipt.sscc_kind == :pallet}
                        class="td-sscc-group"
                        id="receipt-pallet-row"
                      >
                        <td>
                          <span class="td-sscc-unit">
                            <.td_badge label="Pallet" />
                            <span class="td-mono">{@receipt.sscc}</span>
                          </span>
                        </td>
                        <td class="td-sscc-sub">
                          {number(shipper_count(@receipt_groups, @receipt))} shippers
                        </td>
                        <td></td>
                        <td></td>
                        <td class="is-num">{number(received_units(@receipt))}</td>
                      </tr>
                      <%= for {group, gi} <- Enum.with_index(@receipt_groups), {batch, bi} <- Enum.with_index(group.batches) do %>
                        <.receipt_row
                          key={"#{gi}-#{bi}"}
                          sscc={group.sscc}
                          batch={batch}
                          nested={@receipt.sscc_kind == :pallet and group.sscc != @receipt.sscc}
                          open={MapSet.member?(@open, "#{gi}-#{bi}")}
                        />
                      <% end %>
                    </tbody>
                  </table>
                </div>
              </section>
            </div>
          </div>
        <% end %>
      <% end %>

      <.td_modal
        :if={@grn_preview}
        id="grn-preview-modal"
        class="td-doc-modal"
        show
        width={900}
        title="Goods received note"
        subtitle={@receipt.number}
        on_cancel={JS.push("close_grn")}
      >
        <:body>
          <.grn_paper receipt={@receipt} groups={@receipt_groups} />
        </:body>
        <:footer>
          <.td_button label="Close" phx-click="close_grn" />
          <.td_button
            id="grn-print"
            variant="primary"
            glyph="printer"
            label="Print"
            phx-click="print_grn"
          />
        </:footer>
      </.td_modal>

      <.td_browser_file
        :if={@receiving_portal != :organization}
        id="goods-receipt-browser-file"
      />
      <.td_print
        :if={@print && @receiving_portal != :organization}
        id="goods-receipt-print-dialog"
        paper={@print.paper}
        on_cancel={JS.push("close_print")}
      />
      <.td_download_ready
        :if={@download_ready && @receiving_portal != :organization}
        id="goods-receipt-download-ready"
        filename={@download_ready.filename}
        bytes={@download_ready.bytes || 0}
        on_cancel={JS.push("close_download_ready")}
      />

      <.modal
        :if={@resolving_id}
        id="resolve-discrepancy-modal"
        show
        title="Resolve discrepancy"
        subtitle={"Close this line as #{condition_label(String.to_existing_atom(@resolving_status))}. Found means the goods turned up; lost and stolen need an investigation reference."}
        on_cancel={JS.push("close_resolve")}
      >
        <.form
          for={%{}}
          as={:resolve}
          id="resolve-discrepancy-form"
          class="td-modal-form"
          phx-submit="confirm_resolve"
        >
          <.input
            :if={@resolving_quantity > 1}
            type="number"
            name="quantity"
            id="resolve-quantity"
            value={@resolving_quantity}
            min="1"
            max={@resolving_quantity}
            label={"How many, of the #{@resolving_quantity} missing"}
          />
          <.input
            :if={@resolving_status in ["lost", "stolen"]}
            name="resolution_reference"
            value={@resolution_reference}
            label="Investigation reference"
            placeholder="Incident report or case number"
            required
          />
          <input
            :if={@resolving_status == "found"}
            type="hidden"
            name="resolution_reference"
            value=""
          />
          <.input
            type="textarea"
            name="resolution_note"
            id="resolve-note"
            value=""
            label="Note"
            placeholder="For example: supplier is issuing credit note CN-88, or the balance comes with the next delivery."
          />
        </.form>
        <:footer>
          <.td_button type="button" label="Cancel" phx-click="close_resolve" />
          <.td_button
            id="confirm-resolve"
            type="submit"
            form="resolve-discrepancy-form"
            variant="primary"
            label="Mark as resolved"
          />
        </:footer>
      </.modal>
    </.receipt_shell>
    """
  end

  defp open_count(receipt), do: Enum.count(receipt.discrepancies, &(&1.status == :open))

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value

  defp doc_type_label(:delivery_note), do: "Delivery note"
  defp doc_type_label(:invoice), do: "Invoice"
  defp doc_type_label(:coa), do: "Certificate of analysis"
  defp doc_type_label(:po), do: "Purchase order"
  defp doc_type_label(:other), do: "Other document"

  defp document_kind(%{content_type: "application/pdf"}), do: "PDF"
  defp document_kind(%{content_type: "image/jpeg"}), do: "JPEG image"
  defp document_kind(%{content_type: "image/png"}), do: "PNG image"
  defp document_kind(%{content_type: "image/" <> _}), do: "Image"
  defp document_kind(_attachment), do: "Document"

  defp format_file_size(nil), do: "Size unavailable"
  defp format_file_size(bytes) when bytes < 1_000, do: "#{bytes} B"
  defp format_file_size(bytes) when bytes < 1_000_000, do: "#{Float.round(bytes / 1_000, 1)} KB"
  defp format_file_size(bytes), do: "#{Float.round(bytes / 1_000_000, 1)} MB"

  attr :portal, :atom, required: true
  attr :flash, :map, required: true
  attr :current_scope, :map, required: true
  attr :current_path, :string, required: true
  slot :inner_block, required: true

  defp receipt_shell(%{portal: :organization} = assigns) do
    ~H"""
    <Layouts.org_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
      back={@current_path}
      back_label="Back to Receiving"
    >
      {render_slot(@inner_block)}
    </Layouts.org_shell>
    """
  end

  defp receipt_shell(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@current_path}
    >
      {render_slot(@inner_block)}
    </Layouts.distributor_shell>
    """
  end
end
