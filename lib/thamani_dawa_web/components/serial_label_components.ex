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
        <span>GTIN {@product.gtin}</span>
        <span>BATCH {@batch.batch_no}</span>
        <span>MFD {label_date(@batch.production_date)}</span>
        <span>EXP {label_date(@batch.expiry_date)}</span>
        <span>SN {@serial.serial}</span>
      </div>
    </div>
    """
  end

  attr :product, :map, required: true
  attr :batch, :map, required: true
  attr :serials, :list, required: true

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
      <div id="print-labels-sheet" class="td-print-sheet" aria-hidden="true">
        <.serial_label
          :for={serial <- @serials}
          id={"print-label-#{dom_key(serial.serial)}"}
          class="printable-serial-label"
          product={@product}
          batch={@batch}
          serial={serial}
        />
      </div>
      <:footer>
        <.td_button id="cancel-print-labels" label="Cancel" phx-click="close_print" />
        <.td_button
          id="print-batch-labels"
          variant="primary"
          glyph="printer"
          label={"Print #{length(@serials)} labels"}
          phx-hook="PrintAllLabels"
          data-print-target=".printable-serial-label"
          data-label-size="50mm 25mm"
          data-print-mode="clone"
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

  defp label_date(nil), do: ""
  defp label_date(date), do: Calendar.strftime(date, "%d.%m.%Y")
end
