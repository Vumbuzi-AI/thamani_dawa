defmodule ThamaniDawaWeb.DistributorShipmentLive.Pack do
  @moduledoc """
  Packing a draft shipment on the portal. Scanning a received pallet or
  shipper asks how it ships: with the same contents, onto a new pallet, or
  broken into single packs. Every unit gets a new SSCC on approval.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawaWeb.LiveAuthorization

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    if connected?(socket), do: Distributor.subscribe(socket.assigns.current_scope.organization_id)

    {:ok,
     socket
     |> assign(:scan_form, to_form(%{"code" => ""}, as: :scan))
     |> assign(:choice, nil)
     |> assign(:pack_as, "as_received")
     |> assign(:scan_error, nil)
     |> load(id)}
  end

  @impl true
  def handle_params(_params, _url, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:distributor_shipment, _event, id}, socket)
      when id == socket.assigns.shipment.id,
      do: {:noreply, load(socket, id)}

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("scan", %{"scan" => %{"code" => code}}, socket) do
    if LiveAuthorization.can?(socket, :dist_shipment_prepare),
      do: do_scan(socket, String.trim(code)),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("pick", %{"pack_as" => pack_as}, socket)
      when pack_as in ["as_received", "new_pallet", "break_bulk"],
      do: {:noreply, assign(socket, :pack_as, pack_as)}

  def handle_event("close_choice", _params, socket),
    do: {:noreply, assign(socket, :choice, nil)}

  def handle_event("confirm_choice", _params, socket) do
    if LiveAuthorization.can?(socket, :dist_shipment_prepare),
      do: do_confirm(socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("remove", %{"id" => shipper_id}, socket) do
    if LiveAuthorization.can?(socket, :dist_shipment_prepare),
      do: do_remove(socket, shipper_id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("submit", _params, socket) do
    if LiveAuthorization.can?(socket, :dist_shipment_prepare),
      do: do_submit(socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp do_scan(socket, ""), do: {:noreply, socket}

  defp do_scan(socket, code) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case GS1Decoder.extract_sscc(code) do
      {:ok, sscc} ->
        case Distributor.packable_unit(scope.organization_id, shipment.id, sscc) do
          {:ok, unit} ->
            {:noreply,
             socket
             |> assign(:choice, unit)
             |> assign(:pack_as, "as_received")
             |> assign(:scan_error, nil)
             |> assign(:scan_form, to_form(%{"code" => ""}, as: :scan))}

          {:error, reason} ->
            {:noreply, assign(socket, :scan_error, error_message(reason))}
        end

      _not_sscc ->
        {:noreply,
         push_navigate(socket,
           to: ~p"/distributor/shipments/#{shipment.id}/break-bulk?#{%{code: code}}"
         )}
    end
  end

  defp do_confirm(%{assigns: %{choice: nil}} = socket), do: {:noreply, socket}

  defp do_confirm(%{assigns: %{pack_as: "break_bulk"}} = socket) do
    {:noreply,
     push_navigate(socket,
       to: ~p"/distributor/shipments/#{socket.assigns.shipment.id}/break-bulk"
     )}
  end

  defp do_confirm(socket) do
    scope = socket.assigns.current_scope
    %{shipment: shipment, choice: choice, pack_as: pack_as} = socket.assigns

    case Distributor.pack_unit(scope, scope.organization_id, shipment.id, choice.sscc, pack_as) do
      {:ok, _shipper} ->
        {:noreply,
         socket
         |> assign(:choice, nil)
         |> load(shipment.id)
         |> put_flash(:info, "#{kind_label(choice.kind)} #{choice.sscc} added.")}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:choice, nil)
         |> assign(:scan_error, error_message(reason))
         |> load(shipment.id)}
    end
  end

  defp do_remove(socket, shipper_id) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.remove_packed_unit(scope, scope.organization_id, shipment.id, shipper_id) do
      {:ok, _} -> {:noreply, load(socket, shipment.id)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp do_submit(socket) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.submit_packed_shipment(scope, scope.organization_id, scope.user, shipment.id) do
      {:ok, _shipment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Submitted for approval.")
         |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")}

      {:error, {:invalid, problems}} ->
        {:noreply,
         put_flash(socket, :error, "Fix the shipment first: #{problem_text(problems)}.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp load(socket, id) do
    shipment = Distributor.get_shipment!(socket.assigns.current_scope.organization_id, id)

    if shipment.status == "draft" and is_nil(shipment.assigned_mobile_user_id) do
      top = Enum.filter(shipment.shippers, &is_nil(&1.parent_shipper_id))

      socket
      |> assign(:shipment, shipment)
      |> assign(:page_title, "Pack #{shipment.reference}")
      |> assign(:top_units, top)
      |> assign(:unit_count, shipment.shippers |> Enum.map(&length(&1.items)) |> Enum.sum())
      |> assign(:sscc_count, length(shipment.shippers))
    else
      socket
      |> assign(:shipment, shipment)
      |> put_flash(:error, "This shipment can no longer be packed here.")
      |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")
    end
  end

  defp children(shipment, pallet),
    do: Enum.filter(shipment.shippers, &(&1.parent_shipper_id == pallet.id))

  defp unit_total(shipment, %{kind: "new_pallet"} = pallet),
    do: shipment |> children(pallet) |> Enum.map(&length(&1.items)) |> Enum.sum()

  defp unit_total(_shipment, shipper), do: length(shipper.items)

  defp packed_as("existing_shipper"), do: "Shipper, as received"
  defp packed_as("existing_pallet"), do: "Pallet, as received"
  defp packed_as("new_pallet"), do: "New pallet"
  defp packed_as(_kind), do: "New shipper (break bulk)"

  defp kind_label(:pallet), do: "Pallet"
  defp kind_label(_kind), do: "Shipper"

  defp contents_line(shipper) do
    shipper.items
    |> Enum.map(& &1.product_name)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> case do
      [] -> "—"
      [one] -> one
      many -> "Mixed · #{length(many)} products"
    end
  end

  defp problem_text(problems) when is_list(problems),
    do: problems |> Enum.map(&inspect/1) |> Enum.join(", ")

  defp problem_text(problem), do: inspect(problem)

  defp error_message(:unit_not_found), do: "That SSCC is not in stock at this shipment's site."
  defp error_message(:unit_opened), do: "That unit has been opened. Break bulk to ship its packs."
  defp error_message(:unit_shipped), do: "That unit has already shipped."
  defp error_message(:unit_empty), do: "That unit has nothing left in it."
  defp error_message(:already_in_shipment), do: "That unit is already in this shipment."
  defp error_message(:duplicate_scan), do: "Some of its packs are already in this shipment."
  defp error_message(:serial_already_shipped), do: "Some of its packs are in another shipment."
  defp error_message(:pallet_has_no_shippers), do: "This pallet has no shippers to move."
  defp error_message(:held_by_mobile), do: "A mobile user is packing this shipment."
  defp error_message({:invalid_state, _status}), do: "This shipment is no longer a draft."
  defp error_message(_reason), do: "That did not work. Try again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/shipments"
      crumb_parent="Shipments"
      crumb={"Pack #{@shipment.reference}"}
    >
      <div class="td-recipe td-list-page td-detail-page" id="distributor-pack-page">
        <.td_back_link
          id="pack-back"
          to={~p"/distributor/shipments/#{@shipment.id}"}
          label="Back to shipment"
        />
        <.td_page_header
          title={"Pack #{@shipment.reference}"}
          subtitle={"To #{@shipment.destination_company || @shipment.destination_gln || "—"} · from #{@shipment.origin_company || "—"}"}
        >
          <:actions>
            <.td_button
              id="submit-packed-shipment"
              variant="primary"
              label="Submit for approval"
              phx-click="submit"
              disabled={@top_units == []}
            />
          </:actions>
        </.td_page_header>

        <div class="td-pad td-stack">
          <section class="td-card" id="pack-scan">
            <.td_card_header
              title="Scan"
              subtitle="Scan a pallet or shipper SSCC, or a single pack to break bulk."
            />
            <div class="td-pad">
              <.form for={@scan_form} id="pack-scan-form" phx-submit="scan" class="td-stack">
                <.td_input
                  field={@scan_form[:code]}
                  id="pack-scan-code"
                  label="SSCC or pack code"
                  placeholder="Scan or type"
                  autocomplete="off"
                  autofocus
                />
                <p :if={@scan_error} id="pack-scan-error" class="td-field-error">{@scan_error}</p>
                <div class="flex flex-wrap gap-2">
                  <.td_button id="pack-scan-submit" type="submit" label="Look up" />
                  <.td_button
                    id="pack-open-break-bulk"
                    label="Break bulk"
                    navigate={~p"/distributor/shipments/#{@shipment.id}/break-bulk"}
                  />
                </div>
              </.form>
            </div>
          </section>

          <section class="td-card" id="pack-contents">
            <.td_card_header
              title="In this shipment"
              subtitle={"#{@unit_count} packs · #{@sscc_count} new SSCCs on approval"}
            />
            <div class="overflow-x-auto">
              <table class="td-rows is-tight" id="pack-units">
                <thead>
                  <tr>
                    <th>Packed as</th>
                    <th>Contents</th>
                    <th class="td-num">Packs</th>
                    <th>SSCC</th>
                    <th></th>
                  </tr>
                </thead>
                <tbody>
                  <tr :if={@top_units == []}>
                    <td colspan="5" class="td-note">Nothing packed yet. Scan a unit above.</td>
                  </tr>
                  <%= for unit <- @top_units do %>
                    <tr id={"packed-unit-#{unit.id}"}>
                      <td>{packed_as(unit.kind)}</td>
                      <td>
                        {if unit.kind == "new_pallet",
                          do: "#{length(children(@shipment, unit))} shippers",
                          else: unit.name}
                        <span :if={unit.kind != "new_pallet"} class="td-note">
                          · {contents_line(unit)}
                        </span>
                      </td>
                      <td class="td-num">{unit_total(@shipment, unit)}</td>
                      <td class="td-note">Issued on approval</td>
                      <td class="text-right">
                        <.td_button
                          id={"remove-packed-unit-#{unit.id}"}
                          label="Remove"
                          phx-click="remove"
                          phx-value-id={unit.id}
                        />
                      </td>
                    </tr>
                    <tr
                      :for={child <- children(@shipment, unit)}
                      :if={unit.kind == "new_pallet"}
                      id={"packed-unit-#{child.id}"}
                    >
                      <td class="pl-8">↳ {packed_as(child.kind)}</td>
                      <td>{child.name} <span class="td-note">· {contents_line(child)}</span></td>
                      <td class="td-num">{length(child.items)}</td>
                      <td class="td-note">Issued on approval</td>
                      <td class="text-right">
                        <.td_button
                          id={"remove-packed-unit-#{child.id}"}
                          label="Remove"
                          phx-click="remove"
                          phx-value-id={child.id}
                        />
                      </td>
                    </tr>
                  <% end %>
                </tbody>
              </table>
            </div>
          </section>
        </div>
      </div>

      <.td_modal
        :if={@choice}
        id="pack-choice-modal"
        show
        title={"How should this #{String.downcase(kind_label(@choice.kind))} ship?"}
        subtitle={"#{@choice.sscc} · #{@choice.units} packs#{if @choice.kind == :pallet, do: " · #{@choice.shippers} shippers"}"}
        on_cancel={JS.push("close_choice")}
      >
        <:body>
          <div class="td-stack" id="pack-choice-options">
            <.td_option_card
              id="pack-as-received"
              title="Ship as received"
              body="Same contents, new SSCC and label. The original SSCC is retired."
              selected={@pack_as == "as_received"}
              phx-click="pick"
              phx-value-pack_as="as_received"
            />
            <.td_option_card
              id="pack-new-pallet"
              title="Put on a new pallet"
              body={
                if @choice.kind == :pallet,
                  do: "Its shippers move onto this shipment's new pallet. Each gets a new SSCC.",
                  else: "Goes onto this shipment's new pallet with other shippers."
              }
              selected={@pack_as == "new_pallet"}
              phx-click="pick"
              phx-value-pack_as="new_pallet"
            />
            <.td_option_card
              id="pack-break-bulk"
              title="Break bulk"
              body="Open it and scan single packs into a new shipper."
              selected={@pack_as == "break_bulk"}
              phx-click="pick"
              phx-value-pack_as="break_bulk"
            />
            <div class="td-ban is-info">
              <.td_icon name="info" />
              <span>Every option uses new SSCCs from your GS1 Kenya balance on approval.</span>
            </div>
          </div>
        </:body>
        <:footer>
          <.td_button label="Cancel" phx-click="close_choice" />
          <.td_button
            id="confirm-pack-choice"
            variant="primary"
            label={if @pack_as == "break_bulk", do: "Open break bulk", else: "Add to shipment"}
            phx-click="confirm_choice"
          />
        </:footer>
      </.td_modal>
    </Layouts.distributor_shell>
    """
  end
end
