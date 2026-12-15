defmodule ThamaniDawaWeb.ManufacturerSsccLive.SerialsModal do
  @moduledoc """
  The serials packed in one shipper, shown as a modal with an export link.
  """

  use ThamaniDawaWeb, :html

  attr :id, :string, required: true
  attr :id_prefix, :string, required: true
  attr :sscc, :map, required: true
  attr :serials, :list, required: true
  attr :serial_count, :integer, required: true
  attr :limit, :integer, default: 50
  attr :on_cancel, JS, required: true

  def modal(assigns) do
    ~H"""
    <.td_modal
      id={@id}
      show
      title="Shipper serials"
      subtitle={"SSCC #{@sscc.code} · Batch #{@sscc.batch || "—"} · #{number(@serial_count)} #{if @serial_count == 1, do: "unit", else: "units"}"}
      on_cancel={@on_cancel}
    >
      <:body>
        <p :if={@serials == []} class="td-note">No serials recorded for this shipper.</p>
        <div id={"#{@id_prefix}-list"} class="flex max-h-80 flex-wrap gap-2 overflow-y-auto">
          <span
            :for={serial <- Enum.take(@serials, @limit)}
            class="td-mono rounded-md border border-td-hairline bg-td-wash px-2 py-1 text-xs"
          >
            {serial}
          </span>
        </div>
        <p :if={@serial_count > @limit} id={"#{@id_prefix}-more"} class="td-note mt-3">
          Showing {number(@limit)} of {number(@serial_count)}. Export the CSV to see the rest.
        </p>
      </:body>
      <:footer>
        <.td_button
          id={"#{@id_prefix}-export"}
          variant="primary"
          glyph="download-simple"
          label="Export XLSX"
          href={~p"/manufacturer/sscc/#{@sscc.id}/export"}
        />
      </:footer>
    </.td_modal>
    """
  end
end
