defmodule ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel do
  @moduledoc """
  The pallet logistic label, laid out like gs1_admin's aggregation pallet label.
  A pallet of one GTIN and batch carries the full GS1 element string; a mixed
  pallet shows MIXED for content and batch and encodes only the SSCC and order number.
  """

  use ThamaniDawaWeb, :html

  attr :pallet, :map, required: true
  attr :on_cancel, JS, required: true

  def modal(assigns) do
    ~H"""
    <.td_modal
      id="pallet-label-modal"
      show
      width={480}
      title="Pallet label"
      subtitle={"SSCC #{@pallet.code} · #{length(@pallet.shipper_ssccs)} shippers"}
      on_cancel={@on_cancel}
    >
      <:body>
        <div class="flex justify-center">
          <.sheet pallet={@pallet} />
        </div>
      </:body>
      <:footer>
        <.td_button type="button" label="Cancel" phx-click={@on_cancel} />
        <.td_button
          id="print-pallet-label-confirm"
          type="button"
          variant="primary"
          glyph="printer"
          label="Print label"
          phx-hook="LabelPrint"
          data-print-target={"#pallet-label-content-#{@pallet.id}"}
          data-print-title={"Pallet-SSCC-#{@pallet.code}"}
          data-label-size="100mm auto"
        />
      </:footer>
    </.td_modal>
    """
  end

  attr :pallet, :map, required: true
  attr :id_prefix, :string, default: "pallet-label"

  def sheet(assigns) do
    assigns = assign(assigns, :label, label(assigns.pallet))

    ~H"""
    <div class="flex flex-col items-center gap-2">
      <div
        id={"#{@id_prefix}-content-#{@pallet.id}"}
        class="td-shipper-label mx-auto my-0 w-[400px] border-2 border-solid border-black bg-white p-0 font-sans text-black printable-sscc-label"
      >
        <div class="flex font-sans text-black">
          <div class="flex-1 border-r-2 border-r-black border-solid p-2">
            <div class="mb-1 font-bold">From Address</div>
            <div class="whitespace-pre-line">{party_lines(@pallet, :from)}</div>
          </div>
          <div class="flex-1 p-2 text-black">
            <div class="mb-1 font-bold">To Address</div>
            <div class="whitespace-pre-line">{party_lines(@pallet, :to)}</div>
          </div>
        </div>

        <div class="px-2.5 py-0">
          <div class="mb-3 flex items-start border-t-2 border-t-black border-solid pt-[8px]">
            <div class="flex min-w-0 flex-1 flex-col">
              <span class="mb-0.5 text-[12px] text-black">SSCC</span>
              <span class="whitespace-nowrap text-[16px] font-bold tracking-tight text-black">
                {@pallet.code}
              </span>
            </div>
            <div class="grid min-w-0 flex-1 justify-end">
              <span class="mb-0.5 text-[12px] text-black">QUANTITY</span>
              <span
                id={"#{@id_prefix}-quantity-#{@pallet.id}"}
                class="text-[18px] font-bold text-black"
              >
                {@label.shipper_count}
              </span>
            </div>
          </div>

          <div class="mb-3 flex items-start">
            <div class="flex min-w-0 flex-1 flex-col">
              <span class="mb-0.5 text-[12px] text-black">CONTENT</span>
              <span
                id={"#{@id_prefix}-content-value-#{@pallet.id}"}
                class="text-[18px] font-bold text-black"
              >
                {@label.content}
              </span>
            </div>
            <div class="grid min-w-0 flex-1 justify-end">
              <span class="mb-0.5 text-[12px] text-black">EXPIRY</span>
              <span class="text-[18px] font-bold text-black">{@label.expiry}</span>
            </div>
          </div>

          <div class="mb-3 flex items-start">
            <div class="flex min-w-0 flex-1 flex-col">
              <span class="mb-0.5 text-[12px] text-black">BATCH/LOT</span>
              <span class="break-all text-[18px] font-bold text-black">{@label.batch}</span>
            </div>
            <div class="grid min-w-0 flex-1 justify-end">
              <span class="mb-0.5 text-[12px] text-black">PROD DATE</span>
              <span class="text-[18px] font-bold text-black">{@label.production}</span>
            </div>
          </div>

          <div class="mb-3 flex items-start border-b-2 border-b-black border-solid pb-[8px]">
            <div class="flex min-w-0 flex-1 flex-col">
              <span class="mb-0.5 text-[12px] text-black">ORDER NUMBER</span>
              <span
                id={"#{@id_prefix}-order-number-#{@pallet.id}"}
                class="text-[18px] font-bold text-black"
              >
                {@label.order_number || "—"}
              </span>
            </div>
          </div>

          <div class="mt-[10px] flex items-start pb-[10px] pl-[35px]">
            <div class="mr-[15px] w-[110px]">
              <canvas
                id={"#{@id_prefix}-barcode-#{@pallet.id}"}
                phx-hook="DataMatrix"
                phx-update="ignore"
                data-barcode={barcode_payload(@pallet.code, @label)}
                class="h-[120px] w-[120px]"
              ></canvas>
            </div>
            <div class="mt-[10px] flex-1 font-sans text-[12px] leading-[1.3] text-black">
              <div :for={{ai, value} <- ai_elements(@pallet.code, @label)}>({ai}) {value}</div>
            </div>
          </div>
        </div>
      </div>
      <p
        :if={!@label.single?}
        id={"#{@id_prefix}-mixed-note-#{@pallet.id}"}
        class="td-note no-print max-w-[400px]"
      >
        This pallet mixes products or batches, so the code carries only the SSCC. Scan it to look up everything on the pallet.
      </p>
    </div>
    """
  end

  def label(pallet) do
    shippers = pallet.shipper_ssccs || []
    lines = shippers |> Enum.map(&{&1.gtin, &1.batch}) |> Enum.uniq()
    single? = length(lines) == 1
    first = List.first(shippers)

    expiry =
      shippers
      |> Enum.map(& &1.expiry_date)
      |> Enum.reject(&is_nil/1)
      |> Enum.min(Date, fn -> nil end)

    %{
      single?: single?,
      mixed?: length(lines) > 1,
      shipper_count: length(shippers),
      gtin14: if(single?, do: gtin14(first.gtin)),
      content: if(single?, do: gtin14(first.gtin) || "—", else: "MIXED"),
      batch: if(single?, do: first.batch || "—", else: "MIXED"),
      expiry: date_ai(expiry),
      production: if(single?, do: date_ai(first.production_date)),
      order_number: present(pallet.order_number)
    }
  end

  defp ai_elements(code, %{single?: true} = label) do
    [
      {"00", code},
      {"01", label.gtin14},
      {"10", label.batch},
      {"17", label.expiry},
      {"11", label.production},
      {"37", to_string(label.shipper_count)},
      {"400", label.order_number}
    ]
    |> Enum.reject(fn {_ai, value} -> value in [nil, "", "—"] end)
  end

  defp ai_elements(code, label) do
    [{"00", code}, {"400", label.order_number}]
    |> Enum.reject(fn {_ai, value} -> value in [nil, ""] end)
  end

  def barcode_payload(code, %{single?: true} = label) do
    gs = <<29>>

    gs <>
      "00" <>
      to_string(code) <>
      gs <>
      "01" <>
      (label.gtin14 || "") <>
      "10" <>
      (label.batch || "") <>
      gs <>
      "17" <>
      (label.expiry || "") <>
      gs <>
      "11" <>
      (label.production || "") <>
      gs <> "37" <> to_string(label.shipper_count) <> order_part(gs, label)
  end

  def barcode_payload(code, label),
    do: <<29>> <> "00" <> to_string(code) <> order_part(<<29>>, label)

  defp order_part(_gs, %{order_number: nil}), do: ""
  defp order_part(gs, %{order_number: po}), do: gs <> "400" <> po

  defp gtin14(nil), do: nil
  defp gtin14(gtin), do: String.pad_leading(String.trim(gtin), 14, "0")

  defp date_ai(nil), do: nil
  defp date_ai(date), do: Calendar.strftime(date, "%y%m%d")

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_value), do: nil

  defp party_lines(pallet, prefix) do
    gln = present(Map.get(pallet, :"#{prefix}_gln"))

    [
      Map.get(pallet, :"#{prefix}_company_name"),
      Map.get(pallet, :"#{prefix}_address"),
      gln && "GLN #{gln}"
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
  end
end
