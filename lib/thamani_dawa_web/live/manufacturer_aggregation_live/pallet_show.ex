defmodule ThamaniDawaWeb.ManufacturerAggregationLive.PalletShow do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.ReturnTo

  def mount(%{"id" => id}, _session, socket) do
    pallet = Manufacturing.get_pallet!(socket.assigns.current_scope.organization_id, id)

    {:ok,
     socket
     |> assign(:page_title, "Pallet #{pallet.code}")
     |> assign(:pallet, pallet)
     |> assign(:label?, false)
     |> assign(:shipper_label, nil)
     |> assign(:back_path, ~p"/manufacturer/aggregations")
     |> assign(
       :total_serials,
       Enum.sum(Enum.map(pallet.shipper_ssccs, &(&1.count_of_trade_items || 0)))
     )}
  end

  def handle_params(params, _url, socket) do
    {:noreply, assign(socket, :back_path, ReturnTo.path(params, ~p"/manufacturer/aggregations"))}
  end

  def handle_event("print_label", _params, socket) do
    {:noreply, assign(socket, :label?, true)}
  end

  def handle_event("close_label", _params, socket) do
    {:noreply, assign(socket, :label?, false)}
  end

  def handle_event("open_shipper_label", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {shipper_id, ""} ->
        case Enum.find(socket.assigns.pallet.shipper_ssccs, &(&1.id == shipper_id)) do
          nil -> {:noreply, socket}
          shipper -> {:noreply, assign(socket, :shipper_label, shipper)}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("close_shipper_label", _params, socket),
    do: {:noreply, assign(socket, :shipper_label, nil)}

  defp product_label(sscc) do
    case sscc.batches do
      [%{product: %{name: name}} | _] -> name
      _ -> sscc.gtin || "—"
    end
  end

  defp batch_count(sscc) do
    batches = sscc.batches || []
    if batches == [], do: if(sscc.batch, do: 1, else: 0), else: length(batches)
  end

  # The pallet is a logistic unit, not a trade item: its label only needs the
  # SSCC (AI 00). Contents are itemized on each shipper SSCC it carries.
  defp pallet_barcode_payload(pallet) do
    gs = <<29>>
    gs <> "00" <> to_string(pallet.code) <> gs
  end

  defp pallet_party_lines(pallet, prefix) do
    [
      Map.get(pallet, :"#{prefix}_company_name"),
      Map.get(pallet, :"#{prefix}_address"),
      pallet_gln(pallet, prefix)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n")
  end

  defp pallet_gln(pallet, prefix) do
    case Map.get(pallet, :"#{prefix}_gln") do
      gln when is_binary(gln) and gln != "" -> "GLN #{gln}"
      _ -> nil
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/aggregations"}
    >
      <.td_back_link id="pallet-back" to={@back_path} label="Back to Aggregation" />
      <.td_page_header
        title={@pallet.code}
        subtitle={"Pallet SSCC · #{length(@pallet.shipper_ssccs)} shippers · #{@total_serials} serials"}
      >
        <:actions>
          <.td_button
            id="print-pallet-label"
            label="Print label"
            glyph="printer"
            phx-click="print_label"
          />
          <.td_button
            id="ship-pallet"
            variant="primary"
            label="Ship this pallet"
            navigate={
              ~p"/manufacturer/shipments/new?#{[pallet_id: @pallet.id, return_to: ~p"/manufacturer/aggregations/pallets/#{@pallet.id}"]}"
            }
          />
        </:actions>
      </.td_page_header>

      <div class="grid gap-4 md:grid-cols-2" style="margin-bottom:16px">
        <section class="td-card td-party-card">
          <span class="td-k"><.td_icon name="factory" /> From</span>
          <span class="td-v">{@pallet.from_company_name}</span>
          <span class="td-mono">{@pallet.from_gln}</span>
          <span class="td-a">{@pallet.from_address}</span>
        </section>
        <section class="td-card td-party-card">
          <span class="td-k"><.td_icon name="warehouse" /> To</span>
          <span class="td-v">{@pallet.to_company_name}</span>
          <span class="td-mono">{@pallet.to_gln}</span>
          <span class="td-a">{@pallet.to_address}</span>
        </section>
      </div>

      <section id="pallet-shippers" class="td-card">
        <.td_card_header
          title="Shipper SSCCs"
          subtitle="Each shipper inherits this pallet's parties."
        />

        <div :if={@pallet.shipper_ssccs == []} id="pallet-shippers-empty" class="td-empty-card">
          <p class="td-empty-title">No shipper SSCCs on this pallet</p>
          <p class="td-note">Add a shipper SSCC to start packing GTINs, batches and serials.</p>
        </div>

        <div :if={@pallet.shipper_ssccs != []} class="td-table">
          <table>
            <thead>
              <tr>
                <th>Shipper SSCC</th>
                <th>Product</th>
                <th class="td-num">Batches</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={sscc <- @pallet.shipper_ssccs} id={"pallet-shipper-#{sscc.id}"}>
                <td>
                  <.td_pid
                    id={"pallet-shipper-#{sscc.id}-code"}
                    label={sscc.code}
                    mono
                    navigate={~p"/manufacturer/aggregations/ssccs/#{sscc.id}"}
                  >
                    <:peek>
                      <.td_peek
                        kind="SSCC"
                        title={sscc.code}
                        icon="package"
                        mono
                        subtitle={product_label(sscc)}
                      >
                        <:row :if={sscc.gtin} label="GTIN" mono>{sscc.gtin}</:row>
                        <:row label="Batches">{batch_count(sscc)}</:row>
                      </.td_peek>
                    </:peek>
                  </.td_pid>
                </td>
                <td>
                  <div>{product_label(sscc)}</div>
                  <div :if={sscc.gtin} class="td-mono">{sscc.gtin}</div>
                </td>
                <td class="td-num">{batch_count(sscc)}</td>
                <td>
                  <div class="td-key-row-actions">
                    <.td_button
                      id={"pallet-shipper-#{sscc.id}-open"}
                      variant="secondary"
                      label="Open"
                      navigate={~p"/manufacturer/aggregations/ssccs/#{sscc.id}"}
                    />
                    <.td_button
                      id={"pallet-shipper-#{sscc.id}-serials"}
                      variant="secondary"
                      label="Serials"
                      navigate={~p"/manufacturer/sscc/#{sscc.id}/serials"}
                    />
                    <.td_button
                      id={"pallet-shipper-#{sscc.id}-label"}
                      variant="secondary"
                      label="Label"
                      phx-click="open_shipper_label"
                      phx-value-id={sscc.id}
                    />
                    <.td_button
                      id={"pallet-shipper-#{sscc.id}-export"}
                      variant="secondary"
                      label="Export CSV"
                      href={~p"/manufacturer/sscc/#{sscc.id}/export"}
                    />
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <.td_modal
        :if={@label?}
        id="pallet-label-modal"
        show
        title="Pallet label"
        subtitle={"SSCC #{@pallet.code} · #{length(@pallet.shipper_ssccs)} shippers"}
        on_cancel={JS.push("close_label")}
      >
        <:body>
          <div class="flex justify-center">
            <div
              id={"pallet-label-content-#{@pallet.id}"}
              class="td-shipper-label mx-auto my-0 w-[400px] border-2 border-solid border-black bg-white p-0 font-sans text-black printable-sscc-label"
            >
              <div class="flex font-sans text-black">
                <div class="flex-1 border-r-2 border-r-black border-solid p-2">
                  <div class="mb-1 font-bold">From Address</div>
                  <div class="whitespace-pre-line">{pallet_party_lines(@pallet, :from)}</div>
                </div>
                <div class="flex-1 p-2 text-black">
                  <div><strong>To Address</strong></div>
                  <div class="whitespace-pre-line">{pallet_party_lines(@pallet, :to)}</div>
                </div>
              </div>

              <div class="px-2.5 py-0">
                <div class="mb-3 flex items-start gap-x-3 border-t-2 border-t-black border-solid pt-[8px]">
                  <div class="flex min-w-0 flex-1 flex-col">
                    <span class="mb-0.5 text-[12px] text-black">SSCC</span>
                    <span class="whitespace-nowrap text-[16px] font-bold tracking-tight text-black">
                      {@pallet.code}
                    </span>
                  </div>
                  <div class="grid min-w-0 flex-1 flex-col justify-end">
                    <span class="mb-0.5 text-[12px] text-black">QUANTITY</span>
                    <span class="text-[18px] font-bold text-black">{@total_serials}</span>
                  </div>
                </div>

                <div class="mb-3 flex items-start gap-x-3 border-b-2 border-b-black border-solid pb-[8px]">
                  <div class="flex min-w-0 flex-1 flex-col">
                    <span class="mb-0.5 text-[12px] text-black">SHIPPERS</span>
                    <span class="text-[18px] font-bold text-black">
                      {length(@pallet.shipper_ssccs)}
                    </span>
                  </div>
                  <div class="grid min-w-0 flex-1 flex-col justify-end">
                    <span class="mb-0.5 text-[12px] text-black">UNIT TYPE</span>
                    <span class="text-[18px] font-bold text-black">PALLET</span>
                  </div>
                </div>

                <div class="mt-[10px] flex items-start pb-[10px] pl-[35px]">
                  <div class="mr-[15px] w-[110px]">
                    <canvas
                      id={"pallet-label-barcode-#{@pallet.id}"}
                      phx-hook="DataMatrix"
                      phx-update="ignore"
                      data-barcode={pallet_barcode_payload(@pallet)}
                      class="h-[120px] w-[120px]"
                    ></canvas>
                  </div>
                  <div class="mt-[10px] flex-1 font-sans text-[12px] leading-[1.3] text-black">
                    <div>(00) {@pallet.code}</div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </:body>
        <:footer>
          <.td_button label="Cancel" phx-click="close_label" />
          <.td_button
            id="print-pallet-label-confirm"
            variant="primary"
            glyph="printer"
            label="Print label"
            phx-hook="LabelPrint"
            data-print-target={"#pallet-label-content-#{@pallet.id}"}
            data-label-size="4in 6in"
            phx-click="close_label"
          />
        </:footer>
      </.td_modal>

      <ThamaniDawaWeb.ManufacturerSsccLive.Label.modal
        :if={@shipper_label}
        sscc={@shipper_label}
        product_name={product_label(@shipper_label)}
        on_cancel={JS.push("close_shipper_label")}
      />
    </Layouts.manufacturer_shell>
    """
  end
end
