defmodule ThamaniDawaWeb.DistributorShipmentLive.Document do
  @moduledoc """
  Printable dispatch papers for an approved shipment.

  The delivery note is the handover the receiver signs: parties, and one
  line per product, batch, and expiry. The packing list is the carton
  contents: each shipper's SSCC, then the units and serials inside it.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Shipper

  def mount(%{"id" => id} = params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    shipment = Distributor.get_shipment!(organization_id, id)

    if shipment.status == "approved" do
      title =
        if(socket.assigns.live_action == :packing_list, do: "Packing list", else: "Delivery note")

      {:ok,
       socket
       |> assign(:page_title, "#{title} · #{shipment.order_number}")
       |> assign(:shipment, shipment)
       |> assign(
         :back_to,
         ThamaniDawaWeb.ReturnTo.path(params, ~p"/distributor/shipments/#{shipment.id}")
       )}
    else
      {:ok,
       socket
       |> put_flash(:error, "Delivery documents are available once the shipment is approved.")
       |> redirect(to: ~p"/distributor/shipments/#{shipment.id}")}
    end
  end

  def handle_event("confirm_print", _params, socket) do
    {:noreply, push_event(socket, "td:print", %{url: nil})}
  end

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/shipments"}
    >
      <div class="td-recipe td-list-page td-detail-page" id="shipment-document-header">
        <div class="td-doc-toolbar">
          <.td_back_link id="document-back" to={@back_to} label={"Back to #{@shipment.reference}"} />
          <div class="td-doc-toolbar-actions">
            <nav aria-label="Shipment document" class="td-seg">
              <.link
                id="switch-delivery-note"
                navigate={
                  ~p"/distributor/shipments/#{@shipment.id}/delivery-note?#{%{return_to: @back_to}}"
                }
                aria-current={@live_action == :delivery_note && "page"}
                class={["td-seg-item", @live_action == :delivery_note && "is-active"]}
              >
                Delivery note
              </.link>
              <.link
                id="switch-packing-list"
                navigate={
                  ~p"/distributor/shipments/#{@shipment.id}/packing-list?#{%{return_to: @back_to}}"
                }
                aria-current={@live_action == :packing_list && "page"}
                class={["td-seg-item", @live_action == :packing_list && "is-active"]}
              >
                Packing list
              </.link>
            </nav>
            <.td_button
              id="print-shipment-document"
              variant="primary"
              type="button"
              glyph="printer"
              label="Print"
              phx-click="confirm_print"
            />
          </div>
        </div>

        <.paper kind={@live_action} shipment={@shipment} />
        <.td_browser_file id="distributor-document-browser-file" />
      </div>
    </Layouts.distributor_shell>
    """
  end

  attr :kind, :atom, required: true
  attr :shipment, :map, required: true

  @doc "The printable delivery note or packing list, for this page and the shipment modal."
  def paper(assigns) do
    assigns =
      assigns
      |> assign(:title, document_title(assigns.kind))
      |> assign(:lines, delivery_lines(assigns.shipment))
      |> assign(:sections, packing_sections(assigns.shipment))
      |> assign(:unit_count, unit_count(assigns.shipment))
      |> assign(:logistic_units, logistic_units(assigns.shipment))

    ~H"""
    <article id={document_id(@kind)} class="td-paper td-print-doc">
      <header class="td-paper-head">
        <div>
          <div class="td-paper-org">{@shipment.origin_company || "Warehouse"}</div>
          <div class="td-paper-muted">{party_lines(@shipment, :origin)}</div>
          <div class="td-paper-muted td-paper-mono">GLN {@shipment.origin_gln || "—"}</div>
        </div>
        <div class="td-paper-title">
          <h1>{@title}</h1>
          <dl class="td-paper-meta">
            <dt>Shipment</dt>
            <dd class="td-paper-mono">{@shipment.reference}</dd>
            <dt>Order ref</dt>
            <dd>{@shipment.order_number || "—"}</dd>
            <dt>Approved</dt>
            <dd>{short_date(@shipment.approved_at)}</dd>
          </dl>
        </div>
      </header>

      <section class="td-paper-parties">
        <div>
          <h2>Ship from</h2>
          <p class="td-paper-strong">{@shipment.origin_company || "—"}</p>
          <p>{party_lines(@shipment, :origin)}</p>
          <p class="td-paper-mono">GLN {@shipment.origin_gln || "—"}</p>
        </div>
        <div id="shipment-document-destination">
          <h2>Deliver to</h2>
          <p class="td-paper-strong">{@shipment.destination_company || "—"}</p>
          <p>{party_lines(@shipment, :destination)}</p>
          <p class="td-paper-mono">
            {if(@shipment.destination_gln, do: "GLN #{@shipment.destination_gln}", else: "No GLN")}
          </p>
        </div>
      </section>

      <%= if @kind == :delivery_note do %>
        <table class="td-paper-table" id="delivery-note-lines">
          <thead>
            <tr>
              <th class="is-n">#</th>
              <th>Product</th>
              <th>GTIN</th>
              <th>Batch</th>
              <th>Expiry</th>
              <th class="is-num">Quantity</th>
            </tr>
          </thead>
          <tbody>
            <tr :if={@lines == []}>
              <td colspan="6">No units on this shipment.</td>
            </tr>
            <tr :for={{line, index} <- Enum.with_index(@lines, 1)} id={"delivery-line-#{index}"}>
              <td class="is-n">{index}</td>
              <td>{line.product_name || "—"}</td>
              <td class="td-paper-mono">{line.gtin || "—"}</td>
              <td>{line.batch || "—"}</td>
              <td>{short_date(line.expiry)}</td>
              <td class="is-num">{number(line.quantity)}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr>
              <td colspan="5">{tally(@shipment, @unit_count)}. Serials are on the packing list.</td>
              <td class="is-num">{number(@unit_count)}</td>
            </tr>
          </tfoot>
        </table>

        <section>
          <h2>Logistic units ({number(length(@logistic_units))})</h2>
          <p class="td-paper-mono td-paper-codes">
            <span :for={unit <- @logistic_units}>{unit}</span>
          </p>
        </section>

        <section class="td-paper-sign is-three" id="delivery-note-signatures">
          <div id="delivery-note-dispatched-by">
            <h2>Dispatched by</h2>
            <div class="td-paper-line">
              Name<b>{(@shipment.approved_by && @shipment.approved_by.name) || ""}</b>
            </div>
            <div class="td-paper-line">Signature</div>
            <div class="td-paper-line">
              Date<b :if={@shipment.approved_at}>{short_date(@shipment.approved_at)}</b>
            </div>
          </div>
          <div id="delivery-note-checked-by">
            <h2>Checked by</h2>
            <div class="td-paper-line">Name</div>
            <div class="td-paper-line">Signature</div>
            <div class="td-paper-line">Date</div>
          </div>
          <div id="delivery-note-received-by">
            <h2>Received by</h2>
            <div class="td-paper-line">Name</div>
            <div class="td-paper-line">Signature</div>
            <div class="td-paper-line">Date and stamp</div>
          </div>
        </section>
      <% else %>
        <div id="packing-list-shippers">
          <table class="td-paper-table">
            <thead>
              <tr>
                <th>Shipper SSCC</th>
                <th>Product</th>
                <th>Batch</th>
                <th>Expiry</th>
                <th class="is-num">Units</th>
              </tr>
            </thead>
            <%= for section <- @sections do %>
              <%= if section.nested == [] do %>
                <tbody id={"packing-shipper-#{section.shipper.id}"}>
                  <.packing_rows
                    shipper={section.shipper}
                    lines={section.lines}
                    empty="This shipper has no units."
                  />
                </tbody>
              <% else %>
                <tbody id={"packing-shipper-#{section.shipper.id}"}>
                  <tr class="td-paper-group">
                    <td colspan="4">
                      {section_title(section)}
                      <span class="td-paper-mono">SSCC {section.shipper.sscc || "—"}</span>
                      <p
                        id={"packing-pallet-units-#{section.shipper.id}"}
                        class="td-paper-muted"
                      >
                        {count_phrase(length(section.nested), "shipper")} · {count_phrase(
                          nested_units(section),
                          "unit"
                        )} inside
                      </p>
                    </td>
                    <td class="is-num">{number(nested_units(section))}</td>
                  </tr>
                </tbody>
                <tbody
                  :for={child <- section.nested}
                  id={"packing-shipper-#{child.shipper.id}"}
                >
                  <.packing_rows
                    shipper={child.shipper}
                    lines={child.lines}
                    empty="This shipper has no units."
                  />
                </tbody>
              <% end %>
            <% end %>
            <tfoot>
              <tr>
                <td colspan="4">{tally(@shipment, @unit_count)}</td>
                <td class="is-num">{number(@unit_count)}</td>
              </tr>
            </tfoot>
          </table>
        </div>

        <section class="td-paper-sign" id="packing-list-checked-by">
          <div>
            <h2>Checked by</h2>
            <div class="td-paper-line">Name</div>
            <div class="td-paper-line">Signature</div>
            <div class="td-paper-line">Date</div>
          </div>
        </section>
      <% end %>

      <footer class="td-paper-foot">
        <span>{@shipment.reference} · {@title}</span>
        <span>Printed from Thamani Dawa</span>
      </footer>
    </article>
    """
  end

  attr :shipper, :map, required: true
  attr :lines, :list, required: true
  attr :empty, :string, required: true

  defp packing_rows(assigns) do
    ~H"""
    <tr :if={@lines == []}>
      <td class="td-paper-mono">{@shipper.sscc || "—"}</td>
      <td colspan="4">{@empty}</td>
    </tr>
    <tr :for={line <- @lines}>
      <td class="td-paper-mono">{@shipper.sscc || "—"}</td>
      <td>
        {line.product_name || "—"}
        <div :if={line.serials != []} class="td-paper-mono td-paper-codes">
          <span :for={serial <- line.serials}>{serial}</span>
        </div>
      </td>
      <td>{line.batch || "—"}</td>
      <td>{short_date(line.expiry)}</td>
      <td class="is-num">{number(line.quantity)}</td>
    </tr>
    """
  end

  defp document_id(:packing_list), do: "shipment-packing-list"
  defp document_id(_action), do: "shipment-delivery-note"

  defp document_title(:packing_list), do: "Packing list"
  defp document_title(_action), do: "Delivery note"

  defp logistic_units(shipment) do
    shipment.shippers
    |> Enum.filter(&is_nil(&1.parent_shipper_id))
    |> Enum.map(&(&1.sscc || "—"))
  end

  defp unit_count(shipment) do
    Enum.reduce(shipment.shippers, 0, fn shipper, count -> count + length(shipper.items) end)
  end

  defp tally(shipment, unit_count) do
    pallets = Enum.count(shipment.shippers, &Shipper.pallet?/1)
    shippers = length(shipment.shippers) - pallets

    parts =
      [
        pallets > 0 && count_phrase(pallets, "pallet"),
        count_phrase(shippers, "shipper"),
        count_phrase(unit_count, "unit")
      ]
      |> Enum.filter(& &1)
      |> Enum.join(" · ")

    parts
  end

  defp count_phrase(1, word), do: "1 #{word}"
  defp count_phrase(count, word), do: "#{number(count)} #{word}s"

  defp delivery_lines(shipment) do
    shipment.shippers
    |> Enum.flat_map(& &1.items)
    |> Enum.group_by(&line_key/1)
    |> Enum.map(fn {key, items} -> line(key, items) end)
    |> Enum.sort_by(&{&1.product_name || "", &1.batch || ""})
  end

  defp packing_sections(shipment) do
    grouped = Enum.group_by(shipment.shippers, & &1.parent_shipper_id)

    shipment.shippers
    |> Enum.filter(&is_nil(&1.parent_shipper_id))
    |> Enum.map(fn shipper ->
      nested =
        grouped
        |> Map.get(shipper.id, [])
        |> Enum.map(&%{shipper: &1, lines: section_lines(&1)})

      %{shipper: shipper, lines: section_lines(shipper), nested: nested}
    end)
  end

  defp section_lines(shipper) do
    shipper.items
    |> Enum.group_by(&line_key/1)
    |> Enum.map(fn {key, items} -> line(key, items) end)
    |> Enum.sort_by(&{&1.product_name || "", &1.batch || ""})
  end

  defp section_title(%{nested: [_ | _]} = section),
    do: section.shipper.name || "Pallet #{section.shipper.sequence}"

  defp section_title(section),
    do: section.shipper.name || "Shipper #{section.shipper.sequence}"

  defp nested_units(section) do
    Enum.reduce(section.nested, 0, fn child, count ->
      count + Enum.reduce(child.lines, 0, &(&1.quantity + &2))
    end)
  end

  defp line_key(item), do: {item.product_name, item.gtin, item.batch, item.expiry_date}

  defp line({name, gtin, batch, expiry}, items) do
    %{
      product_name: name,
      gtin: gtin,
      batch: batch,
      expiry: expiry,
      quantity: length(items),
      serials: items |> Enum.map(& &1.serial) |> Enum.reject(&is_nil/1) |> Enum.sort()
    }
  end

  defp party_lines(shipment, :origin) do
    [shipment.origin_address, po_box(shipment.origin_po_box)] |> present()
  end

  defp party_lines(shipment, :destination) do
    [shipment.destination_address, po_box(shipment.destination_po_box)] |> present()
  end

  defp po_box(nil), do: nil
  defp po_box(""), do: nil
  defp po_box(box), do: "P.O. Box #{box}"

  defp present(parts) do
    case Enum.reject(parts, &(&1 in [nil, ""])) do
      [] -> "—"
      lines -> Enum.join(lines, ", ")
    end
  end
end
