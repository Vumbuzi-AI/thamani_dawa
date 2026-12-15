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

  defp nav_path("/manufacturer/inventory" <> _), do: ~p"/manufacturer/inventory"
  defp nav_path("/manufacturer/batches" <> _), do: ~p"/manufacturer/inventory"
  defp nav_path("/manufacturer/shipments" <> _), do: ~p"/manufacturer/shipments"
  defp nav_path("/manufacturer/products" <> _), do: ~p"/manufacturer/products"
  defp nav_path(_back_path), do: ~p"/manufacturer/aggregations"

  defp batch_numbers(sscc) do
    case Enum.map(sscc.batches || [], & &1.batch_no) do
      [] -> sscc.batch || "—"
      numbers -> numbers |> Enum.uniq() |> Enum.join(", ")
    end
  end

  defp batch_count(sscc) do
    batches = sscc.batches || []
    if batches == [], do: if(sscc.batch, do: 1, else: 0), else: length(batches)
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={nav_path(@back_path)}
    >
      <.td_back_link
        id="pallet-back"
        to={@back_path}
        label={ReturnTo.label(@back_path, "Back to Aggregation")}
      />
      <.td_page_header
        title={@pallet.code}
        subtitle={"Pallet SSCC · #{number(length(@pallet.shipper_ssccs))} shippers · #{number(@total_serials)} serials"}
      >
        <:actions>
          <.td_button
            id="print-pallet-label"
            label="Print label"
            glyph="printer"
            phx-click="print_label"
          />
          <.td_button
            :if={@pallet.status == "completed"}
            id="ship-pallet"
            variant="primary"
            label="Ship this pallet"
            navigate={
              ~p"/manufacturer/shipments/new?#{[pallet_id: @pallet.id, return_to: ~p"/manufacturer/aggregations/pallets/#{@pallet.id}"]}"
            }
          />
        </:actions>
      </.td_page_header>

      <.td_route
        id="pallet-route"
        from_name={@pallet.from_company_name}
        from_gln={@pallet.from_gln}
        from_address={@pallet.from_address}
        to_name={@pallet.to_company_name}
        to_gln={@pallet.to_gln}
        to_address={@pallet.to_address}
        compact={false}
      />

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
                <th>GTIN</th>
                <th>Batch</th>
                <th class="is-num">Units</th>
                <th><span class="sr-only">Actions</span></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={sscc <- @pallet.shipper_ssccs} id={"pallet-shipper-#{sscc.id}"}>
                <td class="font-mono text-sm text-td-ink">
                  <.td_pid
                    id={"pallet-shipper-#{sscc.id}-code"}
                    label={sscc.code}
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
                        <:row label="Batches">{number(batch_count(sscc))}</:row>
                      </.td_peek>
                    </:peek>
                  </.td_pid>
                </td>
                <td>{product_label(sscc)}</td>
                <td class="td-mono">{sscc.gtin || "—"}</td>
                <td id={"pallet-shipper-#{sscc.id}-batches"} class="td-mono">
                  {batch_numbers(sscc)}
                </td>
                <td class="is-num">{number(sscc.count_of_trade_items || 0)}</td>
                <td>
                  <div class="td-key-row-actions justify-end">
                    <.td_button
                      id={"pallet-shipper-#{sscc.id}-serials"}
                      variant="secondary"
                      label="View serials"
                      navigate={~p"/manufacturer/sscc/#{sscc.id}/serials"}
                    />
                    <.td_button
                      id={"pallet-shipper-#{sscc.id}-label"}
                      variant="secondary"
                      glyph="printer"
                      label="Shipper label"
                      phx-click="open_shipper_label"
                      phx-value-id={sscc.id}
                    />
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel.modal
        :if={@label?}
        pallet={@pallet}
        on_cancel={JS.push("close_label")}
      />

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
