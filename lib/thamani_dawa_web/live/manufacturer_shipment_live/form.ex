defmodule ThamaniDawaWeb.ManufacturerShipmentLive.Form do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawaWeb.DestinationAddress
  alias ThamaniDawaWeb.GlnSearchField
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.ReturnTo
  alias ThamaniDawaWeb.SiteScoping

  @address_fields %{
    company: :destination_company,
    address: :destination_address,
    city: :destination_city,
    country: :destination_country,
    contact_name: :destination_contact_name,
    contact_phone: :destination_contact_phone
  }

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    origins = GlnLookup.search_origin(organization_id, "", 500)
    site_id = SiteScoping.default_site_id(socket.assigns.current_scope)
    origin_gln = Enum.find_value(origins, fn site -> site.id == site_id && site.gln end)

    {:ok,
     socket
     |> assign(:page_title, "New shipment")
     |> assign(:origins, origins)
     |> assign(:destination_candidates, destination_candidates(organization_id))
     |> assign(:destination, nil)
     |> assign(:destination_result, nil)
     |> assign(:destination_error, nil)
     |> assign(:address_mode?, false)
     |> assign(:address_field_map, @address_fields)
     |> assign(:shipment, %Shipment{origin_gln: origin_gln})
     |> assign(:form, shipment_form(origin_gln))
     |> assign(:available, load_units(organization_id))
     |> assign(:batches, Manufacturing.list_dispatch_batches(organization_id))
     |> assign(:selections, [])
     |> assign(:stock_tab, :pallets)
     |> assign(:batch_id, "")
     |> assign(:batch_feedback, nil)
     |> assign(:scan_notice, nil)
     |> assign(:confirming?, false)
     |> assign(:return_to, ~p"/manufacturer/shipments")
     |> assign(:gs1_api_key, ThamaniDawa.Organizations.gs1_api_key(organization_id))}
  end

  def handle_params(params, _url, %{assigns: %{live_action: :create}} = socket),
    do:
      {:noreply,
       push_navigate(socket, to: ~p"/manufacturer/shipments/new?#{dispatch_params(params)}")}

  def handle_params(params, _url, socket) do
    {:noreply,
     socket
     |> assign(:return_to, ReturnTo.path(params, ~p"/manufacturer/shipments"))
     |> seed_dispatch_unit(params)}
  end

  def handle_event("validate", %{"shipment" => params}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do: do_validate(socket, params),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("validate", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_address_destination", _params, socket) do
    address_mode? = not socket.assigns.address_mode?
    country = if address_mode?, do: "KE", else: nil

    attrs =
      @address_fields
      |> Map.values()
      |> Map.new(&{Atom.to_string(&1), nil})
      |> Map.merge(%{"destination_gln" => nil, "destination_country" => country})

    {:noreply,
     socket
     |> assign(:address_mode?, address_mode?)
     |> assign(:destination, nil)
     |> assign(:destination_result, nil)
     |> assign(:destination_error, nil)
     |> assign(:form, rebuild_form(socket.assigns.form, socket.assigns.shipment, attrs))}
  end

  def handle_event("set_stock_tab", %{"tab" => tab}, socket)
      when tab in ["pallets", "shippers"] do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do:
        {:noreply,
         assign(socket, :stock_tab, if(tab == "pallets", do: :pallets, else: :shippers))},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("set_stock_tab", _params, socket), do: {:noreply, socket}

  def handle_event("scan", %{"scan" => %{"code" => code}}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do: do_scan(socket, code),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("scan", _params, socket), do: {:noreply, socket}

  def handle_event("add_pallet", %{"id" => id}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do: do_add_pallet(socket, id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("add_pallet", _params, socket), do: {:noreply, socket}

  def handle_event("add_selection", %{"type" => type, "id" => id}, socket)
      when type in ["pallet", "shipper"] do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do: do_add_selection(socket, type, id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("add_selection", _params, socket), do: {:noreply, socket}

  def handle_event("remove_selection", %{"key" => key}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do: do_remove_selection(socket, key),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("remove_selection", _params, socket), do: {:noreply, socket}

  def handle_event("add_batch", %{"shipment" => %{"batch_id" => batch_id}} = params, socket),
    do: handle_event("add_batch", %{"batch_id" => Map.get(params, "batch_id", batch_id)}, socket)

  def handle_event("add_batch", %{"batch_id" => batch_id}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_prepare),
      do: add_batch(socket, batch_id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("add_batch", _params, socket), do: {:noreply, socket}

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

  def handle_event("open_dispatch", _params, socket), do: {:noreply, socket}
  def handle_event("cancel_dispatch", _params, socket), do: {:noreply, socket}

  def handle_event("confirm_dispatch", %{"shipment" => params}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_dispatch) and dispatch_ready?(socket),
      do: create_consignment(socket, params, :dispatch),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("confirm_dispatch", _params, socket), do: {:noreply, socket}

  def handle_info({:gln_selected, "destination-gln-search", party}, socket) do
    gln = party && destination_gln(party)

    form =
      rebuild_form(socket.assigns.form, socket.assigns.shipment, %{
        "destination_gln" => gln
      })

    socket =
      socket
      |> assign(:destination, party)
      |> assign(:form, form)

    {:noreply, maybe_resolve_destination(socket, gln)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp do_validate(socket, params) do
    changeset =
      Map.put(
        rebuild_changeset(socket.assigns.form, socket.assigns.shipment, string_params(params)),
        :action,
        :validate
      )

    form = to_form(changeset, as: :shipment)
    socket = assign(socket, :form, form)

    if socket.assigns.address_mode? do
      {:noreply, assign_address_result(socket)}
    else
      gln = form_value(form, :destination_gln) || ""
      {:noreply, maybe_resolve_destination(socket, gln)}
    end
  end

  defp do_scan(socket, code) do
    organization_id = socket.assigns.current_scope.organization_id

    case Manufacturing.dispatch_unit_by_code(organization_id, code) do
      {:ok, {type, unit}} ->
        {:noreply,
         socket
         |> add_selection(type, unit)
         |> assign(:scan_notice, {:ok, unit_code(unit), "added to this consignment"})
         |> push_event("consignment:scanned", %{})}

      {:error, {:on_pallet, pallet}} ->
        {:noreply,
         assign(
           socket,
           :scan_notice,
           {:pallet, unit_code(pallet), pallet.id, "is on this pallet"}
         )}

      {:error, reason} ->
        {:noreply, assign(socket, :scan_notice, {:error, to_string(code), scan_reason(reason)})}
    end
  end

  defp do_add_pallet(socket, id) do
    organization_id = socket.assigns.current_scope.organization_id

    case integer_id(id) do
      {:ok, pallet_id} ->
        pallet =
          Enum.find(socket.assigns.available.pallets, &(&1.id == pallet_id)) ||
            Manufacturing.get_pallet!(organization_id, pallet_id)

        {:noreply,
         socket
         |> add_selection(:pallet, pallet)
         |> assign(:scan_notice, {:ok, unit_code(pallet), "added to this consignment"})}

      :error ->
        {:noreply, socket}
    end
  end

  defp seed_dispatch_unit(socket, %{"pallet_id" => id}) do
    seed_dispatch_unit(socket, :pallet, id)
  end

  defp seed_dispatch_unit(socket, %{"shipper_id" => id}) do
    seed_dispatch_unit(socket, :shipper, id)
  end

  defp seed_dispatch_unit(socket, _params), do: socket

  defp seed_dispatch_unit(%{assigns: %{selections: [_ | _]}} = socket, _type, _id), do: socket

  defp seed_dispatch_unit(socket, type, id) do
    with {:ok, parsed_id} <- integer_id(id),
         unit when not is_nil(unit) <-
           Enum.find(Map.fetch!(socket.assigns.available, unit_key(type)), &(&1.id == parsed_id)) do
      add_selection(socket, type, unit)
    else
      _ -> put_flash(socket, :error, "That SSCC is no longer available to ship.")
    end
  end

  defp unit_key(:pallet), do: :pallets
  defp unit_key(:shipper), do: :shippers

  defp dispatch_params(params), do: Map.take(params, ["pallet_id", "shipper_id", "return_to"])

  defp do_add_selection(socket, type, id) do
    case integer_id(id) do
      {:ok, unit_id} ->
        unit = find_unit(socket.assigns.available, type, unit_id)
        {:noreply, add_selection(socket, if(type == "pallet", do: :pallet, else: :shipper), unit)}

      :error ->
        {:noreply, socket}
    end
  end

  defp do_remove_selection(socket, key),
    do:
      {:noreply,
       assign(socket, :selections, Enum.reject(socket.assigns.selections, &(&1.key == key)))}

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
      crumb_parent="Shipments"
      crumb="New"
    >
      <.td_page_header
        title="New consignment"
        subtitle="Choose a route, then add whole pallets or free-standing shippers. Serials stay with the units you select."
      />

      <div class="td-recipe td-list-page td-pad td-stack" id="manufacturer-consignment">
        <.form
          for={@form}
          id="manufacturer-consignment-form"
          phx-change="validate"
        >
          <section class="td-card" id="consignment-route">
            <.td_card_header
              title="Route"
              subtitle="The destination GLN decides whether this is an own-site or external transfer."
            />
            <div class="td-card-body td-g2">
              <.td_input
                field={@form[:order_number]}
                label="Order reference"
                placeholder="Required for external destinations"
              />
              <.td_select
                field={@form[:origin_gln]}
                label="Ship from"
                prompt="Choose one of your sites"
                options={Enum.map(@origins, &{"#{&1.name} · #{&1.gln}", &1.gln})}
                required
              />
              <div :if={not @address_mode?} class="td-field is-wide">
                <.live_component
                  module={GlnSearchField}
                  id="destination-gln-search"
                  name="shipment[destination_gln]"
                  label="Destination GLN"
                  selected={@destination}
                  extra_results={@destination_candidates}
                  api_token={@gs1_api_key}
                  required
                />
              </div>
              <DestinationAddress.address_fields
                :if={@address_mode?}
                id="shipment-destination-address"
                form={@form}
                fields={@address_field_map}
              />
              <DestinationAddress.address_toggle
                id="shipment-address-toggle"
                address_mode={@address_mode?}
              />
              <div id="destination-resolution" class="td-field-slot">
                <%= cond do %>
                  <% @destination_result && @address_mode? -> %>
                    <.td_badge tone="warning" label={transfer_label("address")} />
                    <span class="td-hint">
                      PPB needs a destination GLN, so the shipping event will be recorded as blocked.
                    </span>
                  <% @destination_result -> %>
                    <.td_badge
                      tone="success"
                      label={transfer_label(@destination_result.transfer_kind)}
                    />
                    <span class="td-hint">
                      {@destination_result.company} · GLN {destination_gln(@destination_result)}
                    </span>
                  <% @destination_error -> %>
                    <.td_badge tone="danger" label="GLN could not be verified" />
                  <% true -> %>
                    <.td_badge tone="neutral" label="Destination not resolved" />
                <% end %>
              </div>
            </div>
          </section>
        </.form>

        <section class="td-card" id="consignment-stock">
          <.td_card_header
            title="Stock on this consignment"
            subtitle="Pallets are indivisible. A shipper on a pallet can only be added with its pallet."
          />
          <div class="td-card-body td-stack">
            <form
              id="manufacturer-consignment-scan-form"
              phx-submit="scan"
              phx-hook=".ConsignmentScan"
              autocomplete="off"
            >
              <label for="manufacturer-consignment-scan-input" class="td-field-label">
                Scan or type a pallet or shipper SSCC
              </label>
              <div class="mt-2 flex gap-2">
                <input
                  id="manufacturer-consignment-scan-input"
                  name="scan[code]"
                  type="text"
                  class="thamani-input"
                  placeholder="Scan a GS1 AI(00) or an 18-digit SSCC"
                />
                <.td_button id="consignment-scan-submit" type="submit" label="Add" />
              </div>
              <script :type={Phoenix.LiveView.ColocatedHook} name=".ConsignmentScan">
                export default {
                  mounted() {
                    this.el.querySelector("input").focus()
                    this.handleEvent("consignment:scanned", () => {
                      this.el.querySelector("input").value = ""
                    })
                  }
                }
              </script>
            </form>

            <div id="consignment-scan-notice" role="status" aria-live="polite">
              <%= case @scan_notice do %>
                <% {:ok, code, message} -> %>
                  <p class="td-ban is-success"><span class="td-mono">{code}</span> {message}</p>
                <% {:pallet, code, pallet_id, message} -> %>
                  <p class="td-ban is-warning">
                    <span class="td-mono">{code}</span> {message}
                    <.td_button
                      id={"consignment-add-pallet-#{pallet_id}"}
                      label="Add pallet"
                      phx-click="add_pallet"
                      phx-value-id={pallet_id}
                    />
                  </p>
                <% {:error, code, message} -> %>
                  <p class="td-ban is-danger"><span class="td-mono">{code}</span> {message}</p>
                <% nil -> %>
              <% end %>
            </div>

            <div class="td-segmented" role="group" aria-label="Available stock">
              <.td_button
                id="stock-tab-pallets"
                label="Pallets"
                variant={if(@stock_tab == :pallets, do: "primary", else: "secondary")}
                phx-click="set_stock_tab"
                phx-value-tab="pallets"
              />
              <.td_button
                id="stock-tab-shippers"
                label="Shippers"
                variant={if(@stock_tab == :shippers, do: "primary", else: "secondary")}
                phx-click="set_stock_tab"
                phx-value-tab="shippers"
              />
            </div>

            <div id="consignment-available" class="td-stack">
              <%= if @stock_tab == :pallets do %>
                <%= for pallet <- @available.pallets do %>
                  <div id={"available-pallet-#{pallet.id}"} class="td-rowline">
                    <div>
                      <span class="td-mono">{pallet.code}</span>
                      <span class="td-hint">{batch_labels(pallet.shipper_ssccs)}</span>
                    </div>
                    <.td_button
                      id={"add-stock-pallet-#{pallet.id}"}
                      label="Add pallet"
                      phx-click="add_selection"
                      phx-value-type="pallet"
                      phx-value-id={pallet.id}
                    />
                  </div>
                <% end %>
                <p :if={@available.pallets == []} class="td-hint">No pallets are available.</p>
              <% else %>
                <%= for shipper <- @available.shippers do %>
                  <div id={"available-shipper-#{shipper.id}"} class="td-rowline">
                    <div>
                      <span class="td-mono">{shipper.code}</span>
                      <span class="td-hint">{batch_labels([shipper])}</span>
                    </div>
                    <.td_button
                      id={"add-stock-shipper-#{shipper.id}"}
                      label="Add shipper"
                      phx-click="add_selection"
                      phx-value-type="shipper"
                      phx-value-id={shipper.id}
                    />
                  </div>
                <% end %>
                <p :if={@available.shippers == []} class="td-hint">
                  No free-standing shippers are available.
                </p>
              <% end %>
            </div>

            <form id="consignment-batch-form" phx-submit="add_batch" class="td-rowline">
              <label class="td-field" for="consignment-batch-id">
                <span class="td-field-label">Add a whole batch</span>
                <select
                  id="consignment-batch-id"
                  name="shipment[batch_id]"
                  class="thamani-input"
                >
                  <option value="">Choose a batch</option>
                  <option :for={{batch, product} <- @batches} value={batch.id}>
                    {product.name} · {batch.batch_no}
                  </option>
                </select>
              </label>
              <.td_button id="consignment-add-batch" type="submit" label="Add batch" />
            </form>

            <%= if @batch_feedback do %>
              <p id="consignment-batch-feedback" class="td-hint">
                Added {@batch_feedback.shippers} shippers and {@batch_feedback.pallets} pallets. {@batch_feedback.unavailable} units were not available.
              </p>
              <div :for={pallet <- @batch_feedback.conflicts} id={"batch-conflict-#{pallet.id}"}>
                <p class="td-ban is-warning">
                  Mixed pallet {pallet.code} contains this batch and {batch_labels(
                    pallet.shipper_ssccs
                  )}. It is not added automatically.
                  <.td_button
                    id={"add-conflict-pallet-#{pallet.id}"}
                    label="Add whole pallet"
                    phx-click="add_pallet"
                    phx-value-id={pallet.id}
                  />
                </p>
              </div>
            <% end %>
          </div>
        </section>

        <section class="td-card" id="consignment-selection">
          <.td_card_header
            title="Selected units"
            subtitle={"#{pallet_count(@selections)} pallets · #{shipper_count(@selections)} shippers · #{unit_count(@selections)} units"}
          />
          <div id="consignment-selected" class="td-pad td-stack">
            <p :if={@selections == []} class="td-hint">No units selected yet.</p>
            <%= for selection <- @selections do %>
              <div id={selection.key} class="td-rowline">
                <div>
                  <span class="td-mono">{unit_code(selection.unit)}</span>
                  <span class="td-hint">{selection_label(selection)}</span>
                </div>
                <.td_button
                  id={"remove-#{selection.key}"}
                  variant="secondary"
                  label="Remove"
                  phx-click="remove_selection"
                  phx-value-key={selection.key}
                />
              </div>
            <% end %>
          </div>
        </section>

        <section class="td-card" id="consignment-summary">
          <.td_card_header
            title="Consignment summary"
            subtitle="Totals by product, batch and expiry."
          />
          <div class="td-pad td-stack">
            <div
              :for={warning <- batch_warnings(@selections, @current_scope.organization_id)}
              id={"batch-warning-#{warning.id}"}
              class="td-ban is-warning"
            >
              <span>{warning.label} is not complete yet: {Phoenix.Naming.humanize(warning.lifecycle)}.</span>
            </div>
            <table :if={@selections != []} class="td-rows">
              <thead>
                <tr>
                  <th>Product</th><th>Batch</th><th>Expiry</th><th class="is-num">Units</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={line <- summary_lines(@selections)} id={"summary-#{line.id}"}>
                  <td>{line.product}</td><td>{line.batch}</td><td>{line.expiry}</td>
                  <td class="is-num">{line.units}</td>
                </tr>
              </tbody>
            </table>
            <p :if={@selections == []} class="td-hint">Add stock to see the unit summary.</p>
          </div>
        </section>

        <div class="td-header-actions">
          <.td_button
            id="consignment-back"
            variant="secondary"
            label="Back"
            navigate={@return_to}
          />
          <.td_button
            id="confirm-dispatch"
            variant="primary"
            label="Confirm dispatch"
            phx-click="open_dispatch"
            disabled={not dispatch_ready?(assigns)}
            phx-disable-with="Preparing…"
          />
        </div>
      </div>

      <.td_modal
        :if={@confirming?}
        id="consignment-dispatch-modal"
        show
        title="Confirm dispatch"
        subtitle={
          if @address_mode?,
            do: "This destination has no GLN, so PPB is not sent a shipping event.",
            else: "This sends the EPCIS shipping event."
        }
        on_cancel={JS.push("cancel_dispatch")}
      >
        <:body>
          <p class="td-note">
            Dispatch {consignment_phrase(@selections)} to {@destination_result.company}?
          </p>
          <.form for={@form} id="consignment-dispatch-form" phx-submit="confirm_dispatch">
            <input
              :if={not @address_mode?}
              type="hidden"
              name="shipment[destination_gln]"
              value={destination_gln(@destination_result)}
            />
            <DestinationAddress.address_hidden
              :if={@address_mode?}
              form={@form}
              name="shipment"
              fields={@address_field_map}
            />
          </.form>
        </:body>
        <:footer>
          <.td_button label="Cancel" phx-click="cancel_dispatch" />
          <.td_button
            id="confirm-dispatch-submit"
            type="submit"
            form="consignment-dispatch-form"
            variant="primary"
            label="Confirm dispatch"
            phx-disable-with="Dispatching…"
          />
        </:footer>
      </.td_modal>
    </Layouts.manufacturer_shell>
    """
  end

  defp shipment_form(origin_gln),
    do:
      to_form(Manufacturing.change_shipment(%Shipment{}, %{origin_gln: origin_gln}),
        as: :shipment
      )

  defp string_params(params) do
    Map.new(params, fn {key, value} -> {key, value} end)
  end

  defp form_value(form, field) do
    value = form[field].value

    if is_binary(value) and String.trim(value) != "",
      do: value,
      else: nil
  end

  defp rebuild_form(form, shipment, attrs),
    do: to_form(rebuild_changeset(form, shipment, attrs), as: :shipment)

  defp rebuild_changeset(form, shipment, attrs) do
    address =
      @address_fields
      |> Map.values()
      |> Map.new(fn field ->
        key = Atom.to_string(field)
        {key, Map.get(attrs, key, form_value(form, field))}
      end)

    merged =
      Map.merge(address, %{
        "origin_gln" => Map.get(attrs, "origin_gln", form_value(form, :origin_gln)),
        "order_number" => Map.get(attrs, "order_number", form_value(form, :order_number)),
        "destination_gln" => Map.get(attrs, "destination_gln", form_value(form, :destination_gln))
      })

    merged =
      merged
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()

    shipment
    |> Manufacturing.change_shipment(merged)
  end

  defp destination_candidates(organization_id) do
    organization_id
    |> Manufacturing.dispatch_destination_candidates()
    |> Enum.map(&%{gln: &1.gln, company: &1.company, address: &1.address})
  end

  defp assign_address_result(socket) do
    form = socket.assigns.form

    complete? =
      Enum.all?(
        [:destination_company, :destination_address, :destination_city],
        &(form_value(form, &1) != nil)
      ) and not Keyword.has_key?(form.source.errors, :destination_contact_phone) and
        not Keyword.has_key?(form.source.errors, :destination_country)

    result =
      if complete?,
        do: %{
          company: form_value(form, :destination_company),
          address: form_value(form, :destination_address),
          gln: nil,
          transfer_kind: "address"
        }

    socket
    |> assign(:destination_result, result)
    |> assign(:destination_error, nil)
  end

  defp maybe_resolve_destination(socket, nil),
    do: socket |> assign(:destination_result, nil) |> assign(:destination_error, :unresolved)

  defp maybe_resolve_destination(socket, gln) when is_binary(gln) do
    organization_id = socket.assigns.current_scope.organization_id

    case Manufacturing.resolve_shipment_destination(organization_id, gln) do
      {:ok, result} ->
        socket |> assign(:destination_result, result) |> assign(:destination_error, nil)

      {:error, _reason} ->
        socket |> assign(:destination_result, nil) |> assign(:destination_error, :unresolved)
    end
  end

  defp load_units(organization_id), do: Manufacturing.list_dispatchable_units(organization_id)

  defp find_unit(%{pallets: pallets}, "pallet", id),
    do: Enum.find(pallets, &(&1.id == id))

  defp find_unit(%{shippers: shippers}, "shipper", id),
    do: Enum.find(shippers, &(&1.id == id))

  defp find_unit(_available, _type, _id), do: nil

  defp integer_id(id) when is_integer(id), do: {:ok, id}

  defp integer_id(id) when is_binary(id) do
    case Integer.parse(String.trim(id)) do
      {value, ""} -> {:ok, value}
      _ -> :error
    end
  end

  defp integer_id(_id), do: :error

  defp add_selection(socket, _type, nil), do: socket

  defp add_selection(socket, :pallet, pallet) do
    key = "pallet:#{pallet.id}"
    shippers = MapSet.new(Enum.map(pallet.shipper_ssccs || [], & &1.id))

    kept =
      Enum.reject(socket.assigns.selections, fn selection ->
        selection.key == key or
          (selection.type == :shipper and MapSet.member?(shippers, selection.id))
      end)

    selection = %{
      key: key,
      type: :pallet,
      id: pallet.id,
      unit: pallet,
      label: "Pallet · #{count_phrase(length(pallet.shipper_ssccs || []), "shipper")}"
    }

    assign(socket, :selections, kept ++ [selection])
  end

  defp add_selection(socket, :shipper, shipper) do
    key = "shipper:#{shipper.id}"

    if Enum.any?(socket.assigns.selections, &(&1.key == key)) do
      socket
    else
      selection = %{
        key: key,
        type: :shipper,
        id: shipper.id,
        unit: shipper,
        label: "Shipper · #{count_phrase(shipper.count_of_trade_items || 0, "unit")}"
      }

      assign(socket, :selections, socket.assigns.selections ++ [selection])
    end
  end

  defp add_batch(socket, batch_id) do
    organization_id = socket.assigns.current_scope.organization_id

    case integer_id(batch_id) do
      {:ok, id} ->
        case Manufacturing.dispatchable_units_for_batch(organization_id, id) do
          {:ok, result} ->
            socket =
              Enum.reduce(result.shippers, socket, &add_selection(&2, :shipper, &1))

            socket =
              Enum.reduce(result.pallets, socket, &add_selection(&2, :pallet, &1))

            {:noreply,
             assign(socket, :batch_feedback, %{
               shippers: length(result.shippers),
               pallets: length(result.pallets),
               unavailable: length(result.unavailable),
               conflicts: result.conflict_pallets
             })}

          {:error, _reason} ->
            {:noreply, put_flash(socket, :error, "That batch could not be found.")}
        end

      :error ->
        {:noreply, assign(socket, :batch_feedback, nil)}
    end
  end

  defp create_consignment(socket, params, mode) do
    scope = socket.assigns.current_scope
    organization_id = scope.organization_id

    attrs =
      params
      |> Map.drop(["batch_id"])
      |> string_params()
      |> Map.put_new("origin_gln", form_value(socket.assigns.form, :origin_gln))
      |> Map.put_new("order_number", form_value(socket.assigns.form, :order_number))

    if socket.assigns.destination_result do
      attrs =
        if socket.assigns.address_mode?,
          do:
            Map.merge(address_attrs(socket.assigns.form), Map.put(attrs, "destination_gln", "")),
          else:
            Map.put(
              attrs,
              "destination_gln",
              destination_gln(socket.assigns.destination_result)
            )

      selections = Enum.map(socket.assigns.selections, &{&1.type, &1.id})

      case Manufacturing.create_shipment(scope, organization_id, scope.user, attrs, selections) do
        {:ok, shipment} ->
          finish_consignment(socket, shipment, mode)

        {:error, %Ecto.Changeset{} = changeset} ->
          {:noreply,
           socket
           |> assign(:form, to_form(changeset, as: :shipment))
           |> put_flash(:error, changeset_error(changeset))}

        {:error, reason} ->
          {:noreply, put_flash(socket, :error, consignment_error(reason))}
      end
    else
      {:noreply,
       put_flash(
         socket,
         :error,
         if(socket.assigns.address_mode?,
           do: "Enter the destination company, address and town first.",
           else: "Resolve the destination GLN first."
         )
       )}
    end
  end

  defp finish_consignment(socket, shipment, :dispatch) do
    scope = socket.assigns.current_scope

    case Manufacturing.approve_shipment(scope, scope.organization_id, scope.user, shipment.id) do
      {:ok, _shipment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Shipment #{shipment.reference} dispatched.")
         |> push_navigate(to: ~p"/manufacturer/shipments/#{shipment.id}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, consignment_error(reason))}
    end
  end

  defp changeset_error(changeset) do
    Enum.map_join(changeset.errors, ". ", fn {field, {message, _}} ->
      "#{Phoenix.Naming.humanize(field)} #{message}"
    end)
  end

  defp consignment_error(:no_ssccs), do: "Select at least one unit."
  defp consignment_error(:partial_pallet), do: "A pallet cannot be split. Add the whole pallet."
  defp consignment_error(:destination_changed), do: "Review the destination and try again."

  defp consignment_error(:shipper_expired),
    do: "A selected unit has expired and cannot be dispatched."

  defp consignment_error({:ineligible, errors}) do
    if Enum.any?(errors, &match?({_unit, :shipper_expired}, &1)),
      do: consignment_error(:shipper_expired),
      else: "One of the selected units is no longer available."
  end

  defp consignment_error(_reason), do: "The consignment could not be saved."

  defp dispatch_ready?(%{assigns: assigns}), do: dispatch_ready?(assigns)

  defp dispatch_ready?(assigns),
    do:
      Map.get(assigns, :selections, []) != [] and
        not is_nil(Map.get(assigns, :destination_result))

  defp selection_label(%{type: :pallet} = selection), do: selection.label
  defp selection_label(_selection), do: "Standalone shipper"

  defp unit_code(%{code: code}) when is_binary(code), do: code
  defp unit_code(_unit), do: "—"

  defp count_phrase(1, noun), do: "1 #{noun}"
  defp count_phrase(count, noun), do: "#{count} #{noun}s"

  defp pallet_count(selections), do: Enum.count(selections, &(&1.type == :pallet))

  defp shipper_count(selections), do: Enum.count(selections, &(&1.type == :shipper))

  defp unit_count(selections) do
    selections
    |> Enum.flat_map(&selection_shippers/1)
    |> Enum.map(&(&1.count_of_trade_items || 0))
    |> Enum.sum()
  end

  defp selection_shippers(%{type: :pallet, unit: pallet}), do: pallet.shipper_ssccs || []
  defp selection_shippers(%{type: :shipper, unit: shipper}), do: [shipper]

  defp batch_labels(shippers) do
    shippers
    |> Enum.flat_map(&(&1.batches || []))
    |> Enum.map(fn batch ->
      [batch.product && batch.product.name, batch.batch_no]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.join(", ")
  end

  defp summary_lines(selections) do
    selections
    |> Enum.flat_map(&selection_shippers/1)
    |> Enum.flat_map(&shipper_summary_lines/1)
    |> Enum.reduce(%{}, fn line, acc ->
      Map.update(acc, line.id, line, fn existing ->
        %{existing | units: existing.units + line.units}
      end)
    end)
    |> Map.values()
    |> Enum.sort_by(&{&1.product, &1.batch})
  end

  defp shipper_summary_lines(shipper) do
    batches = shipper.batches || []
    units = shipper.count_of_trade_items || 0

    if batches == [] do
      [unbatched_summary_line(units)]
    else
      Enum.map(batches, &batch_summary_line(&1, units))
    end
  end

  defp unbatched_summary_line(units),
    do: %{id: "unbatched", product: "Unknown", batch: "—", expiry: "—", units: units}

  defp batch_summary_line(batch, units) do
    %{
      id: "#{batch.id}-#{expiry_key(batch.expiry_date)}",
      product: (batch.product && batch.product.name) || "Unknown",
      batch: batch.batch_no || "—",
      expiry: Date.to_iso8601(batch.expiry_date),
      units: units
    }
  end

  defp expiry_key(%Date{} = date), do: Date.to_iso8601(date)
  defp expiry_key(_date), do: "none"

  defp batch_warnings(selections, organization_id) do
    selections
    |> Enum.flat_map(&selection_shippers/1)
    |> Enum.flat_map(&(&1.batches || []))
    |> Enum.uniq_by(& &1.id)
    |> Enum.reject(&(&1.manufacturing_completed_at != nil))
    |> Enum.map(fn batch ->
      %{
        id: batch.id,
        label: "#{(batch.product && batch.product.name) || "Batch"} #{batch.batch_no}",
        lifecycle: Manufacturing.batch_lifecycle(organization_id, batch)
      }
    end)
    |> Enum.reject(&(&1.lifecycle == :completed))
  end

  defp destination_gln(result),
    do: Map.get(result, :gln) || Map.get(result, :owning_party_gln) || "—"

  defp address_attrs(form) do
    @address_fields
    |> Map.values()
    |> Map.new(&{Atom.to_string(&1), form_value(form, &1)})
  end

  defp transfer_label("own_site"), do: "Own site"
  defp transfer_label("address"), do: "Address · not reported to PPB"
  defp transfer_label("external"), do: "Registered (GS1)"
  defp transfer_label(_kind), do: "Destination"

  defp scan_reason(:unreadable), do: "could not be read"
  defp scan_reason(:not_found), do: "was not found"
  defp scan_reason(:unknown_shipper), do: "was not found"
  defp scan_reason(:shipper_not_completed), do: "is not packed"
  defp scan_reason(:shipper_blocked), do: "is blocked"
  defp scan_reason(:shipper_in_transit), do: "is already in transit"
  defp scan_reason(:on_shipment), do: "is already on a shipment"
  defp scan_reason(:empty_shipper), do: "has no units"
  defp scan_reason(:shipper_expired), do: "has expired"
  defp scan_reason(:already_claimed), do: "is in another packing session"
  defp scan_reason(:pallet_not_completed), do: "pallet is not complete"
  defp scan_reason(:pallet_empty), do: "pallet has no shippers"
  defp scan_reason(reason), do: "is not available (#{Phoenix.Naming.humanize(reason)})"

  defp consignment_phrase(selections),
    do:
      "#{pallet_count(selections)} pallets and #{shipper_count(selections)} shippers (#{unit_count(selections)} units)"
end
