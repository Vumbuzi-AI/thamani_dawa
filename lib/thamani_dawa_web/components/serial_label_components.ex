defmodule ThamaniDawaWeb.SerialLabelComponents do
  use ThamaniDawaWeb, :html

  attr :id, :string, required: true
  attr :product, :map, required: true
  attr :batch, :map, required: true
  attr :serial, :map, required: true
  attr :class, :string, default: nil

  def serial_label(assigns) do
    ~H"""
    <div id={@id} class={["td-serial-label", @class]}>
      <canvas
        id={"#{@id}-datamatrix"}
        phx-hook="DataMatrix"
        phx-update="ignore"
        data-gs1-text={gs1_text(@product, @batch, @serial)}
        class="td-serial-label-dm"
      ></canvas>
      <div class="td-serial-label-tx">
        <b>{@product.name}</b>
        <.gs1_hri text={gs1_text(@product, @batch, @serial)} />
      </div>
    </div>
    """
  end

  attr :product, :map, required: true
  attr :batch, :map, required: true
  attr :serials, :list, required: true
  attr :labels_url, :string, default: nil, doc: "the batch's labels endpoint (every serial)"
  attr :labels_json, :string, default: nil, doc: "labels as JSON, for a batch with no local rows"

  # Labels are printed from data, fetched when Print is pressed, rather than
  # drawn here first: drawing tens of thousands of labels on the page and
  # copying them into the print job dropped labels on big batches.
  def print_labels_modal(assigns) do
    ~H"""
    <.modal
      id="print-labels-modal"
      show
      size="form"
      title="Print labels"
      subtitle={"#{length(@serials)} DataMatrix labels for batch #{@batch.batch_no}, one per serial."}
      on_cancel={JS.push("close_print")}
    >
      <div class="td-kv-list">
        <div class="td-kv">
          <span class="td-kv-label">Product</span><span class="td-kv-value">{@product.name}</span>
        </div>
        <div class="td-kv">
          <span class="td-kv-label">Batch</span><span class="td-kv-value is-mono">{@batch.batch_no}</span>
        </div>
        <div class="td-kv">
          <span class="td-kv-label">Label size</span><span class="td-kv-value">50 × 25 mm</span>
        </div>
        <div class="td-kv">
          <span class="td-kv-label">Labels</span><span class="td-kv-value">{length(@serials)}</span>
        </div>
      </div>
      <p :if={length(@serials) > 2_000} class="td-note">
        Large batches take a little while to prepare and to appear in the print preview. Keep this tab open.
      </p>
      <:footer>
        <.td_button id="cancel-print-labels" label="Cancel" phx-click="close_print" />
        <.td_button
          id="print-batch-labels"
          variant="primary"
          glyph="printer"
          label={"Print #{length(@serials)} labels"}
          phx-hook="SerialLabelsPrint"
          data-url={@labels_url}
          data-labels={@labels_json}
          data-expected={length(@serials)}
          data-print-title={"#{@product.gtin}-#{@batch.batch_no}-serial-labels"}
          disabled={@serials == []}
        />
      </:footer>
    </.modal>
    """
  end

  def gs1_text(product, batch, serial) do
    [
      {"01", gtin14(product)},
      {"10", batch.batch_no},
      {"11", date_ai(batch.production_date)},
      {"17", date_ai(batch.expiry_date)},
      {"21", serial.serial}
    ]
    |> Enum.reject(fn {_ai, value} -> value in [nil, ""] end)
    |> Enum.map_join(fn {ai, value} -> "(#{ai})#{value}" end)
  end

  def dom_key(value), do: String.replace(value, ~r/[^A-Za-z0-9_-]/, "_")

  defp gtin14(product), do: String.pad_leading(product.gtin, 14, "0")

  defp date_ai(nil), do: ""
  defp date_ai(date), do: Calendar.strftime(date, "%y%m%d")
end
