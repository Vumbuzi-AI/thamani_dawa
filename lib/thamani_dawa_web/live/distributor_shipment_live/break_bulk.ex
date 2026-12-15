defmodule ThamaniDawaWeb.DistributorShipmentLive.BreakBulk do
  @moduledoc """
  Break bulk on the portal: scan single packs (SGTINs) of any product, batch
  or source shipper into a new shipper on a draft. Each scan is checked
  against stock at the shipment's site; the shipper gets its SSCC on
  approval. A source shipper keeps what is left and is decommissioned once
  its last pack ships.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawaWeb.LiveAuthorization

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    shipment = Distributor.get_shipment!(socket.assigns.current_scope.organization_id, id)

    if shipment.status == "draft" and is_nil(shipment.assigned_mobile_user_id) do
      {:ok,
       socket
       |> assign(:shipment, shipment)
       |> assign(:page_title, "Break bulk")
       |> assign(:packs, [])
       |> assign(:scan_error, nil)
       |> assign(:scan_form, to_form(%{"code" => ""}, as: :scan))}
    else
      {:ok,
       socket
       |> put_flash(:error, "This shipment can no longer be packed here.")
       |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")}
    end
  end

  @impl true
  def handle_params(%{"code" => code}, _url, socket) when is_binary(code) and code != "" do
    if Map.has_key?(socket.assigns, :packs) and socket.assigns.packs == [],
      do: {:noreply, add_code(socket, code)},
      else: {:noreply, socket}
  end

  def handle_params(_params, _url, socket), do: {:noreply, socket}

  @impl true
  def handle_event("scan", %{"scan" => %{"code" => code}}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: {:noreply, add_code(socket, String.trim(code))},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("remove_pack", %{"key" => key}, socket),
    do: {:noreply, assign(socket, :packs, Enum.reject(socket.assigns.packs, &(key(&1) == key)))}

  def handle_event("clear", _params, socket), do: {:noreply, assign(socket, :packs, [])}

  def handle_event("create", _params, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_create(socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp add_code(socket, ""), do: socket

  defp add_code(socket, code) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment
    socket = assign(socket, :scan_form, to_form(%{"code" => ""}, as: :scan))

    case Distributor.break_bulk_lookup(scope, scope.organization_id, shipment.id, code) do
      {:ok, pack} ->
        if Enum.any?(socket.assigns.packs, &(key(&1) == key(pack))),
          do: assign(socket, :scan_error, "#{pack.serial} is already in this shipper."),
          else:
            socket |> assign(:packs, socket.assigns.packs ++ [pack]) |> assign(:scan_error, nil)

      {:error, reason} ->
        assign(socket, :scan_error, error_message(reason))
    end
  end

  defp do_create(%{assigns: %{packs: []}} = socket), do: {:noreply, socket}

  defp do_create(socket) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment
    packs = Enum.map(socket.assigns.packs, &%{gtin: &1.gtin, serial: &1.serial})

    case Distributor.create_break_bulk_shipper(scope, scope.organization_id, shipment.id, packs) do
      {:ok, shipper} ->
        {:noreply,
         socket
         |> put_flash(:info, "New shipper with #{number(length(shipper.items))} packs added.")
         |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}/pack")}

      {:error, {reason, serial}} when is_atom(reason) ->
        {:noreply, assign(socket, :scan_error, "#{serial}: #{error_message(reason)}")}

      {:error, reason} ->
        {:noreply, assign(socket, :scan_error, error_message(reason))}
    end
  end

  defp key(pack), do: "#{pack.gtin}-#{pack.serial}"

  defp sources(packs) do
    packs
    |> Enum.filter(& &1.source_sscc)
    |> Enum.group_by(& &1.source_sscc)
    |> Enum.map(fn {sscc, taken} ->
      in_stock = taken |> Enum.map(& &1.source_in_stock) |> Enum.max()
      left = in_stock - length(taken)
      %{sscc: sscc, taken: length(taken), left: left}
    end)
    |> Enum.sort_by(& &1.sscc)
  end

  defp groups(packs) do
    packs
    |> Enum.group_by(&{&1.product_name, &1.batch_no})
    |> Enum.map(fn {{product, batch}, list} ->
      %{product: product, batch: batch, count: length(list)}
    end)
  end

  defp label_value(values) do
    case Enum.uniq(values) do
      [] -> "—"
      [one] -> one || "—"
      _many -> "MIXED"
    end
  end

  defp error_message(:not_in_stock), do: "That pack is not in stock at this shipment's site."
  defp error_message(:already_in_shipment), do: "That pack is already in this shipment."
  defp error_message(:serial_already_shipped), do: "That pack is in another shipment."
  defp error_message(:duplicate_scan), do: "That pack is already in this shipment."
  defp error_message(:held_by_mobile), do: "A mobile user is packing this shipment."
  defp error_message({:invalid_state, _status}), do: "This shipment is no longer a draft."
  defp error_message({:invalid_scan, _reason}), do: "That code is not a pack (SGTIN) code."
  defp error_message(_reason), do: "That did not work. Try again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/shipments"
      crumb_parent="Shipments"
      crumb="Break bulk"
    >
      <div class="td-recipe td-list-page td-detail-page" id="distributor-break-bulk-page">
        <.td_back_link
          id="break-bulk-back"
          to={~p"/distributor/shipments/#{@shipment.id}/pack"}
          label={"Back to Pack #{@shipment.order_number || @shipment.reference}"}
        />
        <.td_page_header title="Break bulk" subtitle="Scan single packs into a new shipper." />

        <div class="td-pad grid items-start gap-4 lg:grid-cols-[minmax(0,1fr)_320px]">
          <div class="td-stack">
            <section class="td-card" id="break-bulk-scan">
              <.td_card_header title="Scan packs" subtitle="Any product, batch or source shipper." />
              <div class="td-pad">
                <.form for={@scan_form} id="break-bulk-scan-form" phx-submit="scan" class="td-stack">
                  <.td_input
                    field={@scan_form[:code]}
                    id="break-bulk-code"
                    label="Pack code (SGTIN)"
                    placeholder="Scan the 2D code on a pack"
                    autocomplete="off"
                    autofocus
                  />
                  <p :if={@scan_error} id="break-bulk-error" class="td-field-error">{@scan_error}</p>
                  <div><.td_button id="break-bulk-add" type="submit" label="Add pack" /></div>
                </.form>
              </div>
            </section>

            <section class="td-card" id="break-bulk-sources">
              <.td_card_header
                title="Source shippers"
                subtitle="What stays behind in each opened shipper."
              />
              <div class="overflow-x-auto">
                <table class="td-rows">
                  <thead>
                    <tr>
                      <th>Shipper SSCC</th>
                      <th class="is-num">Taken</th>
                      <th class="is-num">Left</th>
                      <th>After approval</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :if={sources(@packs) == []}>
                      <td colspan="4" class="td-note">Shippers you take packs from appear here.</td>
                    </tr>
                    <tr :for={source <- sources(@packs)} id={"break-bulk-source-#{source.sscc}"}>
                      <td class="td-mono">{source.sscc}</td>
                      <td class="is-num">{source.taken}</td>
                      <td class="is-num">{number(source.left)}</td>
                      <td>
                        <.td_badge
                          tone={if source.left > 0, do: "info", else: "neutral"}
                          label={if source.left > 0, do: "Opened", else: "Empty, decommissioned"}
                        />
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </section>
          </div>

          <section class="td-card lg:sticky lg:top-4" id="break-bulk-new-shipper">
            <.td_card_header
              title="New shipper"
              subtitle={"#{number(length(@packs))} packs · content #{label_value(Enum.map(@packs, & &1.product_name))} · batch #{label_value(Enum.map(@packs, & &1.batch_no))}"}
            />
            <div class="td-pad td-stack">
              <p :if={@packs == []} class="td-note">Scanned packs appear here.</p>
              <div :if={@packs != []} class="flex flex-wrap gap-2" id="break-bulk-packs">
                <span
                  :for={pack <- @packs}
                  id={"break-bulk-pack-#{key(pack)}"}
                  class="td-badge inline-flex items-center gap-1"
                >
                  <span class="td-mono">{pack.serial}</span>
                  <button
                    type="button"
                    phx-click="remove_pack"
                    phx-value-key={key(pack)}
                    aria-label={"Remove #{pack.serial}"}
                  >
                    ×
                  </button>
                </span>
              </div>
              <table :if={@packs != []} class="td-rows">
                <thead>
                  <tr>
                    <th>Product</th>
                    <th>Batch</th>
                    <th class="is-num">Packs</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={group <- groups(@packs)}>
                    <td>{group.product || "—"}</td>
                    <td class="td-mono">{group.batch}</td>
                    <td class="is-num">{number(group.count)}</td>
                  </tr>
                </tbody>
              </table>
              <div class="flex flex-wrap items-center gap-2">
                <.td_button
                  id="break-bulk-clear"
                  label="Clear"
                  phx-click="clear"
                  disabled={@packs == []}
                />
                <span class="flex-1"></span>
                <.td_button
                  id="break-bulk-create"
                  variant="primary"
                  label="Create shipper"
                  phx-click="create"
                  phx-disable-with="Creating…"
                  disabled={@packs == []}
                />
              </div>
              <p class="td-note">The SSCC is issued when the shipment is approved.</p>
            </div>
          </section>
        </div>
      </div>
    </Layouts.distributor_shell>
    """
  end
end
