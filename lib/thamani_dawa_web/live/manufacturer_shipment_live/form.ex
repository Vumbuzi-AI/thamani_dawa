defmodule ThamaniDawaWeb.ManufacturerShipmentLive.Form do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Shipment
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

  @page_size 50

  @views [
    {"all", "All"},
    {"batches", "Batches"},
    {"pallets", "Pallets"},
    {"shippers", "Shippers"}
  ]

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    origins = GlnLookup.search_origin(organization_id, "", 500)
    site_id = SiteScoping.default_site_id(socket.assigns.current_scope)

    origin_gln =
      Enum.find_value(origins, fn site -> site.id == site_id && site.gln end) ||
        Enum.find_value(origins, & &1.gln)

    {:ok,
     socket
     |> assign(:page_title, "New shipment")
     |> assign(:origins, origins)
     |> assign(:views, @views)
     |> assign(:view, "all")
     |> assign(:search, "")
     |> assign(:limit, @page_size)
     |> assign(:picker_open?, false)
     |> assign(:order_open?, false)
     |> assign(:selected, [])
     |> assign(:manual_party, nil)
     |> assign(:address_mode?, false)
     |> assign(:address_field_map, @address_fields)
     |> assign(:destination_candidates, destination_candidates(organization_id))
     |> assign(:customers, customers_with_gln(socket.assigns.current_scope))
     |> assign(:destination_result, nil)
     |> assign(:scan_notice, nil)
     |> assign(:confirming?, false)
     |> assign(:return_to, ~p"/manufacturer/shipments")
     |> assign(:gs1_api_key, ThamaniDawa.Organizations.gs1_api_key(organization_id))
     |> assign(:form, shipment_form(%{"origin_gln" => origin_gln}))
     |> load_units()}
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

  defp seed_dispatch_unit(socket, %{"pallet_id" => id}),
    do: seed_dispatch_unit(socket, "pallet", id)

  defp seed_dispatch_unit(socket, %{"shipper_id" => id}),
    do: seed_dispatch_unit(socket, "shipper", id)

  defp seed_dispatch_unit(socket, _params), do: socket

  defp seed_dispatch_unit(%{assigns: %{selected: [_ | _]}} = socket, _type, _id), do: socket

  defp seed_dispatch_unit(socket, type, id) do
    key = "#{type}:#{String.trim(to_string(id))}"
    socket = select_units(socket, [key])

    if key in socket.assigns.selected,
      do: socket,
      else: put_flash(socket, :error, "That SSCC is no longer available to ship.")
  end

  defp dispatch_params(params), do: Map.take(params, ["pallet_id", "shipper_id", "return_to"])

  def handle_event(event, params, socket) do
    permission =
      if event in ["open_dispatch", "confirm_dispatch"],
        do: :mfg_shipment_dispatch,
        else: :mfg_shipment_prepare

    if LiveAuthorization.can?(socket, permission),
      do: {:noreply, do_event(event, params, socket)},
      else: LiveAuthorization.deny(socket)
  end

  def handle_info({:gln_selected, "destination-gln-search", party}, socket) do
    {:noreply,
     socket
     |> assign(:manual_party, party)
     |> assign(:picker_open?, is_nil(party))
     |> refresh_destination()}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp do_event("set_view", %{"tab" => view}, socket)
       when view in ~w(all batches pallets shippers),
       do: socket |> assign(:view, view) |> assign(:limit, @page_size)

  defp do_event("search_units", %{"search" => search}, socket) do
    socket
    |> assign(:search, String.trim(to_string(search)))
    |> assign(:limit, @page_size)
  end

  defp do_event("show_more", _params, socket),
    do: assign(socket, :limit, socket.assigns.limit + @page_size)

  defp do_event("toggle_unit", %{"key" => key}, socket) do
    if key in socket.assigns.selected,
      do: deselect(socket, [key]),
      else: select_units(socket, [key])
  end

  defp do_event("toggle_group", %{"key" => group_key}, socket) do
    case Enum.find(groups(socket.assigns), &(&1.key == group_key)) do
      nil ->
        socket

      group ->
        keys = Enum.map(group.units, & &1.key)

        if Enum.all?(keys, &(&1 in socket.assigns.selected)),
          do: deselect(socket, keys),
          else: select_units(socket, keys)
    end
  end

  defp do_event("select_all", _params, socket) do
    assigns = socket.assigns
    keys = assigns |> visible_units() |> Enum.map(& &1.key)
    open = assigns |> selectable_units() |> Enum.map(& &1.key)

    if open == [],
      do: deselect(socket, keys),
      else: select_units(socket, keys)
  end

  defp do_event("open_picker", _params, socket), do: assign(socket, :picker_open?, true)
  defp do_event("close_picker", _params, socket), do: assign(socket, :picker_open?, false)

  defp do_event("select_customer", %{"customer_id" => id}, socket) do
    case Enum.find(socket.assigns.customers, &(to_string(&1.id) == id)) do
      nil ->
        socket |> assign(:manual_party, nil) |> refresh_destination()

      customer ->
        party = %{gln: customer.gln, company: customer.name, address: customer.address}

        socket
        |> assign(:manual_party, party)
        |> assign(:picker_open?, false)
        |> refresh_destination()
    end
  end

  defp do_event("open_order", _params, socket), do: assign(socket, :order_open?, true)

  defp do_event("clear_selection", _params, socket),
    do: socket |> assign(:selected, []) |> refresh_destination()

  defp do_event("scan", %{"search" => code}, socket), do: scan(socket, String.trim(code))

  defp do_event("toggle_address_destination", _params, socket) do
    socket
    |> assign(:address_mode?, not socket.assigns.address_mode?)
    |> assign(:manual_party, nil)
    |> assign(:form, rebuild_form(socket.assigns.form, blank_address()))
    |> refresh_destination()
  end

  defp do_event("validate", %{"shipment" => params}, socket) do
    socket = assign(socket, :form, rebuild_form(socket.assigns.form, params))
    origin = form_value(socket.assigns.form, :origin_gln)

    socket
    |> assign(
      :selected,
      Enum.filter(socket.assigns.selected, fn key ->
        unit = find_unit(socket.assigns, key)
        unit && origin_match?(unit, origin)
      end)
    )
    |> refresh_destination()
  end

  defp do_event("open_dispatch", _params, socket) do
    if dispatch_ready?(socket.assigns),
      do: assign(socket, :confirming?, true),
      else: socket
  end

  defp do_event("cancel_dispatch", _params, socket), do: assign(socket, :confirming?, false)

  defp do_event("confirm_dispatch", _params, socket) do
    if dispatch_ready?(socket.assigns),
      do: dispatch(socket),
      else: assign(socket, :confirming?, false)
  end

  defp do_event(_event, _params, socket), do: socket

  defp scan(socket, code) do
    organization_id = socket.assigns.current_scope.organization_id

    case Manufacturing.dispatch_unit_by_code(organization_id, code) do
      {:ok, {type, unit}} ->
        key = "#{type}:#{unit.id}"
        socket = ensure_unit(socket, key)

        case find_unit(socket.assigns, key) do
          nil ->
            assign(socket, :scan_notice, {:error, unit.code, "is not available to dispatch"})

          found ->
            case block_reason(found, socket.assigns) do
              nil ->
                socket
                |> assign(:search, "")
                |> select_units([key])
                |> assign(:scan_notice, {:ok, found.code, "added"})
                |> push_event("shipment:scanned", %{})

              reason ->
                assign(socket, :scan_notice, {:error, found.code, String.downcase(reason)})
            end
        end

      {:error, {:on_pallet, pallet}} ->
        assign(
          socket,
          :scan_notice,
          {:error, to_string(code), "is on pallet #{pallet.code}. Scan or tick the pallet"}
        )

      {:error, :unreadable} ->
        pick_single_match(socket, code)

      {:error, reason} ->
        assign(socket, :scan_notice, {:error, to_string(code), scan_reason(reason)})
    end
  end

  defp pick_single_match(socket, code) do
    socket = assign(socket, :search, code)

    case Enum.reject(visible_units(socket.assigns), &(&1.key in socket.assigns.selected)) do
      [unit] ->
        case block_reason(unit, socket.assigns) do
          nil ->
            socket
            |> assign(:search, "")
            |> select_units([unit.key])
            |> assign(:scan_notice, {:ok, unit.code, "added"})
            |> push_event("shipment:scanned", %{})

          reason ->
            assign(socket, :scan_notice, {:error, unit.code, String.downcase(reason)})
        end

      _many ->
        assign(socket, :scan_notice, nil)
    end
  end

  defp ensure_unit(socket, key) do
    if find_unit(socket.assigns, key), do: socket, else: load_units(socket)
  end

  defp select_units(socket, keys) do
    socket =
      Enum.reduce(keys, socket, fn key, acc ->
        unit = find_unit(acc.assigns, key)

        if unit && key not in acc.assigns.selected && is_nil(block_reason(unit, acc.assigns)),
          do: assign(acc, :selected, acc.assigns.selected ++ [key]),
          else: acc
      end)

    socket
    |> prefill_order_number()
    |> refresh_destination()
  end

  defp deselect(socket, keys) do
    socket
    |> assign(:selected, Enum.reject(socket.assigns.selected, &(&1 in keys)))
    |> refresh_destination()
  end

  defp prefill_order_number(socket) do
    current = form_value(socket.assigns.form, :order_number)

    order_number =
      socket.assigns
      |> selected_units()
      |> Enum.find_value(&present(&1.order_number))

    if is_nil(current) and order_number,
      do:
        assign(
          socket,
          :form,
          rebuild_form(socket.assigns.form, %{"order_number" => order_number})
        ),
      else: socket
  end

  defp dispatch(socket) do
    scope = socket.assigns.current_scope
    organization_id = scope.organization_id
    form = socket.assigns.form

    destination_attrs =
      case destination(socket.assigns) do
        {:address, _result} -> Map.put(address_attrs(form), "destination_gln", "")
        {_source, result} -> %{"destination_gln" => result.gln}
      end

    attrs =
      Map.merge(destination_attrs, %{
        "origin_gln" => form_value(form, :origin_gln),
        "order_number" => form_value(form, :order_number)
      })

    selections =
      socket.assigns
      |> selected_units()
      |> Enum.map(&{&1.type, &1.id})

    with {:ok, shipment} <-
           Manufacturing.create_shipment(scope, organization_id, scope.user, attrs, selections),
         {:ok, dispatched} <-
           Manufacturing.approve_shipment(scope, organization_id, scope.user, shipment.id) do
      socket
      |> put_flash(:info, "Dispatched to #{Shipment.destination_label(dispatched)}.")
      |> push_navigate(to: ~p"/manufacturer/shipments/#{dispatched.id}")
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        socket
        |> assign(:confirming?, false)
        |> put_flash(:error, changeset_error(changeset))

      {:error, reason} ->
        socket
        |> assign(:confirming?, false)
        |> put_flash(:error, dispatch_error(reason))
        |> load_units()
    end
  end

  defp load_units(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    available = Manufacturing.list_dispatchable_units(organization_id)

    units =
      Enum.map(available.pallets, &pallet_unit/1) ++
        Enum.map(available.shippers, &shipper_unit/1)

    keys = MapSet.new(units, & &1.key)

    socket
    |> assign(:units, units)
    |> assign(:selected, Enum.filter(Map.get(socket.assigns, :selected, []), &(&1 in keys)))
    |> refresh_destination()
  end

  defp pallet_unit(pallet) do
    shippers = pallet.shipper_ssccs || []
    batches = shippers |> Enum.flat_map(&(&1.batches || [])) |> Enum.uniq_by(& &1.id)

    %{
      key: "pallet:#{pallet.id}",
      dom_id: "pallet-#{pallet.id}",
      type: :pallet,
      id: pallet.id,
      code: pallet.code,
      batches: batches,
      batch_key: batch_key(batches),
      from_gln: present(pallet.from_gln),
      to_gln: present(pallet.to_gln),
      to_name: present(pallet.to_company_name),
      order_number: pallet.order_number,
      shipper_count: length(shippers),
      shipper_codes: Enum.map(shippers, & &1.code),
      packs: shippers |> Enum.map(&(&1.count_of_trade_items || 0)) |> Enum.sum()
    }
  end

  defp shipper_unit(shipper) do
    batches = shipper.batches || []

    %{
      key: "shipper:#{shipper.id}",
      dom_id: "shipper-#{shipper.id}",
      type: :shipper,
      id: shipper.id,
      code: shipper.code,
      batches: batches,
      batch_key: batch_key(batches),
      from_gln: present(shipper.from_gln),
      to_gln: present(shipper.to_gln),
      to_name: present(shipper.to_company_name),
      order_number: shipper.order_number,
      shipper_count: 1,
      shipper_codes: [],
      packs: shipper.count_of_trade_items || 0
    }
  end

  defp batch_key([]), do: "none"
  defp batch_key(batches), do: batches |> Enum.map(& &1.id) |> Enum.sort() |> Enum.join(",")

  defp find_unit(assigns, key), do: Enum.find(assigns.units, &(&1.key == key))

  defp selected_units(assigns),
    do: Enum.flat_map(assigns.selected, &List.wrap(find_unit(assigns, &1)))

  defp selectable_units(assigns) do
    assigns
    |> visible_units()
    |> Enum.filter(&(&1.key not in assigns.selected and is_nil(block_reason(&1, assigns))))
  end

  defp unit_destination(assigns),
    do: assigns |> selected_units() |> Enum.find(& &1.to_gln)

  defp locked_gln(assigns) do
    case unit_destination(assigns) do
      %{to_gln: gln} -> gln
      nil -> assigns.manual_party && party_gln(assigns.manual_party)
    end
  end

  defp block_reason(unit, assigns) do
    gln = locked_gln(assigns)

    cond do
      unit.key in assigns.selected -> nil
      not origin_match?(unit, form_value(assigns.form, :origin_gln)) -> "Packed at another site"
      unit.to_gln && gln && unit.to_gln != gln -> "Other destination: ship separately"
      unit.to_gln && assigns.address_mode? -> "Has a GLN destination: ship separately"
      true -> nil
    end
  end

  defp destination(assigns) do
    cond do
      unit = unit_destination(assigns) ->
        {:unit, assigns.destination_result || %{gln: unit.to_gln, company: unit.to_name}}

      assigns.address_mode? && assigns.destination_result ->
        {:address, assigns.destination_result}

      assigns.manual_party && assigns.destination_result ->
        {:search, assigns.destination_result}

      true ->
        nil
    end
  end

  defp refresh_destination(socket) do
    assigns = socket.assigns

    result =
      cond do
        Map.get(assigns, :units) == nil -> nil
        unit = unit_destination(assigns) -> resolve(socket, unit.to_gln, unit.to_name)
        assigns.address_mode? -> address_result(assigns.form)
        assigns.manual_party -> resolve(socket, party_gln(assigns.manual_party), nil)
        true -> nil
      end

    assign(socket, :destination_result, result)
  end

  defp resolve(_socket, nil, _fallback_name), do: nil

  defp resolve(socket, gln, fallback_name) do
    organization_id = socket.assigns.current_scope.organization_id

    case Manufacturing.resolve_shipment_destination(organization_id, gln) do
      {:ok, result} -> Map.put(result, :gln, gln)
      {:error, _reason} -> %{gln: gln, company: fallback_name || gln, transfer_kind: nil}
    end
  end

  defp address_result(form) do
    complete? =
      Enum.all?(
        [:destination_company, :destination_address, :destination_city],
        &(form_value(form, &1) != nil)
      )

    if complete?,
      do: %{
        gln: nil,
        company: form_value(form, :destination_company),
        address: form_value(form, :destination_address),
        transfer_kind: "address"
      }
  end

  defp party_gln(party), do: Map.get(party, :gln) || Map.get(party, :owning_party_gln)

  defp dispatch_ready?(assigns) do
    destination = destination(assigns)

    assigns.selected != [] and destination != nil and
      not (order_required?(destination) and is_nil(form_value(assigns.form, :order_number))) and
      form_value(assigns.form, :origin_gln) != nil
  end

  defp order_required?({_source, %{transfer_kind: "external"}}), do: true
  defp order_required?(_destination), do: false

  defp visible_units(assigns) do
    origin = form_value(assigns.form, :origin_gln)

    assigns.units
    |> Enum.filter(&origin_match?(&1, origin))
    |> Enum.filter(&view_match?(&1, assigns.view))
    |> Enum.filter(&search_match?(&1, assigns.search))
  end

  defp origin_match?(%{from_gln: nil}, _origin), do: true
  defp origin_match?(_unit, nil), do: true
  defp origin_match?(%{from_gln: gln}, origin), do: gln == origin

  defp view_match?(%{type: :pallet}, "pallets"), do: true
  defp view_match?(%{type: :shipper}, "shippers"), do: true
  defp view_match?(_unit, view), do: view in ["all", "batches"]

  defp search_match?(_unit, ""), do: true

  defp search_match?(unit, search) do
    term = String.downcase(search)

    [unit.code, unit.to_name, unit.to_gln | unit.shipper_codes]
    |> Enum.concat(Enum.flat_map(unit.batches, &[&1.batch_no, &1.gtin, product_name(&1)]))
    |> Enum.any?(&(is_binary(&1) and String.contains?(String.downcase(&1), term)))
  end

  defp groups(assigns) do
    assigns
    |> visible_units()
    |> Enum.group_by(&{&1.batch_key, &1.to_gln})
    |> Enum.map(fn {{batch, gln}, units} ->
      first = hd(units)

      %{
        key: "#{batch}|#{gln}",
        dom_id: "group-#{String.replace(batch, ",", "-")}-#{gln || "none"}",
        batches: first.batches,
        to_gln: gln,
        to_name: first.to_name,
        units: units,
        pallets: Enum.count(units, &(&1.type == :pallet)),
        shippers: Enum.count(units, &(&1.type == :shipper)),
        packs: units |> Enum.map(& &1.packs) |> Enum.sum()
      }
    end)
    |> Enum.sort_by(&{batch_label(&1.batches), &1.to_name || "~"})
  end

  defp group_reason(group, assigns) do
    if Enum.any?(group.units, &(&1.key in assigns.selected)),
      do: nil,
      else: group.units |> hd() |> block_reason(assigns)
  end

  def render(assigns) do
    assigns =
      assigns
      |> assign(:visible, visible_units(assigns))
      |> assign(
        :unit_rows,
        assigns
        |> visible_units()
        |> Enum.take(assigns.limit)
        |> Enum.map(&{&1, block_reason(&1, assigns)})
      )
      |> assign(:group_rows, Enum.map(groups(assigns), &{&1, group_reason(&1, assigns)}))
      |> assign(:chosen, selected_units(assigns))
      |> assign(:page_size, @page_size)
      |> assign(:all_picked?, assigns.selected != [] and selectable_units(assigns) == [])
      |> assign(:destination, destination(assigns))
      |> assign(:unit_dest?, unit_destination(assigns) != nil)
      |> assign(:ready?, dispatch_ready?(assigns))

    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
      crumb_parent="Shipments"
      crumb="New"
    >
      <.td_back_link
        id="new-shipment-back"
        to={@return_to}
        label={ReturnTo.label(@return_to, "Back to Shipments")}
      />

      <.td_page_header
        title="New shipment"
        subtitle="Scan, search or tick the pallets and shippers that are leaving, then dispatch. The destination comes from the first unit."
      />

      <div
        class="td-new-shipment grid items-start gap-5 p-5 lg:grid-cols-[minmax(0,1fr)_340px]"
        id="manufacturer-new-shipment"
      >
        <section class="td-card min-w-0" id="shipment-units">
          <form
            id="shipment-scan-form"
            class="border-b border-td-hairline p-4"
            phx-change="search_units"
            phx-submit="scan"
            phx-hook=".ShipmentScan"
            autocomplete="off"
          >
            <input
              id="shipment-scan-input"
              name="search"
              type="search"
              value={@search}
              class="thamani-input w-full"
              placeholder="Scan an SSCC, or search batch, product or destination"
              aria-label="Scan or search units"
              phx-debounce="150"
            />
            <script :type={Phoenix.LiveView.ColocatedHook} name=".ShipmentScan">
              export default {
                mounted() {
                  this.el.querySelector("input").focus()
                  this.handleEvent("shipment:scanned", () => {
                    const input = this.el.querySelector("input")
                    input.value = ""
                    input.focus()
                  })
                }
              }
            </script>
          </form>
          <div class="flex flex-wrap items-center justify-between gap-2 border-b border-td-hairline px-4 py-3">
            <.td_segmented>
              <.td_segment
                :for={{value, label} <- @views}
                id={"shipment-view-#{value}"}
                label={label}
                active={@view == value}
                aria-pressed={to_string(@view == value)}
                phx-click="set_view"
                phx-value-tab={value}
              />
            </.td_segmented>
            <div class="flex items-center gap-3">
              <span class="td-hint" id="shipment-unit-count">
                {number(length(@visible))} not yet shipped
              </span>
              <span
                :if={@chosen != []}
                id="shipment-selected-count"
                class="flex items-center gap-2 rounded-td-badge bg-td-accent-tint py-1 pl-3 pr-1 text-sm"
              >
                {number(length(@chosen))} selected
                <.td_button
                  id="shipment-clear-selection"
                  label="Clear"
                  phx-click="clear_selection"
                />
              </span>
            </div>
          </div>

          <div id="shipment-scan-notice" role="status" aria-live="polite">
            <%= case @scan_notice do %>
              <% {:ok, code, message} -> %>
                <p class="td-ban is-success mx-4 mt-3">
                  <span class="td-mono">{code}</span> {message}
                </p>
              <% {:error, code, message} -> %>
                <p class="td-ban is-danger mx-4 mt-3">
                  <span class="td-mono">{code}</span> {message}
                </p>
              <% nil -> %>
            <% end %>
          </div>

          <div class="overflow-x-auto">
            <%= if @view == "batches" do %>
              <table class="td-rows" id="shipment-batch-groups">
                <thead>
                  <tr>
                    <th class="w-11"></th>
                    <th>Batch</th>
                    <th>Remaining</th>
                    <th class="is-num">Packs</th>
                    <th>Destination</th>
                  </tr>
                </thead>
                <tbody>
                  <tr
                    :for={{group, reason} <- @group_rows}
                    id={group.dom_id}
                    class={[
                      Enum.all?(group.units, &(&1.key in @selected)) && "bg-td-accent-tint",
                      reason && "opacity-50"
                    ]}
                  >
                    <td>
                      <input
                        type="checkbox"
                        id={"#{group.dom_id}-check"}
                        class="size-[18px] accent-td-accent"
                        checked={Enum.all?(group.units, &(&1.key in @selected))}
                        disabled={reason != nil}
                        phx-click="toggle_group"
                        phx-value-key={group.key}
                        aria-label={"Select #{batch_label(group.batches)}"}
                      />
                    </td>
                    <td>
                      <div class="font-medium">{batch_label(group.batches)}</div>
                      <div class="td-hint">{batch_detail(group.batches)}</div>
                    </td>
                    <td>
                      {count_phrase(group.pallets, "pallet")}, {count_phrase(
                        group.shippers,
                        "shipper"
                      )}
                    </td>
                    <td class="is-num">{group.packs}</td>
                    <td>
                      <.destination_cell
                        to_gln={group.to_gln}
                        to_name={group.to_name}
                        reason={reason}
                      />
                    </td>
                  </tr>
                  <tr :if={@visible == []} id="shipment-batch-groups-empty">
                    <td colspan="5" class="text-td-ink-2">Nothing matches.</td>
                  </tr>
                </tbody>
              </table>
            <% else %>
              <table class="td-rows" id="shipment-unit-table">
                <thead>
                  <tr>
                    <th class="w-11">
                      <input
                        type="checkbox"
                        id="shipment-select-all"
                        class="size-[18px] accent-td-accent"
                        checked={@all_picked?}
                        disabled={@visible == []}
                        phx-click="select_all"
                        aria-label="Select every unit shown for this destination"
                      />
                    </th>
                    <th>Unit</th>
                    <th>Batch</th>
                    <th>Contents</th>
                    <th>Destination</th>
                  </tr>
                </thead>
                <tbody>
                  <tr
                    :for={{unit, reason} <- @unit_rows}
                    id={"unit-#{unit.dom_id}"}
                    class={[
                      unit.key in @selected && "bg-td-accent-tint",
                      reason && "opacity-50"
                    ]}
                  >
                    <td>
                      <input
                        type="checkbox"
                        id={"unit-#{unit.dom_id}-check"}
                        class="size-[18px] accent-td-accent"
                        checked={unit.key in @selected}
                        disabled={reason != nil}
                        phx-click="toggle_unit"
                        phx-value-key={unit.key}
                        aria-label={"Select #{unit.code}"}
                      />
                    </td>
                    <td>
                      <div class="td-mono">{unit.code}</div>
                      <div class="td-hint">{type_label(unit.type)}</div>
                    </td>
                    <td>
                      <div>{batch_label(unit.batches)}</div>
                      <div class="td-hint">{batch_expiry(unit.batches)}</div>
                    </td>
                    <td class="text-td-ink-2">{contents(unit)}</td>
                    <td>
                      <.destination_cell
                        to_gln={unit.to_gln}
                        to_name={unit.to_name}
                        reason={reason}
                      />
                    </td>
                  </tr>
                  <tr :if={@visible == []} id="shipment-unit-table-empty">
                    <td colspan="5" class="text-td-ink-2">
                      {if(@units == [],
                        do: "No packed pallets or shippers are waiting to ship.",
                        else: "Nothing matches."
                      )}
                    </td>
                  </tr>
                </tbody>
              </table>
              <div
                :if={length(@visible) > @limit}
                id="shipment-show-more"
                class="flex items-center justify-between gap-3 border-t border-td-hairline px-4 py-3"
              >
                <span class="td-hint">Showing {number(@limit)} of {number(length(@visible))}</span>
                <.td_button
                  id="shipment-show-more-button"
                  label={"Show #{number(min(@page_size, length(@visible) - @limit))} more"}
                  phx-click="show_more"
                />
              </div>
            <% end %>
          </div>
        </section>

        <aside class="td-card td-ship-rail lg:sticky lg:top-4" id="shipment-summary">
          <.form
            for={@form}
            id="shipment-summary-form"
            phx-change="validate"
            phx-submit="open_dispatch"
          >
            <input type="hidden" name={@form[:origin_gln].name} value={@form[:origin_gln].value} />

            <section class="td-ship-rail-sec" id="summary-headline">
              <%= if @chosen == [] do %>
                <p class="m-0 text-td-ink-2" id="summary-empty">
                  Scan or tick the units that are leaving.
                </p>
              <% else %>
                <div>
                  <div class="text-[18px] font-medium" id="summary-counts">
                    {count_phrase(pallet_total(@chosen), "pallet")} · {count_phrase(
                      shipper_total(@chosen),
                      "shipper"
                    )} · {number(pack_total(@chosen))} packs
                  </div>
                  <div class="td-ship-rail-muted" id="summary-batch">
                    {batch_label(chosen_batches(@chosen))}
                  </div>
                </div>
              <% end %>
            </section>

            <section class="td-ship-rail-sec" id="summary-route">
              <div class="td-ship-rail-line" id="summary-origin">
                <span class="td-ship-rail-key">From</span>
                <span class="min-w-0 truncate">{origin_name(@origins, @form)}</span>
              </div>

              <div class="td-ship-rail-line" id="summary-destination">
                <span class="td-ship-rail-key">To</span>
                <div class="min-w-0 flex-1">
                  <%= case @destination do %>
                    <% {source, result} -> %>
                      <div class="font-medium">{result.company}</div>
                      <div :if={result.gln} class="td-ship-rail-muted td-mono">{result.gln}</div>
                      <div :if={is_nil(result.gln)} class="td-ship-rail-muted">
                        No GLN, so TNT gets no shipping event
                      </div>
                      <div :if={source == :unit} class="td-ship-rail-muted">From the first unit</div>
                    <% nil -> %>
                      <span class="text-td-ink-3">Set by the first unit</span>
                  <% end %>
                </div>
                <button
                  :if={not @unit_dest? and not @picker_open?}
                  type="button"
                  id="summary-choose-destination"
                  class="td-link text-sm"
                  phx-click="open_picker"
                >
                  {if(@destination, do: "Change", else: "Choose")}
                </button>
              </div>

              <div
                :if={@picker_open? and not @unit_dest?}
                id="summary-destination-picker"
                class="flex flex-col gap-2"
              >
                <div>
                  <.input
                    id="manufacturer-shipment-customer"
                    name="customer_id"
                    type="select"
                    label="Customer"
                    prompt="Choose a saved customer"
                    value={selected_customer_id(@customers, @manual_party)}
                    options={Enum.map(@customers, &{"#{&1.name} · #{&1.gln}", &1.id})}
                    phx-change="select_customer"
                  />
                  <p class="mt-2 text-xs text-thamani-pewter">
                    Missing someone? <.link
                      navigate={~p"/manufacturer/customers/new"}
                      class="font-semibold text-thamani-forest hover:underline"
                    >Add and verify a customer</.link>.
                  </p>
                  <div class="hidden" aria-hidden="true">
                    <.live_component
                      module={GlnSearchField}
                      id="destination-gln-search"
                      name="shipment[destination_gln]"
                      label="Destination GLN"
                      selected={@manual_party}
                      extra_results={@destination_candidates}
                      api_token={@gs1_api_key}
                    />
                  </div>
                </div>
                <div class="flex items-center justify-between gap-2">
                  <p class="td-note">A destination GLN is required.</p>
                  <button
                    type="button"
                    id="summary-close-picker"
                    class="td-link text-sm"
                    phx-click="close_picker"
                  >
                    Done
                  </button>
                </div>
              </div>

              <%= cond do %>
                <% order_required?(@destination) or @order_open? -> %>
                  <.td_input
                    field={@form[:order_number]}
                    label={
                      if(order_required?(@destination),
                        do: "Order reference (required)",
                        else: "Order reference"
                      )
                    }
                  />
                <% @chosen != [] -> %>
                  <button
                    type="button"
                    id="summary-add-order"
                    class="td-link self-start text-sm"
                    phx-click="open_order"
                  >
                    Add order reference
                  </button>
                <% true -> %>
              <% end %>
            </section>

            <section class="td-ship-rail-sec">
              <.td_button
                id="open-dispatch"
                type="submit"
                variant="primary"
                size="lg"
                label={dispatch_label(@chosen)}
                disabled={not @ready?}
              />
              <button
                :if={@chosen != []}
                type="button"
                id="clear-selection"
                class="td-link self-center text-sm"
                phx-click="clear_selection"
              >
                Clear selection
              </button>
            </section>
          </.form>
        </aside>
      </div>

      <.td_modal
        :if={@confirming? and @destination != nil}
        id="shipment-dispatch-modal"
        show
        title={"Dispatch #{count_phrase(length(@chosen), "unit")} to #{elem(@destination, 1).company}?"}
        subtitle={
          if(elem(@destination, 1).gln,
            do:
              "This creates the shipment and sends the EPCIS shipping event to TNT. Units can't be added afterwards.",
            else:
              "This destination has no GLN, so TNT is not sent a shipping event. Units can't be added afterwards."
          )
        }
        on_cancel={JS.push("cancel_dispatch")}
      >
        <:body>
          <p class="td-note" id="shipment-dispatch-summary">
            {count_phrase(pallet_total(@chosen), "pallet")} and {count_phrase(
              shipper_total(@chosen),
              "shipper"
            )} · {number(pack_total(@chosen))} packs
          </p>
        </:body>
        <:footer>
          <.td_button label="Cancel" phx-click="cancel_dispatch" />
          <.td_button
            id="confirm-dispatch"
            variant="primary"
            label="Dispatch now"
            phx-click="confirm_dispatch"
            phx-disable-with="Dispatching…"
          />
        </:footer>
      </.td_modal>
    </Layouts.manufacturer_shell>
    """
  end

  attr :to_gln, :string, default: nil
  attr :to_name, :string, default: nil
  attr :reason, :string, default: nil

  defp destination_cell(assigns) do
    ~H"""
    <%= if @to_gln do %>
      <div>{@to_name || @to_gln}</div>
      <div :if={@to_name} class="td-hint td-mono">{@to_gln}</div>
    <% else %>
      <.td_badge tone="warning" label="No destination" />
    <% end %>
    <div :if={@reason} class="td-hint">{@reason}</div>
    """
  end

  defp shipment_form(attrs),
    do: to_form(Manufacturing.change_shipment(%Shipment{}, attrs), as: :shipment)

  defp rebuild_form(form, params) do
    fields = [:origin_gln, :order_number | Map.values(@address_fields)]

    current =
      Map.new(fields, fn field -> {Atom.to_string(field), form_value(form, field)} end)

    current
    |> Map.merge(Map.take(params, Enum.map(fields, &Atom.to_string/1)))
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
    |> shipment_form()
  end

  defp blank_address do
    @address_fields
    |> Map.values()
    |> Map.new(&{Atom.to_string(&1), nil})
    |> Map.put("destination_country", "KE")
  end

  defp address_attrs(form) do
    @address_fields
    |> Map.values()
    |> Map.new(&{Atom.to_string(&1), form_value(form, &1)})
  end

  defp form_value(form, field), do: present(form[field].value)

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_value), do: nil

  defp destination_candidates(organization_id) do
    organization_id
    |> Manufacturing.dispatch_destination_candidates()
    |> Enum.map(&%{gln: &1.gln, company: &1.company, address: &1.address})
  end

  defp selected_customer_id(customers, party) do
    gln = party && party_gln(party)

    case Enum.find(customers, &(&1.gln == gln)) do
      nil -> nil
      customer -> customer.id
    end
  end

  defp customers_with_gln(scope) do
    scope.organization_id
    |> Customers.list_customers(SiteScoping.default_site_id(scope))
    |> Enum.reject(&is_nil(&1.gln))
  end

  defp origin_name(origins, form) do
    gln = form_value(form, :origin_gln)
    Enum.find_value(origins, "Current site", &(&1.gln == gln && &1.name))
  end

  defp product_name(%{product: %{name: name}}), do: name
  defp product_name(_batch), do: nil

  defp chosen_batches(units),
    do: units |> Enum.flat_map(& &1.batches) |> Enum.uniq_by(& &1.id)

  defp batch_label([]), do: "No batch"
  defp batch_label(batches), do: Enum.map_join(batches, ", ", &(&1.batch_no || "—"))

  defp batch_detail([]), do: ""

  defp batch_detail(batches) do
    batches
    |> Enum.map(fn batch ->
      [product_name(batch), expiry_text(batch.expiry_date)]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" · ")
    end)
    |> Enum.uniq()
    |> Enum.join(", ")
  end

  defp batch_expiry(batches) do
    batches
    |> Enum.map(&expiry_text(&1.expiry_date))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.join(", ")
  end

  defp expiry_text(%Date{} = date), do: "Exp #{Calendar.strftime(date, "%Y-%m")}"
  defp expiry_text(_date), do: nil

  defp type_label(:pallet), do: "Pallet"
  defp type_label(:shipper), do: "Shipper"

  defp contents(%{type: :pallet} = unit),
    do: "#{count_phrase(unit.shipper_count, "shipper")} · #{number(unit.packs)} packs"

  defp contents(unit), do: "#{number(unit.packs)} packs"

  defp pallet_total(units), do: Enum.count(units, &(&1.type == :pallet))
  defp shipper_total(units), do: units |> Enum.map(& &1.shipper_count) |> Enum.sum()
  defp pack_total(units), do: units |> Enum.map(& &1.packs) |> Enum.sum()

  defp dispatch_label([]), do: "Dispatch"
  defp dispatch_label(units), do: "Dispatch #{count_phrase(length(units), "unit")}"

  defp count_phrase(1, noun), do: "1 #{noun}"
  defp count_phrase(count, noun), do: "#{number(count)} #{noun}s"

  defp changeset_error(changeset) do
    Enum.map_join(changeset.errors, ". ", fn {field, {message, _}} ->
      "#{Phoenix.Naming.humanize(field)} #{message}"
    end)
  end

  defp dispatch_error(:no_ssccs), do: "Select at least one unit."
  defp dispatch_error(:partial_pallet), do: "A pallet cannot be split. Add the whole pallet."
  defp dispatch_error(:destination_changed), do: "Review the destination and try again."

  defp dispatch_error(:shipper_expired),
    do: "A selected unit has expired and cannot be dispatched."

  defp dispatch_error({:ineligible, errors}) do
    if Enum.any?(errors, &match?({_unit, :shipper_expired}, &1)),
      do: dispatch_error(:shipper_expired),
      else: "One of the selected units is no longer available. The list has been refreshed."
  end

  defp dispatch_error(_reason), do: "The shipment could not be dispatched."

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
end
