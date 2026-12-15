defmodule ThamaniDawaWeb.ManufacturerBatchLive.Pack do
  @moduledoc """
  Checks the packing of a batch whose shippers were registered with their
  serials at generation time. Each shipper is confirmed by scanning its SSCC
  and every serial it holds; scans are compared against the registered links.
  """
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing

  def mount(%{"id" => id}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    batch = Manufacturing.get_batch!(organization_id, id)
    product = Manufacturing.get_product!(organization_id, batch.manufacturer_product_id)
    batch_path = ~p"/manufacturer/batches/#{batch.id}"

    if batch.shipper_labels_requested do
      {:ok,
       socket
       |> assign(:page_title, "Check packing · #{batch.batch_no}")
       |> assign(:organization_id, organization_id)
       |> assign(:batch, batch)
       |> assign(:product, product)
       |> assign(:batch_path, batch_path)
       |> assign(:current_id, nil)
       |> assign(:scanned, %{})
       |> assign(:feedback, nil)
       |> load_shippers()}
    else
      {:ok,
       socket
       |> put_flash(:error, "This batch is packed with the aggregation flow.")
       |> push_navigate(to: batch_path)}
    end
  end

  def handle_event("scan", %{"scan" => %{"code" => raw}}, socket) do
    socket =
      case String.trim(raw) do
        "" -> socket
        code -> socket |> handle_scan(code) |> push_event("pack:scanned", %{})
      end

    {:noreply, socket}
  end

  def handle_event("select", %{"id" => id}, socket) do
    case find_shipper(socket, id) do
      nil -> {:noreply, socket}
      shipper -> {:noreply, open_shipper(socket, shipper)}
    end
  end

  def handle_event("reset_shipper", _params, %{assigns: %{current_id: id}} = socket)
      when not is_nil(id) do
    {:noreply,
     socket
     |> assign(:scanned, Map.put(socket.assigns.scanned, id, MapSet.new()))
     |> assign(:feedback, nil)}
  end

  def handle_event("reset_shipper", _params, socket), do: {:noreply, socket}

  defp handle_scan(socket, code) do
    case shipper_for_scan(socket, code) do
      {:ok, shipper} -> open_shipper(socket, shipper)
      :none -> scan_serials(socket, code)
    end
  end

  defp shipper_for_scan(socket, code) do
    with {:ok, sscc} <- Manufacturing.parse_sscc(code),
         %{} = shipper <- Enum.find(socket.assigns.shippers, &(&1.code == sscc)) do
      {:ok, shipper}
    else
      _ -> :none
    end
  end

  defp open_shipper(socket, %{packed_at: packed_at} = shipper) when not is_nil(packed_at) do
    socket
    |> assign(:current_id, shipper.id)
    |> feedback(:ok, shipper.code, "Already checked")
  end

  defp open_shipper(socket, shipper) do
    socket
    |> assign(:current_id, shipper.id)
    |> assign(:scanned, Map.put_new(socket.assigns.scanned, shipper.id, MapSet.new()))
    |> feedback(
      :ok,
      shipper.code,
      "Scan the #{count_label(length(shipper.serials))} in this shipper"
    )
  end

  defp scan_serials(socket, code) do
    case Manufacturing.parse_declaration_scan(code,
           gtin: socket.assigns.product.gtin,
           batch_no: socket.assigns.batch.batch_no
         ) do
      {:ok, serials} -> Enum.reduce(serials, socket, &scan_serial(&2, &1))
      {:error, reason} -> feedback(socket, :error, code, unreadable_message(reason))
    end
  end

  defp scan_serial(%{assigns: %{current_id: nil}} = socket, serial),
    do: feedback(socket, :error, serial, "Scan a shipper label first")

  defp scan_serial(socket, serial) do
    current = current_shipper(socket)
    owner = Map.get(socket.assigns.owners, serial)
    scanned = Map.get(socket.assigns.scanned, current.id, MapSet.new())

    cond do
      not is_nil(current.packed_at) ->
        feedback(socket, :error, current.code, "This shipper is already checked")

      is_nil(owner) ->
        feedback(socket, :error, serial, "Not a serial registered to this batch's shippers")

      owner.id != current.id ->
        feedback(socket, :error, serial, "Belongs in shipper #{owner.code}, not this one")

      MapSet.member?(scanned, serial) ->
        feedback(socket, :error, serial, "Already scanned")

      true ->
        scanned = MapSet.put(scanned, serial)

        socket
        |> assign(:scanned, Map.put(socket.assigns.scanned, current.id, scanned))
        |> feedback(:ok, serial, "In the right shipper")
        |> maybe_mark_packed(current, scanned)
    end
  end

  defp maybe_mark_packed(socket, shipper, scanned) do
    if MapSet.size(scanned) == length(shipper.serials),
      do: mark_packed(socket, shipper, scanned),
      else: socket
  end

  defp mark_packed(socket, shipper, scanned) do
    %{current_scope: scope, organization_id: org_id, batch: batch} = socket.assigns

    case Manufacturing.mark_shipper_packed(
           scope,
           org_id,
           batch.id,
           shipper.id,
           MapSet.to_list(scanned)
         ) do
      {:ok, %{packing_confirmed?: true}} ->
        socket
        |> put_flash(
          :info,
          "Every shipper is checked. Packing is confirmed for #{batch.batch_no}."
        )
        |> push_navigate(to: socket.assigns.batch_path)

      {:ok, _result} ->
        socket
        |> load_shippers()
        |> assign(:current_id, nil)
        |> feedback(:ok, shipper.code, "Shipper checked. Scan the next shipper label.")

      {:error, reason} ->
        socket
        |> load_shippers()
        |> feedback(:error, shipper.code, mark_error(reason))
    end
  end

  defp load_shippers(socket) do
    shippers =
      Manufacturing.list_packing_shippers(socket.assigns.organization_id, socket.assigns.batch)

    owners =
      for shipper <- shippers, serial <- shipper.serials, into: %{}, do: {serial.serial, shipper}

    socket
    |> assign(:shippers, shippers)
    |> assign(:owners, owners)
    |> assign(:packed_count, Enum.count(shippers, &(not is_nil(&1.packed_at))))
  end

  defp find_shipper(socket, id),
    do: Enum.find(socket.assigns.shippers, &(to_string(&1.id) == to_string(id)))

  defp current_shipper(%{assigns: %{current_id: nil}}), do: nil

  defp current_shipper(socket),
    do: Enum.find(socket.assigns.shippers, &(&1.id == socket.assigns.current_id))

  defp feedback(socket, status, code, message),
    do: assign(socket, :feedback, %{status: status, code: code, message: message})

  defp unreadable_message({:mismatch, :gtin}), do: "This label is for a different product"
  defp unreadable_message({:mismatch, :batch}), do: "This label is for a different batch"
  defp unreadable_message(_reason), do: "Could not read that scan"

  defp mark_error(:serials_mismatch),
    do: "The scanned serials no longer match this shipper. Scan it again."

  defp mark_error(:already_packed), do: "This shipper was already checked."
  defp mark_error(:already_completed), do: "This batch is already complete."
  defp mark_error(_reason), do: "The shipper could not be saved. Try again."

  defp count_label(1), do: "1 serial"
  defp count_label(n), do: "#{n} serials"

  defp shipper_state(shipper, scanned, current_id) do
    cond do
      not is_nil(shipper.packed_at) -> :packed
      shipper.id == current_id -> :open
      MapSet.size(Map.get(scanned, shipper.id, MapSet.new())) > 0 -> :partial
      true -> :pending
    end
  end

  defp state_badge(:packed), do: %{tone: "success", label: "Checked"}
  defp state_badge(:open), do: %{tone: "info", label: "Scanning"}
  defp state_badge(:partial), do: %{tone: "warning", label: "Started"}
  defp state_badge(:pending), do: %{tone: "neutral", label: "Not checked"}

  def render(assigns) do
    assigns =
      assigns
      |> assign(:current, current_shipper(%{assigns: assigns}))
      |> assign(
        :percent,
        if(assigns.shippers == [],
          do: 0,
          else: round(assigns.packed_count * 100 / length(assigns.shippers))
        )
      )

    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/batches/#{@batch.id}/pack"}
      crumb="Check packing"
      crumb_parent="Inventory"
    >
      <.td_back_link id="pack-back" to={@batch_path} label="Back to batch" />
      <.td_page_header
        title={"Check packing · #{@batch.batch_no}"}
        subtitle={"#{@product.name} · GTIN #{@product.gtin}"}
      >
        <:status>
          <span id="pack-progress-badge">
            <.td_badge
              tone={if(@packed_count == length(@shippers), do: "success", else: "warning")}
              label={"#{number(@packed_count)} of #{number(length(@shippers))} checked"}
            />
          </span>
        </:status>
      </.td_page_header>

      <div class="td-pad flex flex-col gap-4">
        <p :if={@batch.packing_confirmed_at} id="pack-confirmed" class="td-ban is-success">
          <span>Packing is confirmed for this batch.</span>
        </p>

        <section id="pack-scan-card" class="td-card">
          <.td_card_header
            title="Scan"
            subtitle="Scan a shipper label, then every serial you put in it. Each shipper is saved once all its serials are scanned."
          />
          <div class="border-t border-td-hairline px-4 py-3">
            <form id="pack-scan-form" phx-submit="scan" phx-hook=".PackScan" autocomplete="off">
              <label for="pack-scan-input" class="sr-only">Scan a shipper SSCC or serial</label>
              <div class="flex items-center gap-2">
                <input
                  id="pack-scan-input"
                  type="text"
                  name="scan[code]"
                  class="h-10 w-full rounded-lg border border-td-border bg-transparent px-3 text-sm text-td-ink outline-none transition-colors focus:border-td-accent"
                  placeholder={
                    if(@current,
                      do: "Scan a serial for #{@current.code}",
                      else: "Scan a shipper label to start"
                    )
                  }
                  autofocus
                />
                <.td_button type="submit" id="pack-scan-submit" size="lg" label="Enter" />
              </div>
            </form>
            <script :type={Phoenix.LiveView.ColocatedHook} name=".PackScan">
              export default {
                mounted() {
                  const input = this.el.querySelector("input")
                  this.handleEvent("pack:scanned", () => {
                    input.value = ""
                    input.focus()
                  })
                }
              }
            </script>
            <div id="pack-scan-feedback" role="status" aria-live="polite">
              <p
                :if={@feedback}
                id={"pack-feedback-#{@feedback.status}"}
                class={[
                  "td-ban mt-2",
                  if(@feedback.status == :ok, do: "is-success", else: "is-danger")
                ]}
              >
                <span><span class="font-mono">{@feedback.code}</span> · {@feedback.message}</span>
              </p>
            </div>
          </div>
        </section>

        <div
          id="pack-progress"
          class="td-batch-progress"
          role="progressbar"
          aria-valuemin="0"
          aria-valuemax="100"
          aria-valuenow={@percent}
          aria-label="Shippers checked"
        >
          <div class="td-batch-progress-track">
            <div class="td-batch-progress-fill" style={"width: #{@percent}%"}></div>
          </div>
        </div>

        <section id="pack-shippers" class="grid gap-3 sm:grid-cols-2">
          <.td_empty
            :if={@shippers == []}
            id="pack-shippers-empty"
            icon="package"
            title="No registered shippers"
            hint="This batch has no shippers generated with its serials."
          />
          <article
            :for={shipper <- @shippers}
            id={"pack-shipper-#{shipper.id}"}
            class={[
              "td-card transition-colors",
              shipper.id == @current_id && "ring-1 ring-td-accent"
            ]}
          >
            <% state = shipper_state(shipper, @scanned, @current_id) %>
            <% got = Map.get(@scanned, shipper.id, MapSet.new()) %>
            <button
              type="button"
              id={"pack-shipper-select-#{shipper.id}"}
              phx-click="select"
              phx-value-id={shipper.id}
              class="flex w-full items-center justify-between gap-3 px-4 py-3 text-left transition-colors hover:bg-td-control"
            >
              <span class="flex flex-col">
                <span class="font-mono text-sm">{shipper.code}</span>
                <span class="td-note">
                  {if(state == :packed,
                    do: count_label(length(shipper.serials)),
                    else: "#{number(MapSet.size(got))} of #{number(length(shipper.serials))} scanned"
                  )}
                </span>
              </span>
              <span id={"pack-shipper-state-#{shipper.id}"}>
                <.td_badge tone={state_badge(state).tone} label={state_badge(state).label} />
              </span>
            </button>
            <ul
              :if={state in [:open, :partial]}
              id={"pack-shipper-serials-#{shipper.id}"}
              class="flex flex-wrap gap-1.5 border-t border-td-hairline px-4 py-3"
            >
              <li
                :for={serial <- shipper.serials}
                id={"pack-serial-#{serial.id}"}
                class={[
                  "rounded-md px-2 py-0.5 font-mono text-xs transition-colors",
                  if(MapSet.member?(got, serial.serial),
                    do: "bg-td-accent/20 text-td-ink",
                    else: "bg-td-control text-td-ink-3"
                  )
                ]}
              >
                {serial.serial}
              </li>
            </ul>
            <div
              :if={state == :open and MapSet.size(got) > 0}
              class="border-t border-td-hairline px-4 py-2"
            >
              <.td_button
                id={"pack-shipper-reset-#{shipper.id}"}
                variant="secondary"
                label="Restart this shipper"
                phx-click="reset_shipper"
              />
            </div>
          </article>
        </section>
      </div>
    </Layouts.manufacturer_shell>
    """
  end
end
