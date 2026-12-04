defmodule ThamaniDawaWeb.ManufacturerShipmentLive.Show do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawaWeb.DestinationAddress
  alias ThamaniDawaWeb.GlnSearchField
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel
  alias ThamaniDawaWeb.ManufacturerSsccLive.Label
  alias ThamaniDawaWeb.SerialLabelComponents

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> load(id)
     |> maybe_subscribe()
     |> assign(:confirming?, false)
     |> assign(:change_destination, nil)
     |> assign(:expanded_ssccs, MapSet.new())
     |> assign(:doc, nil)}
  end

  @impl true
  def handle_params(_params, _url, socket), do: {:noreply, socket}

  defp maybe_subscribe(socket) do
    if connected?(socket),
      do: Manufacturing.subscribe(socket.assigns.current_scope.organization_id)

    socket
  end

  @impl true
  def handle_info({:manufacturer_shipment, :dispatched, id}, socket)
      when id == socket.assigns.shipment.id do
    {:noreply, load(socket, id)}
  end

  def handle_info({:gln_selected, "change-destination-gln", party}, socket) do
    case socket.assigns.change_destination do
      nil ->
        {:noreply, socket}

      change ->
        gln = party && (Map.get(party, :gln) || Map.get(party, :owning_party_gln))
        params = Map.put(change.form.params, "destination_gln", gln)

        {:noreply,
         assign(socket, :change_destination, %{
           change
           | party: party,
             form: to_form(params, as: :destination)
         })}
    end
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("open_dispatch", params, socket) when is_map(params) do
    if LiveAuthorization.can?(socket, :mfg_shipment_dispatch),
      do: {:noreply, assign(socket, :confirming?, true)},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("cancel_dispatch", params, socket) when is_map(params) do
    if LiveAuthorization.can?(socket, :mfg_shipment_dispatch),
      do: {:noreply, assign(socket, :confirming?, false)},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("toggle_sscc", %{"id" => id}, socket) do
    if LiveAuthorization.can?(socket, :mfg_view),
      do: {:noreply, toggle_assign(socket, :expanded_ssccs, id)},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("toggle_sscc", _params, socket), do: {:noreply, socket}

  def handle_event("dispatch", params, socket) when is_map(params) do
    if LiveAuthorization.can?(socket, :mfg_shipment_dispatch),
      do: do_dispatch(socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("retry_epcis", params, socket) when is_map(params) do
    if LiveAuthorization.can?(socket, :integrations_retry),
      do: do_retry_epcis(socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("open_doc", %{"mode" => mode}, socket)
      when mode in ["packing_list", "delivery_note"] do
    if LiveAuthorization.can?(socket, :mfg_view),
      do: {:noreply, assign(socket, :doc, String.to_existing_atom(mode))},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("open_doc", _params, socket), do: {:noreply, socket}

  def handle_event("close_doc", _params, socket), do: {:noreply, assign(socket, :doc, nil)}

  def handle_event("confirm_print", params, socket) when is_map(params) do
    if LiveAuthorization.can?(socket, :mfg_view),
      do:
        {:noreply,
         socket
         |> push_event("td:print", %{url: nil})},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("open_change_destination", _params, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare) and
         changeable_destination?(socket.assigns.shipment) do
      {:noreply,
       assign(socket, :change_destination, %{
         address_mode?: false,
         party: nil,
         candidates:
           socket.assigns.current_scope.organization_id
           |> Manufacturing.dispatch_destination_candidates()
           |> Enum.map(&%{gln: &1.gln, company: &1.company, address: &1.address}),
         form: to_form(%{"reason" => ""}, as: :destination)
       })}
    else
      {:noreply, socket}
    end
  end

  def handle_event("close_change_destination", _params, socket),
    do: {:noreply, assign(socket, :change_destination, nil)}

  def handle_event("toggle_change_destination_address", _params, socket) do
    case socket.assigns.change_destination do
      nil ->
        {:noreply, socket}

      change ->
        address_mode? = not change.address_mode?
        reason = Map.get(change.form.params, "reason", "")

        params =
          if address_mode?,
            do: %{"reason" => reason, "destination_country" => "KE"},
            else: %{"reason" => reason}

        {:noreply,
         assign(socket, :change_destination, %{
           change
           | address_mode?: address_mode?,
             party: nil,
             form: to_form(params, as: :destination)
         })}
    end
  end

  def handle_event("validate_change_destination", %{"destination" => params}, socket) do
    case socket.assigns.change_destination do
      nil ->
        {:noreply, socket}

      change ->
        params = Map.merge(change.form.params, params)

        {:noreply,
         assign(socket, :change_destination, %{change | form: to_form(params, as: :destination)})}
    end
  end

  def handle_event("save_change_destination", %{"destination" => params}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do: do_change_destination(socket, params),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("validate_change_destination", _params, socket), do: {:noreply, socket}
  def handle_event("save_change_destination", _params, socket), do: {:noreply, socket}
  def handle_event("open_dispatch", _params, socket), do: {:noreply, socket}
  def handle_event("cancel_dispatch", _params, socket), do: {:noreply, socket}
  def handle_event("dispatch", _params, socket), do: {:noreply, socket}
  def handle_event("retry_epcis", _params, socket), do: {:noreply, socket}
  def handle_event("confirm_print", _params, socket), do: {:noreply, socket}

  defp do_dispatch(socket) do
    scope = socket.assigns.current_scope

    case Manufacturing.approve_shipment(
           scope,
           scope.organization_id,
           scope.user,
           socket.assigns.shipment.id
         ) do
      {:ok, shipment} ->
        {:noreply,
         socket
         |> assign_shipment(shipment)
         |> assign(:confirming?, false)
         |> put_flash(:info, "Shipment dispatched.")}

      {:error, {:invalid_state, "approved"}} ->
        {:noreply, put_flash(socket, :info, "This shipment has already been dispatched.")}

      {:error, :destination_changed} ->
        {:noreply,
         socket
         |> assign(:confirming?, false)
         |> put_flash(:error, "Review the destination before dispatching.")}

      {:error, :shipper_expired} ->
        {:noreply,
         socket
         |> assign(:confirming?, false)
         |> put_flash(:error, "This shipment has expired stock and cannot be dispatched.")}

      {:error, _reason} ->
        {:noreply,
         put_flash(
           assign(socket, confirming?: false),
           :error,
           "Shipment could not be dispatched."
         )}
    end
  end

  defp do_change_destination(socket, params) do
    scope = socket.assigns.current_scope
    change = socket.assigns.change_destination
    params = Map.merge(change.form.params, params)

    params =
      if change.address_mode?,
        do: Map.put(params, "destination_gln", nil),
        else: Map.take(params, ["destination_gln", "reason"])

    case Manufacturing.change_shipment_destination(
           scope,
           scope.organization_id,
           scope.user,
           socket.assigns.shipment.id,
           params
         ) do
      {:ok, shipment} ->
        {:noreply,
         socket
         |> assign(:change_destination, nil)
         |> assign_shipment(shipment)
         |> put_flash(:info, "Destination changed. Reprint the labels before dispatch.")}

      {:error, :reason_required} ->
        {:noreply, put_change_error(socket, params, "Enter a reason for the change.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, put_change_error(socket, params, changeset_message(changeset))}

      {:error, {:invalid_state, _status}} ->
        {:noreply,
         socket
         |> assign(:change_destination, nil)
         |> load(socket.assigns.shipment.id)
         |> put_flash(
           :error,
           "This shipment has been dispatched; its destination can no longer change."
         )}

      {:error, _reason} ->
        {:noreply, put_change_error(socket, params, "The destination could not be changed.")}
    end
  end

  defp put_change_error(socket, params, message) do
    change = socket.assigns.change_destination

    assign(socket, :change_destination, %{
      change
      | form: to_form(params, as: :destination, errors: [base: {message, []}])
    })
  end

  defp changeset_message(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, _opts} -> msg end)
    |> Enum.map_join("; ", fn {field, msgs} ->
      "#{Phoenix.Naming.humanize(field)} #{Enum.join(msgs, ", ")}"
    end)
  end

  defp changeable_destination?(shipment),
    do: shipment.status in ["draft", "submitted"] and is_nil(shipment.partner_shipment_id)

  defp do_retry_epcis(socket) do
    case socket.assigns.reporting_event do
      %{status: status} = event when status in ["rejected", "dead"] ->
        Outbox.resubmit(event)

        {:noreply,
         socket
         |> load(socket.assigns.shipment.id)
         |> put_flash(:info, "Shipping event requeued for TNT.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Only a failed shipping event can be retried.")}
    end
  end

  defp load(socket, id) do
    shipment = Manufacturing.get_shipment!(socket.assigns.current_scope.organization_id, id)

    socket
    |> assign_shipment(shipment)
    |> assign(:page_title, shipment.reference)
  end

  defp assign_shipment(socket, shipment) do
    reporting_event =
      Manufacturing.shipment_reporting_event(
        socket.assigns.current_scope.organization_id,
        shipment.id
      )

    socket
    |> assign(:shipment, shipment)
    |> assign(
      :destination_changes,
      Manufacturing.list_shipment_destination_changes(
        socket.assigns.current_scope.organization_id,
        shipment.id
      )
    )
    |> assign(:unit_count, unit_count(shipment))
    |> assign(:reporting_event, reporting_event)
  end

  @impl true
  def render(%{live_action: :packing_list} = assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
      crumb_parent="Shipments"
      crumb="Packing list"
    >
      <div class="td-recipe td-list-page td-detail-page" id="manufacturer-packing-list-page">
        <div class="td-doc-toolbar">
          <.td_back_link
            id="packing-list-back"
            to={~p"/manufacturer/shipments/#{@shipment.id}"}
            label="Back to shipment"
          />
          <.td_button
            id="print-packing-list"
            variant="primary"
            glyph="printer"
            label="Print"
            phx-click="confirm_print"
          />
        </div>
        <.shipment_paper kind={:packing_list} shipment={@shipment} unit_count={@unit_count} />
        <.td_browser_file id="packing-list-browser-file" />
      </div>
    </Layouts.manufacturer_shell>
    """
  end

  @impl true
  def render(%{live_action: :delivery_note} = assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
      crumb_parent="Shipments"
      crumb="Delivery note"
    >
      <div class="td-recipe td-list-page td-detail-page" id="manufacturer-delivery-note-page">
        <div class="td-doc-toolbar">
          <.td_back_link
            id="delivery-note-back"
            to={~p"/manufacturer/shipments/#{@shipment.id}"}
            label="Back to shipment"
          />
          <.td_button
            id="print-delivery-note"
            variant="primary"
            glyph="printer"
            label="Print"
            phx-click="confirm_print"
          />
        </div>
        <.shipment_paper kind={:delivery_note} shipment={@shipment} unit_count={@unit_count} />
        <.td_browser_file id="delivery-note-browser-file" />
      </div>
    </Layouts.manufacturer_shell>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
    >
      <.td_back_link
        id="packed-shipment-back"
        to={~p"/manufacturer/shipments"}
        label="Back to Shipments"
      />
      <.td_page_header
        title={@shipment.reference}
        subtitle={header_sub(@shipment)}
      >
        <:status>
          <div id="shipment-status" class="flex flex-wrap items-center gap-2">
            <.td_badge
              :if={@shipment.status != "approved" or @shipment.goods_receipt}
              tone={physical_tone(@shipment)}
              label={physical_status(@shipment)}
            />
            <.td_badge
              :if={@shipment.status == "approved"}
              tone={epcis_tone(@reporting_event)}
              label={"EPCIS: " <> epcis_status_label(@reporting_event)}
            />
          </div>
        </:status>
        <:actions>
          <.td_button
            :if={@shipment.status in ["draft", "submitted"]}
            id="dispatch-shipment"
            variant="primary"
            label="Dispatch shipment"
            phx-click="open_dispatch"
          />
          <.td_button
            id="shipment-packing-list"
            variant="secondary"
            label="Packing list"
            phx-click="open_doc"
            phx-value-mode="packing_list"
          />
          <.td_button
            id="shipment-delivery-note"
            variant="secondary"
            label="Delivery note"
            phx-click="open_doc"
            phx-value-mode="delivery_note"
          />
        </:actions>
      </.td_page_header>

      <div class="no-print td-recipe td-list-page td-detail-page" id="manufacturer-shipment-detail">
        <div class="td-pad td-stack">
          <div
            :if={@shipment.status == "draft"}
            id="packed-shipment-draft-note"
            class="td-ban is-info"
          >
            <.td_icon name="info" />
            <span>
              Nothing has shipped yet. Dispatch records the shipping event and locks this shipment.
            </span>
          </div>

          <div
            :if={@shipment.status == "approved" and epcis_failed?(@reporting_event)}
            id="epcis-failed-banner"
            class="td-ban is-danger flex flex-wrap items-center gap-3"
          >
            <.td_icon name="warning" />
            <span class="min-w-[220px] flex-1">
              <b class="font-medium">TNT hasn't recorded this shipment.</b>
              The stock has left the plant. {epcis_failure(@reporting_event)}
            </span>
            <.td_button
              id="retry-epcis"
              variant="primary"
              label="Retry sending"
              phx-click="retry_epcis"
              phx-disable-with="Requeuing…"
            />
          </div>

          <div
            :if={@shipment.status == "approved" and match?(%{status: "blocked"}, @reporting_event)}
            id="epcis-blocked-banner"
            class="td-ban is-warning"
          >
            <.td_icon name="warning" />
            <span>
              TNT was not sent this shipment. {epcis_note(@reporting_event) ||
                "The destination has no GLN."}
            </span>
          </div>

          <div
            :if={@shipment.status == "approved" and match?(%{status: "pending"}, @reporting_event)}
            id="epcis-pending-banner"
            class="td-ban is-info"
          >
            <.td_icon name="info" />
            <span>Sending the shipping event to TNT…</span>
          </div>

          <div
            :if={@destination_changes != [] and @shipment.status in ["draft", "submitted"]}
            id="destination-changed-note"
            class="td-ban is-warning"
          >
            <.td_icon name="warning" />
            <span>
              The destination changed after packing. Reprint the shipper and pallet labels before dispatch.
            </span>
          </div>

          <section class="td-card" id="packed-shipment-route">
            <.td_card_header title="Route">
              <:actions>
                <.td_button
                  :if={changeable_destination?(@shipment)}
                  id="change-destination"
                  variant="secondary"
                  label="Change destination"
                  phx-click="open_change_destination"
                />
              </:actions>
            </.td_card_header>
            <div class="td-receive-route is-flush">
              <div class="td-receive-party" id="packed-shipment-origin">
                <span class="td-receive-party-icon is-destination">
                  <.td_icon name="factory" />
                </span>
                <div>
                  <span>Ship from</span>
                  <strong>{@shipment.origin_company || "—"}</strong>
                  <small class="td-mono">GLN {@shipment.origin_gln || "—"}</small>
                  <small :if={@shipment.origin_address}>{@shipment.origin_address}</small>
                  <small>Created by {actor(@shipment.created_by)}</small>
                </div>
              </div>

              <span class="td-receive-route-arrow" aria-hidden="true">
                <.td_icon name="arrow-right" />
              </span>

              <div class="td-receive-party" id="packed-shipment-destination">
                <span class="td-receive-party-icon"><.td_icon name="warehouse" /></span>
                <div>
                  <span>Ship to</span>
                  <strong>{@shipment.destination_company || "—"}</strong>
                  <small :if={@shipment.destination_gln} class="td-mono">
                    GLN {@shipment.destination_gln}
                  </small>
                  <small :if={is_nil(@shipment.destination_gln)}>
                    No GLN · not reported to TNT
                  </small>
                  <small :if={
                    ThamaniDawa.Manufacturing.Destination.address_line(
                      ThamaniDawa.Manufacturing.Destination.from_shipment(@shipment)
                    )
                  }>
                    {ThamaniDawa.Manufacturing.Destination.address_line(
                      ThamaniDawa.Manufacturing.Destination.from_shipment(@shipment)
                    )}
                  </small>
                  <small :if={
                    ThamaniDawa.Manufacturing.Destination.contact_line(
                      ThamaniDawa.Manufacturing.Destination.from_shipment(@shipment)
                    )
                  }>
                    Contact {ThamaniDawa.Manufacturing.Destination.contact_line(
                      ThamaniDawa.Manufacturing.Destination.from_shipment(@shipment)
                    )}
                  </small>
                  <small>Shipped by {actor(@shipment.shipped_by)}</small>
                </div>
              </div>
            </div>
          </section>

          <section :if={@shipment.goods_receipt} class="td-card" id="packed-shipment-receipt">
            <.td_card_header
              title="Received"
              subtitle="This consignment has been checked in by the destination organisation."
            />
            <div class="td-pad">
              <dl class="td-kv-grid is-4">
                <.td_key_value label="Receipt" value={@shipment.goods_receipt.number} mono />
                <.td_key_value label="Received" value={eat(@shipment.goods_receipt.received_at)} />
                <.td_key_value
                  label="Received by"
                  value={actor(@shipment.goods_receipt.received_by)}
                />
              </dl>
            </div>
          </section>

          <div class="grid grid-cols-2 gap-3 md:grid-cols-4" id="packed-shipment-totals">
            <div :for={{label, value} <- totals(@shipment)} class="td-card px-4 py-3">
              <div class="td-hint">{label}</div>
              <div class="text-[22px] font-medium tabular-nums">{value}</div>
            </div>
          </div>

          <div class="td-shipment-split">
            <section class="td-card min-w-0" id="packed-shipment-packing">
              <div :if={@shipment.shipper_ssccs == []} class="td-pad">
                <.td_empty
                  title="Nothing packed yet"
                  hint="Shippers are added from packed SSCCs before dispatch."
                />
              </div>

              <div :if={@shipment.shipper_ssccs != []} class="td-packing-sections">
                <section
                  :if={pallet_groups(@shipment) != []}
                  class="td-packing-section"
                  aria-labelledby="shipment-pallets-heading"
                >
                  <div class="td-packing-section-header">
                    <div>
                      <h3 id="shipment-pallets-heading">Pallets</h3>
                      <p>Pallets and their included shippers</p>
                    </div>
                    <span class="td-note">{count_phrase(length(pallet_groups(@shipment)), "pallet")}</span>
                  </div>

                  <div class="td-packing-table-wrap">
                    <table class="td-packing-table" id="shipment-pallets-table">
                      <thead>
                        <tr>
                          <th>Pallet</th>
                          <th>Included shippers</th>
                          <th class="is-num">Units</th>
                          <th>Verified</th>
                          <th><span class="sr-only">Actions</span></th>
                        </tr>
                      </thead>
                      <tbody>
                        <tr
                          :for={group <- pallet_groups(@shipment)}
                          id={"shipment-pallet-#{group.pallet.id}"}
                        >
                          <td>
                            <.td_pid
                              id={"shipment-pallet-id-#{group.pallet.id}"}
                              label={pallet_label(group.pallet)}
                              navigate={
                                ThamaniDawaWeb.ReturnTo.with_query(
                                  ~p"/manufacturer/aggregations/pallets/#{group.pallet.id}",
                                  ~p"/manufacturer/shipments/#{@shipment.id}"
                                )
                              }
                            >
                              <:peek>
                                <.td_peek
                                  kind="Pallet"
                                  title={pallet_label(group.pallet)}
                                  subtitle={count_phrase(length(group.shippers), "shipper")}
                                  icon="cube"
                                >
                                  <:row label="Units">{units_for(group.shippers)}</:row>
                                  <:row label="Verified">{eat(group.pallet.verified_at)}</:row>
                                </.td_peek>
                              </:peek>
                            </.td_pid>
                          </td>
                          <td>
                            <div class="td-included-shippers">
                              <.link
                                :for={sscc <- group.shippers}
                                navigate={~p"/manufacturer/aggregations/ssccs/#{sscc.id}"}
                                class="td-code-chip tabular-nums"
                              >
                                {sscc.code}
                              </.link>
                            </div>
                          </td>
                          <td class="is-num">{units_for(group.shippers)}</td>
                          <td>{eat(group.pallet.verified_at)}</td>
                          <td class="is-num">
                            <.td_button
                              id={"view-pallet-#{group.pallet.id}"}
                              variant="secondary"
                              label="View"
                              navigate={
                                ThamaniDawaWeb.ReturnTo.with_query(
                                  ~p"/manufacturer/aggregations/pallets/#{group.pallet.id}",
                                  ~p"/manufacturer/shipments/#{@shipment.id}"
                                )
                              }
                            />
                          </td>
                        </tr>
                      </tbody>
                    </table>
                  </div>
                </section>

                <section class="td-packing-section" aria-labelledby="shipment-shippers-heading">
                  <div class="td-packing-section-header">
                    <div>
                      <h3 id="shipment-shippers-heading">Shippers</h3>
                      <p>All shippers and their packed serials</p>
                    </div>
                    <span class="td-note">{count_phrase(length(@shipment.shipper_ssccs), "shipper")}</span>
                  </div>

                  <div class="td-packing-table-wrap">
                    <table
                      class={[
                        "td-packing-table td-shippers-table",
                        pallet_groups(@shipment) == [] && "is-without-pallets"
                      ]}
                      id="shipment-shippers-table"
                    >
                      <thead>
                        <tr>
                          <th>Shipper</th>
                          <th :if={pallet_groups(@shipment) != []}>Pallet</th>
                          <th>Product &amp; batch</th>
                          <th>Production &amp; expiry</th>
                          <th>Serials</th>
                        </tr>
                      </thead>
                      <tbody>
                        <%= for sscc <- @shipment.shipper_ssccs do %>
                          <tr class="td-shipper-row" id={"shipment-sscc-#{sscc.id}"}>
                            <td class="td-shipper-identity">
                              <div class="td-shipper-cell">
                                <.td_pid
                                  id={"shipment-sscc-id-#{sscc.id}"}
                                  label={sscc.code}
                                  navigate={~p"/manufacturer/aggregations/ssccs/#{sscc.id}"}
                                >
                                  <:peek>
                                    <.td_peek
                                      kind="Shipper SSCC"
                                      title={sscc.code}
                                      subtitle={product_batch(sscc)}
                                      icon="cube"
                                    >
                                      <:body>
                                        <Label.sheet
                                          sscc={sscc}
                                          product_name={shipper_product_name(sscc)}
                                          id_prefix={"shipment-peek-#{sscc.id}"}
                                        />
                                      </:body>
                                      <:action>
                                        <.td_button
                                          label="Open SSCC"
                                          navigate={~p"/manufacturer/aggregations/ssccs/#{sscc.id}"}
                                        />
                                      </:action>
                                    </.td_peek>
                                  </:peek>
                                </.td_pid>
                              </div>
                              <span class="td-sub tabular-nums">GTIN {sscc.gtin || "—"}</span>
                            </td>
                            <td :if={pallet_groups(@shipment) != []}>
                              <%= if sscc.pallet do %>
                                <.link
                                  navigate={
                                    ThamaniDawaWeb.ReturnTo.with_query(
                                      ~p"/manufacturer/aggregations/pallets/#{sscc.pallet.id}",
                                      ~p"/manufacturer/shipments/#{@shipment.id}"
                                    )
                                  }
                                  class="td-table-link tabular-nums"
                                >
                                  {pallet_label(sscc.pallet)}
                                </.link>
                              <% else %>
                                <span class="td-note">Standalone</span>
                              <% end %>
                            </td>
                            <td class="td-product-cell">{product_batch(sscc)}</td>
                            <td class="td-date-cell">
                              <span>
                                <span class="td-k">Produced</span>
                                {formatted_date(sscc.production_date)}
                              </span>
                              <span>
                                <span class="td-k">Expires</span>
                                {formatted_date(sscc.expiry_date)}
                              </span>
                            </td>
                            <td>
                              <button
                                type="button"
                                class="td-row-toggle"
                                id={"expand-sscc-#{sscc.id}"}
                                phx-click="toggle_sscc"
                                phx-value-id={sscc.id}
                                aria-expanded={expanded?(@expanded_ssccs, to_string(sscc.id))}
                                aria-controls={"shipper-serials-#{sscc.id}"}
                                aria-label="Toggle serials"
                              >
                                <span class="td-row-chevron" aria-hidden="true">›</span>
                                <span>{count_phrase(length(serials(sscc)), "serial")}</span>
                              </button>
                            </td>
                          </tr>
                          <tr
                            :if={expanded?(@expanded_ssccs, to_string(sscc.id))}
                            class="td-serials-row"
                            id={"shipper-serials-#{sscc.id}"}
                          >
                            <td colspan={if(pallet_groups(@shipment) == [], do: "4", else: "5")}>
                              <div class="td-serials-panel">
                                <span class="td-k">
                                  {count_phrase(length(serials(sscc)), "serial")}
                                </span>
                                <div class="td-serials-list">
                                  <%= for item <- Enum.take(serial_label_items(sscc), 25) do %>
                                    <%= if item.batch && item.product do %>
                                      <SerialLabelComponents.serial_label
                                        id={"shipment-serial-label-#{sscc.id}-#{SerialLabelComponents.dom_key(item.serial.serial)}"}
                                        product={item.product}
                                        batch={item.batch}
                                        serial={item.serial}
                                      />
                                    <% else %>
                                      <span class="td-serial-chip td-mono">{item.serial.serial}</span>
                                    <% end %>
                                  <% end %>
                                  <span :if={serials(sscc) == []} class="td-note">
                                    No serials recorded
                                  </span>
                                  <.link
                                    :if={length(serials(sscc)) > 25}
                                    navigate={~p"/manufacturer/aggregations/ssccs/#{sscc.id}"}
                                    class="td-note"
                                  >
                                    View all serials →
                                  </.link>
                                </div>
                              </div>
                            </td>
                          </tr>
                        <% end %>
                      </tbody>
                    </table>
                  </div>
                </section>
              </div>
            </section>

            <section class="td-card td-shipment-aside flex min-w-0 flex-col" id="packed-shipment-lifecycle">
              <.td_card_header title="Timeline" subtitle="Times in EAT" />
              <ol class="td-list">
                <li class="td-li">
                  <.td_orb seed={actor(@shipment.created_by)} size={24} />
                  <div class="td-li-g">
                    <b>Shipment created</b>
                    <span>{actor(@shipment.created_by)} · {eat(@shipment.inserted_at)}</span>
                  </div>
                </li>
                <li :if={packed_at(@shipment)} class="td-li">
                  <.td_orb seed="packer" size={24} />
                  <div class="td-li-g">
                    <b>Units packed and verified</b>
                    <span>{eat(packed_at(@shipment))}</span>
                  </div>
                </li>
                <li
                  :for={change <- Enum.reverse(@destination_changes)}
                  id={"destination-change-#{change.id}"}
                  class="td-li"
                >
                  <.td_orb seed={actor(change.changed_by)} size={24} />
                  <div class="td-li-g">
                    <b>Destination changed</b>
                    <span>{actor(change.changed_by)} · {eat(change.inserted_at)}</span>
                    <span class="td-note">
                      {change.from_company || "—"} → {change.to_company || "—"}. {change.reason}
                    </span>
                  </div>
                </li>
                <li :if={@shipment.status == "approved"} class="td-li">
                  <.td_orb seed={actor(@shipment.shipped_by)} size={24} />
                  <div class="td-li-g">
                    <b>Dispatched</b>
                    <span>{actor(@shipment.shipped_by)} · {eat(@shipment.shipped_at)}</span>
                  </div>
                </li>
                <li
                  :if={@reporting_event || @shipment.status == "approved"}
                  id="packed-shipment-epcis"
                  class="td-li"
                >
                  <.td_orb seed="epcis" size={24} />
                  <div class="td-li-g">
                    <b>{epcis_title(@reporting_event)}</b>
                    <span>{epcis_subtitle(@reporting_event)}</span>
                    <span :if={epcis_note(@reporting_event)} class="td-note">
                      {epcis_note(@reporting_event)}
                    </span>
                  </div>
                  <.td_badge
                    tone={epcis_tone(@reporting_event)}
                    label={epcis_status_label(@reporting_event)}
                  />
                </li>
                <li :if={@shipment.goods_receipt} class="td-li">
                  <.td_orb seed="receiver" size={24} />
                  <div class="td-li-g">
                    <b>Received</b>
                    <span>
                      {actor(@shipment.goods_receipt.received_by)} · {eat(
                        @shipment.goods_receipt.received_at
                      )}
                    </span>
                  </div>
                </li>
                <li :if={@shipment.status == "rejected"} class="td-li">
                  <.td_orb seed="rejected" size={24} />
                  <div class="td-li-g">
                    <b>Rejected</b>
                    <span>{status_label(@shipment.status)}</span>
                  </div>
                </li>
              </ol>
              <div
                :if={@reporting_event}
                id="packed-shipment-event-id"
                class="mt-auto border-t border-td-hairline px-4 py-3"
              >
                <div class="td-hint">EPCIS event ID</div>
                <div class="td-mono select-all break-all text-[13px]">
                  {@reporting_event.event_id}
                </div>
              </div>
            </section>
          </div>

          <section
            :if={@shipment.shipper_ssccs != []}
            class="td-card"
            id="packed-shipment-labels"
          >
            <.td_card_header
              title="Labels"
              subtitle="Pallet and shipper logistic labels with their GS1 DataMatrix codes"
            />
            <div class="td-pad flex flex-col gap-6">
              <div :if={pallet_groups(@shipment) != []} id="shipment-pallet-labels">
                <h3 class="mb-3 text-sm font-semibold">Pallet labels</h3>
                <div class="flex flex-wrap gap-4">
                  <div
                    :for={group <- pallet_groups(@shipment)}
                    id={"shipment-pallet-label-#{group.pallet.id}"}
                  >
                    <PalletLabel.sheet
                      pallet={%{group.pallet | shipper_ssccs: group.shippers}}
                      id_prefix={"shipment-pallet-label-#{group.pallet.id}"}
                    />
                  </div>
                </div>
              </div>

              <div id="shipment-shipper-labels">
                <h3 class="mb-3 text-sm font-semibold">Shipper labels</h3>
                <div class="flex flex-wrap gap-4">
                  <div :for={sscc <- @shipment.shipper_ssccs} id={"shipment-shipper-label-#{sscc.id}"}>
                    <Label.sheet
                      sscc={sscc}
                      product_name={shipper_product_name(sscc)}
                      id_prefix={"shipment-label-#{sscc.id}"}
                    />
                  </div>
                </div>
              </div>
            </div>
          </section>
        </div>
      </div>

      <.td_modal
        :if={@confirming?}
        id="dispatch-shipment-modal"
        show
        title="Dispatch shipment"
        subtitle={@shipment.reference}
        on_cancel={JS.push("cancel_dispatch")}
      >
        <:body>
          <p class="td-note">
            This dispatches {@shipment.reference} for order {@shipment.order_number}. It does not create another shipment.
          </p>
        </:body>
        <:footer>
          <.td_button label="Cancel" phx-click="cancel_dispatch" />
          <.td_button
            id="confirm-dispatch"
            variant="primary"
            label="Dispatch shipment"
            phx-click="dispatch"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@change_destination}
        id="change-destination-modal"
        show
        title="Change destination"
        subtitle={"#{@shipment.reference} · packed, not dispatched"}
        on_cancel={JS.push("close_change_destination")}
      >
        <:body>
          <.form
            for={@change_destination.form}
            id="change-destination-form"
            phx-change="validate_change_destination"
            phx-submit="save_change_destination"
            class="td-stack"
          >
            <p class="td-note">
              Now going to {@shipment.destination_company || "—"}{if @shipment.destination_gln,
                do: " · GLN #{@shipment.destination_gln}"}.
            </p>
            <div :if={not @change_destination.address_mode?} class="td-field">
              <.live_component
                module={GlnSearchField}
                id="change-destination-gln"
                name="destination[destination_gln]"
                label="New destination GLN"
                selected={@change_destination.party}
                extra_results={@change_destination.candidates}
                api_token={ThamaniDawa.Organizations.gs1_api_key(@current_scope.organization_id)}
                required
              />
            </div>
            <DestinationAddress.address_fields
              :if={@change_destination.address_mode?}
              id="change-destination-address"
              form={@change_destination.form}
              fields={
                %{
                  company: :destination_company,
                  address: :destination_address,
                  city: :destination_city,
                  country: :destination_country,
                  contact_name: :destination_contact_name,
                  contact_phone: :destination_contact_phone
                }
              }
            />
            <DestinationAddress.address_toggle
              id="change-destination-address-toggle"
              address_mode={@change_destination.address_mode?}
              event="toggle_change_destination_address"
            />
            <.td_input
              field={@change_destination.form[:reason]}
              id="change-destination-reason"
              label="Reason"
              placeholder="For example, wrong branch selected when packing"
              required
            />
            <div class="td-ban is-warning">
              <.td_icon name="warning" />
              <span>
                The shipper and pallet labels print the destination. Reprint them after saving. The SSCCs and their contents do not change.
              </span>
            </div>
            <p
              :for={{message, _opts} <- Keyword.get_values(@change_destination.form.errors, :base)}
              id="change-destination-error"
              class="td-field-error"
            >
              {message}
            </p>
          </.form>
        </:body>
        <:footer>
          <.td_button label="Cancel" phx-click="close_change_destination" />
          <.td_button
            id="save-change-destination"
            variant="primary"
            label="Save destination"
            type="submit"
            form="change-destination-form"
            phx-disable-with="Saving…"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@doc}
        id="shipment-document-modal"
        class="td-doc-modal"
        show
        width={900}
        title={if(@doc == :packing_list, do: "Packing list", else: "Delivery note")}
        subtitle={@shipment.reference}
        on_cancel={JS.push("close_doc")}
      >
        <:body>
          <.shipment_paper kind={@doc} shipment={@shipment} unit_count={@unit_count} />
        </:body>
        <:footer>
          <.td_button label="Close" phx-click="close_doc" />
          <.td_button
            id="shipment-document-print"
            variant="primary"
            glyph="printer"
            label="Print"
            phx-click="confirm_print"
          />
        </:footer>
      </.td_modal>

      <.td_browser_file id="manufacturer-shipment-browser-file" />
    </Layouts.manufacturer_shell>
    """
  end

  attr :kind, :atom, required: true
  attr :shipment, :map, required: true
  attr :unit_count, :integer, required: true

  defp shipment_paper(assigns) do
    destination = ThamaniDawa.Manufacturing.Destination.from_shipment(assigns.shipment)

    assigns =
      assigns
      |> assign(:title, if(assigns.kind == :packing_list, do: "Packing list", else: "Delivery note"))
      |> assign(:to_address, ThamaniDawa.Manufacturing.Destination.address_line(destination))
      |> assign(:to_contact, ThamaniDawa.Manufacturing.Destination.contact_line(destination))
      |> assign(:lines, document_lines(assigns.shipment))
      |> assign(:groups, packing_groups(assigns.shipment))
      |> assign(:logistic_units, logistic_units(assigns.shipment))

    ~H"""
    <article class="td-paper td-print-doc" id={"shipment-#{@kind}-document"}>
      <header class="td-paper-head">
        <div>
          <div class="td-paper-org">{@shipment.origin_company || "—"}</div>
          <div :if={@shipment.origin_address} class="td-paper-muted">{@shipment.origin_address}</div>
          <div class="td-paper-muted td-paper-mono">GLN {@shipment.origin_gln || "—"}</div>
        </div>
        <div class="td-paper-title">
          <h1>{@title}</h1>
          <dl class="td-paper-meta">
            <dt>Shipment</dt>
            <dd class="td-paper-mono">{@shipment.reference}</dd>
            <dt>Order ref</dt>
            <dd>{@shipment.order_number || "—"}</dd>
            <dt>Dispatched</dt>
            <dd>{paper_date(@shipment.shipped_at)}</dd>
          </dl>
        </div>
      </header>

      <section class="td-paper-parties">
        <div>
          <h2>Ship from</h2>
          <p class="td-paper-strong">{@shipment.origin_company || "—"}</p>
          <p :if={@shipment.origin_address}>{@shipment.origin_address}</p>
          <p class="td-paper-mono">GLN {@shipment.origin_gln || "—"}</p>
        </div>
        <div>
          <h2>Deliver to</h2>
          <p class="td-paper-strong">{@shipment.destination_company || "—"}</p>
          <p :if={@to_address}>{@to_address}</p>
          <p :if={@to_contact}>Contact: {@to_contact}</p>
          <p class="td-paper-mono">
            {if(@shipment.destination_gln, do: "GLN #{@shipment.destination_gln}", else: "No GLN")}
          </p>
        </div>
      </section>

      <%= if @kind == :delivery_note do %>
        <table class="td-paper-table" id="manufacturer-delivery-note">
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
            <tr :for={{line, index} <- Enum.with_index(@lines, 1)} id={"delivery-line-#{index}"}>
              <td class="is-n">{index}</td>
              <td>{line.product}</td>
              <td class="td-paper-mono">{line.gtin}</td>
              <td>{line.batch}</td>
              <td>{line.expiry}</td>
              <td class="is-num">{line.units}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr>
              <td colspan="5">Total units</td>
              <td class="is-num">{@unit_count}</td>
            </tr>
          </tfoot>
        </table>

        <section class="td-paper-block">
          <h2>Logistic units ({length(@logistic_units)})</h2>
          <p class="td-paper-mono td-paper-codes">
            <span :for={unit <- @logistic_units}>{unit}</span>
          </p>
        </section>

        <section class="td-paper-sign">
          <div id="delivery-note-dispatched-by">
            <h2>Dispatched by</h2>
            <div class="td-paper-line">
              Name<b :if={@shipment.shipped_at}>{actor(@shipment.shipped_by)}</b>
            </div>
            <div class="td-paper-line">Signature</div>
            <div class="td-paper-line">
              Date<b :if={@shipment.shipped_at}>{eat(@shipment.shipped_at)}</b>
            </div>
          </div>
          <div id="delivery-note-received-by">
            <h2>Received by</h2>
            <div class="td-paper-line">Name</div>
            <div class="td-paper-line">Signature</div>
            <div class="td-paper-line">Date</div>
          </div>
        </section>
      <% else %>
        <table class="td-paper-table" id="manufacturer-packing-list">
          <thead>
            <tr>
              <th>Shipper SSCC</th>
              <th>Product</th>
              <th>Batch</th>
              <th>Expiry</th>
              <th class="is-num">Units</th>
            </tr>
          </thead>
          <tbody :for={group <- @groups} id={"packing-group-#{group_key(group)}"}>
            <tr class="td-paper-group">
              <td colspan="4">
                <%= if group.pallet do %>
                  Pallet <span class="td-paper-mono">{pallet_label(group.pallet)}</span>
                  · {count_phrase(length(group.shippers), "shipper")}
                <% else %>
                  Loose shippers · {length(group.shippers)}
                <% end %>
              </td>
              <td class="is-num">{units_for(group.shippers)}</td>
            </tr>
            <tr :for={sscc <- group.shippers} id={"packing-line-#{sscc.id}"}>
              <td class="td-paper-mono">{sscc.code}</td>
              <td>{shipper_product_name(sscc) || "—"}</td>
              <td>{batch_numbers(sscc)}</td>
              <td>{formatted_date(sscc.expiry_date)}</td>
              <td class="is-num">{units_for([sscc])}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr>
              <td colspan="4">
                {count_phrase(length(pallet_groups(@shipment)), "pallet")} · {count_phrase(
                  length(@shipment.shipper_ssccs),
                  "shipper"
                )}
              </td>
              <td class="is-num">{@unit_count}</td>
            </tr>
          </tfoot>
        </table>
      <% end %>

      <footer class="td-paper-foot">
        <span>{@shipment.reference} · {@title}</span>
        <span>Printed from Thamani Dawa</span>
      </footer>
    </article>
    """
  end

  defp document_lines(shipment) do
    shipment.shipper_ssccs
    |> Enum.group_by(fn sscc -> {sscc.gtin, batch_numbers(sscc), sscc.expiry_date} end)
    |> Enum.map(fn {{gtin, batch, expiry}, ssccs} ->
      %{
        product: shipper_product_name(hd(ssccs)) || "—",
        gtin: gtin || "—",
        batch: batch,
        expiry: formatted_date(expiry),
        units: units_for(ssccs)
      }
    end)
    |> Enum.sort_by(&{&1.product, &1.batch})
  end

  defp logistic_units(shipment) do
    shipment
    |> packing_groups()
    |> Enum.flat_map(fn
      %{pallet: nil, shippers: shippers} -> Enum.map(shippers, & &1.code)
      %{pallet: pallet} -> [pallet_label(pallet)]
    end)
  end

  defp batch_numbers(sscc) do
    numbers =
      (sscc.batches || [])
      |> Enum.map(& &1.batch_no)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()

    cond do
      numbers != [] -> Enum.join(numbers, ", ")
      is_binary(sscc.batch) and sscc.batch != "" -> sscc.batch
      true -> "—"
    end
  end

  defp group_key(%{pallet: nil}), do: "loose"
  defp group_key(%{pallet: pallet}), do: pallet.id

  defp paper_date(nil), do: "Not dispatched"
  defp paper_date(datetime), do: eat(datetime)

  defp pallet_label(nil), do: "Standalone"
  defp pallet_label(%{code: code}) when is_binary(code) and code != "", do: code
  defp pallet_label(_), do: "—"

  defp packing_groups(shipment) do
    shipment.shipper_ssccs
    |> Enum.group_by(fn sscc -> sscc.manufacturer_pallet_id || :standalone end)
    |> Enum.map(fn
      {:standalone, shippers} -> %{pallet: nil, shippers: shippers}
      {_pallet_id, [first | _] = shippers} -> %{pallet: first.pallet, shippers: shippers}
    end)
    |> Enum.sort_by(fn group -> is_nil(group.pallet) end)
  end

  defp pallet_groups(shipment) do
    shipment
    |> packing_groups()
    |> Enum.reject(&is_nil(&1.pallet))
  end

  defp expanded?(expanded, id), do: MapSet.member?(expanded, id)

  defp toggle_assign(socket, key, id) do
    expanded = socket.assigns[key]

    expanded =
      if MapSet.member?(expanded, id),
        do: MapSet.delete(expanded, id),
        else: MapSet.put(expanded, id)

    assign(socket, key, expanded)
  end

  defp count_phrase(1, noun), do: "1 #{noun}"
  defp count_phrase(count, noun), do: "#{count} #{noun}s"

  defp header_sub(shipment) do
    batches =
      shipment.shipper_ssccs
      |> Enum.map(&product_batch/1)
      |> Enum.reject(&(&1 == "—"))
      |> Enum.uniq()
      |> Enum.join(", ")

    dispatched =
      if shipment.status == "approved",
        do: "Dispatched #{eat(shipment.shipped_at)} by #{actor(shipment.shipped_by)}",
        else: "Last updated #{eat(shipment.updated_at)}"

    [batches, dispatched]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" · ")
  end

  defp totals(shipment) do
    standalone = Enum.count(shipment.shipper_ssccs, &is_nil(&1.manufacturer_pallet_id))

    [
      {"Pallets", length(pallet_groups(shipment))},
      {"Loose shippers", standalone},
      {"Packs", unit_count(shipment)},
      {"Order ref", shipment.order_number || "—"}
    ]
  end

  defp epcis_failed?(%{status: status}) when status in ["rejected", "dead"], do: true
  defp epcis_failed?(_event), do: false

  defp epcis_failure(%{http_status: code, attempts: attempts}) when is_integer(code),
    do: "TNT returned HTTP #{code} after #{count_phrase(attempts || 1, "attempt")}."

  defp epcis_failure(%{attempts: attempts}),
    do: "Sending failed after #{count_phrase(attempts || 1, "attempt")}."

  defp status_label("draft"), do: "Draft"
  defp status_label("submitted"), do: "Ready to dispatch"
  defp status_label("approved"), do: "Dispatched"
  defp status_label("rejected"), do: "Rejected"
  defp status_label("cancelled"), do: "Cancelled"
  defp status_label(status) when is_binary(status), do: Phoenix.Naming.humanize(status)
  defp status_label(_), do: "Unknown"

  defp physical_status(%{goods_receipt: %{number: number}})
       when is_binary(number) and number != "",
       do: "Received · #{number}"

  defp physical_status(shipment), do: status_label(shipment.status)

  defp physical_tone(%{goods_receipt: %{}}), do: "success"
  defp physical_tone(%{status: "approved"}), do: "success"
  defp physical_tone(%{status: "draft"}), do: "neutral"
  defp physical_tone(%{status: "submitted"}), do: "warning"
  defp physical_tone(%{status: "cancelled"}), do: "neutral"
  defp physical_tone(_shipment), do: "danger"

  defp epcis_title(%{event_type: type}) when is_binary(type) and type != "",
    do: "EPCIS #{type} event"

  defp epcis_title(_), do: "EPCIS shipping event"

  defp epcis_subtitle(nil), do: "Not reported to TNT yet"

  defp epcis_subtitle(event), do: eat(event.updated_at || event.occurred_at)

  defp epcis_status_label(nil), do: "Not submitted"
  defp epcis_status_label(%{status: "accepted"}), do: "Sent to TNT"
  defp epcis_status_label(%{status: "warning"}), do: "Sent with warnings"
  defp epcis_status_label(%{status: "pending"}), do: "Sending"
  defp epcis_status_label(%{status: "blocked"}), do: "Blocked"
  defp epcis_status_label(%{status: status}) when status in ["rejected", "dead"], do: "Failed"
  defp epcis_status_label(%{status: status}), do: Phoenix.Naming.humanize(status)

  defp epcis_tone(nil), do: "neutral"
  defp epcis_tone(%{status: status}) when status in ~w(accepted), do: "success"
  defp epcis_tone(%{status: status}) when status in ~w(pending warning blocked), do: "warning"
  defp epcis_tone(%{status: status}) when status in ~w(rejected dead), do: "danger"
  defp epcis_tone(_), do: "neutral"

  defp epcis_note(%{status: "blocked", blocked_reason: reason})
       when is_binary(reason) and reason != "",
       do: reason

  defp epcis_note(_), do: nil

  defp eat(nil), do: "—"
  defp eat(datetime), do: "#{date_time(datetime)} EAT"

  defp actor(nil), do: "System"
  defp actor(%{name: name}) when is_binary(name) and name != "", do: name
  defp actor(_), do: "System"

  defp packed_at(shipment) do
    shipment.shipper_ssccs
    |> Enum.map(&(&1.completed_at || &1.verified_at))
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
  end

  defp unit_count(shipment), do: units_for(shipment.shipper_ssccs)

  defp units_for(shippers) do
    shippers
    |> Enum.map(fn sscc ->
      max(sscc.count_of_trade_items || 0, length(serials(sscc)))
    end)
    |> Enum.sum()
  end

  defp serials(sscc) do
    from_assoc =
      (sscc.serials || [])
      |> Enum.map(& &1.serial)
      |> Enum.reject(&(&1 in [nil, ""]))

    if from_assoc == [], do: sscc.packed_serials || [], else: from_assoc
  end

  defp serial_label_items(sscc) do
    batches = List.wrap(sscc.batches)
    by_id = Map.new(batches, &{&1.id, &1})
    fallback = List.first(batches)

    case Enum.reject(sscc.serials || [], &(&1.serial in [nil, ""])) do
      [] ->
        Enum.map(sscc.packed_serials || [], fn serial ->
          serial_item(%{serial: serial}, fallback)
        end)

      serials ->
        Enum.map(serials, fn serial ->
          serial_item(serial, Map.get(by_id, serial.manufacturer_batch_id, fallback))
        end)
    end
  end

  defp serial_item(serial, %{product: %{gtin: gtin} = product} = batch) when is_binary(gtin),
    do: %{serial: serial, batch: batch, product: product}

  defp serial_item(serial, _batch), do: %{serial: serial, batch: nil, product: nil}

  defp shipper_product_name(sscc) do
    sscc.batches
    |> List.wrap()
    |> Enum.find_value(fn
      %{product: %{name: name}} when is_binary(name) and name != "" -> name
      _ -> nil
    end)
  end

  defp product_batch(sscc) do
    batches = sscc.batches || []

    products =
      batches
      |> Enum.map(& &1.product)
      |> Enum.reject(&is_nil/1)
      |> Enum.map(& &1.name)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    batch_numbers =
      batches
      |> Enum.map(& &1.batch_no)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()

    cond do
      products != [] and batch_numbers != [] ->
        "#{Enum.join(products, ", ")} · #{Enum.join(batch_numbers, ", ")}"

      products != [] ->
        Enum.join(products, ", ")

      is_binary(sscc.batch) and sscc.batch != "" ->
        sscc.batch

      true ->
        "—"
    end
  end

  defp formatted_date(nil), do: "—"
  defp formatted_date(%Date{} = date), do: Date.to_string(date)
end
