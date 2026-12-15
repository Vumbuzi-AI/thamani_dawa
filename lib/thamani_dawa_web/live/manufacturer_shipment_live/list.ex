defmodule ThamaniDawaWeb.ManufacturerShipmentLive.List do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Shipment
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.DateRangeFilter
  alias ThamaniDawaWeb.GlnField
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.TimeFormat

  @address_fields %{
    company: :destination_company,
    address: :destination_address,
    city: :destination_city,
    country: :destination_country,
    contact_name: :destination_contact_name,
    contact_phone: :destination_contact_phone
  }

  @tabs ~w(awaiting pending dispatched)
  @kinds ~w(all shipper pallet batch)
  @groups ~w(product batch)
  @view_tabs ~w(details shippers serials)
  @serials_shown 200

  def mount(_params, _session, socket) do
    if connected?(socket),
      do: Manufacturing.subscribe(socket.assigns.current_scope.organization_id)

    {:ok,
     socket
     |> assign(:page_title, "Shipments")
     |> assign(:dispatching, nil)
     |> assign(:dispatch_mode, :dispatch)
     |> assign(:view_tab, "details")
     |> assign(:view_shipper, nil)
     |> assign(:view_serials, [])
     |> assign(:serials_shown, @serials_shown)
     |> assign(:dispatch_form, nil)
     |> assign(:dispatch_party, nil)
     |> assign(:dispatch_address?, false)
     |> assign(:address_field_map, @address_fields)
     |> assign(:awaiting_counts, %{ready: 0, blocked: 0, shipper: 0, pallet: 0, units: 0})
     |> assign(:awaiting_total, 0)
     |> assign(:dispatched_total, 0)
     |> assign(:gtin_options, [{"", "Any"}])
     |> assign(:lot_options, [{"", "Any"}])
     |> stream(:awaiting_groups, [])
     |> stream(:shipments, [])
     |> stream(:awaiting, [])}
  end

  def handle_params(params, _url, socket) do
    filters = %{
      "search" => params["search"] || "",
      "date" => DateRangeFilter.valid_preset(params["date"]),
      "date_from" => params["date_from"] || "",
      "date_to" => params["date_to"] || "",
      "shipped" => if(params["shipped"] == "7d", do: "7d", else: ""),
      "tab" => tab_param(params),
      "kind" => if(params["kind"] in @kinds, do: params["kind"], else: ""),
      "gtin" => params["gtin"] || "",
      "lot" => params["lot"] || "",
      "group" => if(params["group"] in @groups, do: params["group"], else: "")
    }

    {:noreply,
     socket
     |> assign(:filters, filters)
     |> assign(:page, page_number(params))
     |> load_tab()}
  end

  def handle_info({:manufacturer_shipment, _event, _id}, socket),
    do: {:noreply, load_tab(socket)}

  def handle_info({:gln_selected, "dispatch-destination-gln", party}, socket),
    do: {:noreply, assign(socket, :dispatch_party, party)}

  def handle_info(_message, socket), do: {:noreply, socket}

  def handle_event("dispatch", %{"id" => id}, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_dispatch),
      do: do_dispatch(socket, id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("dispatch", _params, socket), do: {:noreply, socket}

  def handle_event("open_dispatch", %{"id" => id} = params, socket) do
    mode = if params["mode"] == "view", do: :view, else: :dispatch

    case Enum.find(socket.assigns.awaiting_rows, &(&1.id == id)) do
      nil ->
        {:noreply,
         socket |> load_tab() |> put_flash(:error, "This item is no longer waiting for dispatch.")}

      row ->
        form = to_form(blank_dispatch_params(), as: :dispatch)

        {:noreply,
         socket
         |> assign(:dispatching, row)
         |> assign(:dispatch_mode, mode)
         |> assign(:view_tab, "details")
         |> assign(:view_shipper, nil)
         |> assign(:view_serials, [])
         |> assign(:dispatch_form, form)
         |> assign(:dispatch_party, nil)
         |> assign(:dispatch_address?, false)}
    end
  end

  def handle_event("start_dispatch", _params, socket),
    do: {:noreply, assign(socket, :dispatch_mode, :dispatch)}

  def handle_event("view_tab", %{"tab" => "serials"}, %{assigns: %{dispatching: %{}}} = socket) do
    shipper = socket.assigns.view_shipper || List.first(socket.assigns.dispatching.shippers)
    {:noreply, show_shipper_serials(socket, shipper)}
  end

  def handle_event("view_tab", %{"tab" => tab}, socket) when tab in @view_tabs,
    do: {:noreply, assign(socket, :view_tab, tab)}

  def handle_event("view_shipper", %{"id" => id}, %{assigns: %{dispatching: %{}}} = socket) do
    case Enum.find(socket.assigns.dispatching.shippers, &(to_string(&1.id) == to_string(id))) do
      nil -> {:noreply, socket}
      shipper -> {:noreply, show_shipper_serials(socket, shipper)}
    end
  end

  def handle_event("view_shipper", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_address_destination", _params, socket) do
    {:noreply,
     socket
     |> assign(:dispatch_address?, not socket.assigns.dispatch_address?)
     |> assign(:dispatch_party, nil)}
  end

  def handle_event("validate_dispatch", %{"dispatch" => params}, socket),
    do: {:noreply, assign(socket, :dispatch_form, to_form(params, as: :dispatch))}

  def handle_event("close_dispatch", _params, socket),
    do: {:noreply, socket |> assign(:dispatching, nil) |> assign(:dispatch_form, nil)}

  def handle_event("confirm_dispatch", params, socket) do
    if LiveAuthorization.can?(socket, :mfg_shipment_dispatch),
      do: do_dispatch_unit(socket, Map.get(params, "dispatch", %{})),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ~w(gtin lot group) do
    {:noreply, push_patch(socket, to: filter_path(socket, %{field => value}))}
  end

  def handle_event("open_group", %{"gtin" => gtin, "lot" => lot}, socket) do
    {:noreply,
     push_patch(socket, to: filter_path(socket, %{"gtin" => gtin, "lot" => lot, "group" => ""}))}
  end

  def handle_event("clear_awaiting_filters", _params, socket) do
    changes = %{"gtin" => "", "lot" => "", "date" => "", "date_from" => "", "date_to" => ""}
    {:noreply, push_patch(socket, to: filter_path(socket, changes))}
  end

  def handle_event("set_kind", %{"category" => kind}, socket),
    do: {:noreply, push_patch(socket, to: filter_path(socket, %{"kind" => kind}))}

  def handle_event("refresh", _params, socket) do
    {:noreply,
     socket
     |> load_tab()
     |> put_flash(:info, "Shipments refreshed.")}
  end

  def handle_event("search", %{"search" => search}, socket),
    do: {:noreply, push_patch(socket, to: filter_path(socket, %{"search" => search}))}

  def handle_event("set_date_preset", %{"value" => value}, socket) do
    {:noreply,
     push_patch(socket,
       to: filter_path(socket, %{"date" => value, "date_from" => "", "date_to" => ""})
     )}
  end

  def handle_event("apply_date_range", params, socket) do
    from = params["date_from"] || ""
    to = params["date_to"] || ""
    preset = if from == "" and to == "", do: "", else: "custom"

    {:noreply,
     push_patch(
       socket,
       to: filter_path(socket, %{"date" => preset, "date_from" => from, "date_to" => to})
     )}
  end

  @page_size 20

  defp tab_param(%{"tab" => tab}) when tab in @tabs, do: tab
  defp tab_param(%{"shipped" => "7d"}), do: "dispatched"
  defp tab_param(_params), do: "awaiting"

  defp show_shipper_serials(socket, nil),
    do: assign(socket, view_tab: "serials", view_shipper: nil, view_serials: [])

  defp show_shipper_serials(socket, shipper) do
    organization_id = socket.assigns.current_scope.organization_id

    assign(socket,
      view_tab: "serials",
      view_shipper: shipper,
      view_serials: Manufacturing.list_shipper_serial_codes(organization_id, shipper.id)
    )
  end

  defp blank_dispatch_params do
    @address_fields
    |> Map.values()
    |> Map.new(&{Atom.to_string(&1), ""})
    |> Map.put("destination_country", "KE")
    |> Map.put("order_number", "")
  end

  defp do_dispatch_unit(socket, params) do
    scope = socket.assigns.current_scope
    row = socket.assigns.dispatching

    case Manufacturing.dispatch_unit(scope, scope.organization_id, scope.user, row.unit, params) do
      {:ok, shipment} ->
        {:noreply,
         socket
         |> assign(:dispatching, nil)
         |> assign(:dispatch_form, nil)
         |> load_tab()
         |> put_flash(
           :info,
           "#{row.label} dispatched to #{Shipment.destination_label(shipment)}. #{tnt_notice(scope.organization_id, shipment)}"
         )}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:dispatch_form, to_form(params, as: :dispatch, errors: changeset.errors))
         |> put_flash(:error, "Could not dispatch. Check the recorded destination.")}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:dispatching, nil)
         |> assign(:dispatch_form, nil)
         |> load_tab()
         |> put_flash(:error, dispatch_error(reason))}
    end
  end

  defp contents_label(%{kind: :shipper}), do: "1 shipper"

  defp contents_label(row) do
    [
      row.pallet_count > 0 && count_noun(row.pallet_count, "pallet"),
      row.shipper_count > 0 && count_noun(row.shipper_count, "shipper")
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  defp count_noun(1, noun), do: "1 #{noun}"
  defp count_noun(n, noun), do: "#{n} #{noun}s"

  defp destination_name(destination), do: destination["destination_company"]

  defp destination_address(destination) do
    ["destination_address", "destination_city", "destination_country"]
    |> Enum.map(&destination[&1])
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(", ")
  end

  defp tnt_notice(organization_id, shipment) do
    cond do
      Shipment.address_destination?(shipment) ->
        "No destination GLN, so TNT is not sent a shipping event."

      Organizations.epcis_submission_automatic?(organization_id) ->
        "TNT shipping event sent."

      true ->
        "TNT shipping event queued."
    end
  end

  defp dispatch_error(:already_shipped), do: "This item has already been dispatched."

  defp dispatch_error(:batch_not_dispatchable),
    do: "This batch can no longer be dispatched whole."

  defp dispatch_error(:destination_changed), do: "Review the destination before dispatching."

  defp dispatch_error({:ineligible, [{_unit, reason} | _]}), do: dispatch_error(reason)

  defp dispatch_error(reason) do
    case blocked_copy(reason) do
      {_label, message} -> message
      nil -> "Could not dispatch. Check the destination and try again."
    end
  end

  defp blocked_copy(:shipper_expired),
    do: {"Expired", "This stock has expired and cannot be dispatched."}

  defp blocked_copy(:shipper_blocked),
    do: {"Blocked", "A shipper in this stock is blocked and cannot be dispatched."}

  defp blocked_copy(:shipper_in_transit),
    do: {"Already shipped", "A shipper in this stock has already been dispatched."}

  defp blocked_copy(:shipper_not_completed),
    do:
      {"Not fully packed", "A shipper in this stock is not packed yet. Finish packing it first."}

  defp blocked_copy(:empty_shipper),
    do: {"Empty shipper", "A shipper in this stock has no units in it."}

  defp blocked_copy(:on_shipment),
    do: {"On a shipment", "This stock is already on another shipment."}

  defp blocked_copy(:already_claimed),
    do:
      {"Being palletised",
       "This shipper is in an open pallet packing session. Finish or cancel that session first."}

  defp blocked_copy(:pallet_not_completed),
    do: {"Pallet not complete", "This pallet is no longer complete. Finish packing it first."}

  defp blocked_copy(:pallet_empty), do: {"Empty pallet", "This pallet has no shippers on it."}
  defp blocked_copy(_reason), do: nil

  defp blocked_label(reason) do
    case blocked_copy(reason) do
      {label, _message} -> label
      nil -> "Cannot dispatch"
    end
  end

  defp load_tab(%{assigns: %{filters: %{"tab" => "awaiting"}}} = socket) do
    socket
    |> load_awaiting()
    |> assign(:pending_count, pending_count(socket))
    |> assign_dispatched_total()
  end

  defp load_tab(socket) do
    awaiting = Manufacturing.list_awaiting_dispatch(socket.assigns.current_scope.organization_id)

    socket
    |> load_shipments()
    |> assign(:awaiting_total, length(awaiting.pallets) + length(awaiting.shippers))
    |> assign_dispatched_total()
  end

  # Everything the Dispatched tab lists before its own search and date filters.
  defp assign_dispatched_total(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    opts = %{status: "approved", page_size: 1}

    assign(
      socket,
      :dispatched_total,
      Manufacturing.list_shipments_page(organization_id, opts).total_entries +
        legacy_shipments(organization_id, opts).total_entries
    )
  end

  defp pending_count(socket) do
    organization_id = socket.assigns.current_scope.organization_id

    Manufacturing.list_shipments_page(organization_id, %{status: "pending", page_size: 1}).total_entries
  end

  defp load_awaiting(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    awaiting = Manufacturing.list_awaiting_dispatch(organization_id)

    stock =
      (Enum.map(awaiting.pallets, &pallet_awaiting_row/1) ++
         Enum.map(awaiting.shippers, &shipper_awaiting_row/1))
      |> Enum.map(&Map.put(&1, :blocked, awaiting.blocked[&1.unit]))
      |> newest_first()

    batches =
      awaiting.batches
      |> Enum.map(&Map.put(batch_awaiting_row(&1), :blocked, batch_blocked(&1, awaiting.blocked)))
      |> newest_first()

    f = socket.assigns.filters
    {date_from, date_to} = DateRangeFilter.resolve(f["date"], f["date_from"], f["date_to"])

    keep? = &awaiting_match?(&1, f, date_from, date_to)

    filtered_stock = Enum.filter(stock, keep?)
    filtered_batches = Enum.filter(batches, keep?)
    ready_stock = Enum.filter(filtered_stock, &is_nil(&1.blocked))

    rows =
      case f["kind"] do
        "batch" -> filtered_batches
        "pallet" -> Enum.filter(filtered_stock, &(&1.kind == :pallet))
        "shipper" -> Enum.filter(filtered_stock, &(&1.kind == :shipper))
        _all -> filtered_stock
      end

    groups = if f["group"] == "", do: [], else: group_rows(rows, f["group"])
    paged = if f["group"] == "", do: rows, else: groups

    total_entries = length(paged)
    total_pages = max(ceil(total_entries / @page_size), 1)
    page_number = min(max(socket.assigns.page || 1, 1), total_pages)
    page = Enum.slice(paged, (page_number - 1) * @page_size, @page_size)

    {rows, groups} = if f["group"] == "", do: {page, []}, else: {[], page}

    socket
    |> assign(:awaiting_rows, stock ++ batches)
    |> assign(:awaiting_total, length(stock))
    |> assign(:gtin_options, gtin_options(stock ++ batches))
    |> assign(:lot_options, lot_options(stock ++ batches, f["gtin"]))
    |> assign(:awaiting_counts, %{
      ready: length(ready_stock),
      blocked: length(filtered_stock) - length(ready_stock),
      pallet: Enum.count(ready_stock, &(&1.kind == :pallet)),
      shipper: Enum.count(ready_stock, &(&1.kind == :shipper)),
      units: Enum.sum(Enum.map(ready_stock, & &1.units))
    })
    |> stream(:awaiting_groups, groups, reset: true)
    |> assign(:page_info, %{
      page_number: page_number,
      page_size: @page_size,
      total_pages: total_pages,
      total_entries: total_entries
    })
    |> stream(:awaiting, rows, reset: true)
  end

  defp batch_blocked(%{pallets: pallets, shippers: shippers}, blocked) do
    Enum.find_value(pallets, &blocked[{:pallet, &1.id}]) ||
      Enum.find_value(shippers, &blocked[{:shipper, &1.id}])
  end

  defp newest_first(rows),
    do: Enum.sort_by(rows, &{created_seconds(&1.created_at), &1.id}, :desc)

  defp created_seconds(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  defp created_seconds(%NaiveDateTime{} = at),
    do: at |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:microsecond)

  defp created_seconds(_at), do: 0

  defp awaiting_match?(row, f, date_from, date_to) do
    matches_search?(row, f["search"]) and matches_date?(row, date_from, date_to) and
      f["gtin"] in ["", row.gtin] and (f["lot"] == "" or f["lot"] in row.lots)
  end

  defp matches_date?(_row, nil, nil), do: true

  defp matches_date?(%{at: at}, from, to) when not is_nil(at) do
    date = at |> TimeFormat.to_eat() |> NaiveDateTime.to_date()

    (is_nil(from) or Date.compare(date, from) != :lt) and
      (is_nil(to) or Date.compare(date, to) != :gt)
  end

  defp matches_date?(_row, _from, _to), do: false

  defp gtin_options(rows) do
    options =
      rows
      |> Enum.reject(&blank?(&1.gtin))
      |> Enum.map(&{&1.gtin, "#{&1.product} · #{&1.gtin}"})
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.sort_by(&elem(&1, 1))

    [{"", "Any"} | options]
  end

  defp lot_options(rows, gtin) do
    options =
      rows
      |> Enum.filter(&(gtin == "" or &1.gtin == gtin))
      |> Enum.flat_map(& &1.lots)
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.map(&{&1, &1})

    [{"", "Any"} | options]
  end

  defp group_rows(rows, group) do
    rows
    |> Enum.flat_map(fn row -> Enum.map(group_keys(row, group), &{&1, row}) end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {{gtin, lot}, members} ->
      %{
        id: "group-" <> Base.url_encode64("#{gtin}|#{lot}", padding: false),
        gtin: gtin || "",
        lot: lot,
        product: hd(members).product,
        lots: members |> Enum.flat_map(& &1.lots) |> Enum.uniq(),
        pallets: Enum.sum(Enum.map(members, & &1.pallet_count)),
        shippers: Enum.sum(Enum.map(members, & &1.shipper_count)),
        items: length(members),
        units: Enum.sum(Enum.map(members, & &1.units)),
        latest: members |> Enum.map(& &1.at) |> Enum.reject(&is_nil/1) |> latest_at()
      }
    end)
    |> Enum.sort_by(&{&1.product, &1.lot})
  end

  defp group_keys(%{lots: [_ | _] = lots, gtin: gtin}, "batch"), do: Enum.map(lots, &{gtin, &1})
  defp group_keys(%{gtin: gtin}, _group), do: [{gtin, ""}]

  defp latest_at([]), do: nil
  defp latest_at(ats), do: Enum.max_by(ats, &created_seconds/1)

  defp matches_search?(_row, search) when search in [nil, ""], do: true

  defp matches_search?(row, search) do
    needle = String.downcase(String.trim(search))

    [row.code, row.product, row.lot | row.children]
    |> Enum.reject(&is_nil/1)
    |> Enum.any?(&String.contains?(String.downcase(&1), needle))
  end

  defp pallet_awaiting_row(pallet) do
    shippers = pallet.shipper_ssccs

    %{
      id: "pallet-#{pallet.id}",
      unit: {:pallet, pallet.id},
      kind: :pallet,
      label: "Pallet #{pallet.code}",
      code: pallet.code,
      product: shippers_product(shippers),
      lot: shippers_lot(shippers),
      gtin: shippers_gtin(shippers),
      lots: shippers_lots(shippers),
      children: shippers |> Enum.map(& &1.code) |> Enum.sort(),
      shippers: shipper_summaries(shippers, pallet.code),
      pallet_count: 1,
      shipper_count: length(shippers),
      units: Enum.sum(Enum.map(shippers, &shipper_units/1)),
      at: pallet.completed_at || pallet.updated_at,
      created_at: pallet.inserted_at,
      destination: Manufacturing.unit_destination(pallet),
      order_number: Manufacturing.unit_order_number([pallet])
    }
  end

  defp shipper_awaiting_row(shipper) do
    %{
      id: "shipper-#{shipper.id}",
      unit: {:shipper, shipper.id},
      kind: :shipper,
      label: "Shipper #{shipper.code}",
      code: shipper.code,
      product: shippers_product([shipper]),
      lot: shippers_lot([shipper]),
      gtin: shippers_gtin([shipper]),
      lots: shippers_lots([shipper]),
      children: [],
      shippers: shipper_summaries([shipper], nil),
      pallet_count: 0,
      shipper_count: 1,
      units: shipper_units(shipper),
      at: shipper.packed_at || shipper.completed_at || shipper.updated_at,
      created_at: shipper.inserted_at,
      destination: Manufacturing.unit_destination(shipper),
      order_number: Manufacturing.unit_order_number([shipper])
    }
  end

  defp batch_awaiting_row(%{batch: batch, pallets: pallets, shippers: shippers}) do
    all_shippers = Enum.flat_map(pallets, & &1.shipper_ssccs) ++ shippers

    %{
      id: "batch-#{batch.id}",
      unit: {:batch, batch.id},
      kind: :batch,
      label: "Batch #{batch.batch_no}",
      code: batch.batch_no,
      product: (batch.product && batch.product.name) || "—",
      lot: batch.product && batch.product.gtin,
      gtin: batch.product && batch.product.gtin,
      lots: Enum.reject([batch.batch_no], &blank?/1),
      children:
        Enum.map(pallets, &"Pallet #{&1.code}") ++ Enum.map(shippers, &"Shipper #{&1.code}"),
      shippers:
        Enum.flat_map(pallets, &shipper_summaries(&1.shipper_ssccs, &1.code)) ++
          shipper_summaries(shippers, nil),
      pallet_count: length(pallets),
      shipper_count: length(shippers),
      units: Enum.sum(Enum.map(all_shippers, &shipper_units/1)),
      at: batch.updated_at,
      created_at: batch.inserted_at,
      destination:
        Enum.find_value(pallets ++ shippers, %{}, fn unit ->
          destination = Manufacturing.unit_destination(unit)
          if destination == %{}, do: nil, else: destination
        end),
      order_number: Manufacturing.unit_order_number(pallets ++ shippers)
    }
  end

  defp shipper_summaries(shippers, pallet_code) do
    shippers
    |> Enum.sort_by(& &1.code)
    |> Enum.map(
      &%{
        id: &1.id,
        code: &1.code,
        pallet: pallet_code,
        product: shippers_product([&1]),
        batch: &1.batch,
        units: shipper_units(&1)
      }
    )
  end

  defp shipper_units(shipper) do
    case shipper.count_of_trade_items do
      n when is_integer(n) and n > 0 -> n
      _other -> length(shipper.packed_serials || [])
    end
  end

  defp shippers_product(shippers) do
    shippers
    |> Enum.flat_map(&(&1.batches || []))
    |> Enum.find_value("—", &(&1.product && &1.product.name))
  end

  defp shippers_lot(shippers), do: shippers |> shippers_lots() |> Enum.join(", ")

  defp shippers_lots(shippers) do
    shippers
    |> Enum.map(& &1.batch)
    |> Enum.reject(&blank?/1)
    |> Enum.uniq()
  end

  defp shippers_gtin(shippers) do
    shippers
    |> Enum.flat_map(&(&1.batches || []))
    |> Enum.find_value(&(&1.product && &1.product.gtin))
  end

  defp do_dispatch(socket, id) do
    scope = socket.assigns.current_scope

    with {id, ""} <- Integer.parse(to_string(id)),
         {:ok, shipment} <-
           Manufacturing.approve_shipment(scope, scope.organization_id, scope.user, id) do
      {:noreply,
       socket
       |> load_tab()
       |> put_flash(
         :info,
         "Dispatched to #{Shipment.destination_label(shipment)}. #{tnt_notice(scope.organization_id, shipment)}"
       )}
    else
      {:error, {:invalid_state, "approved"}} ->
        {:noreply,
         socket |> load_tab() |> put_flash(:info, "This shipment has already been dispatched.")}

      {:error, :destination_changed} ->
        {:noreply, put_flash(socket, :error, "Review the destination before dispatching.")}

      {:error, :shipper_expired} ->
        {:noreply,
         put_flash(socket, :error, "This shipment has expired stock and cannot be dispatched.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Shipment could not be dispatched.")}
    end
  end

  defp load_shipments(socket) do
    f = socket.assigns.filters
    organization_id = socket.assigns.current_scope.organization_id
    {date_from, date_to} = DateRangeFilter.resolve(f["date"], f["date_from"], f["date_to"])

    pending? = f["tab"] == "pending"

    opts = %{
      status: if(pending?, do: "pending", else: "approved"),
      search: f["search"],
      date_from: date_from,
      date_to: date_to,
      shipped_since: if(f["shipped"] == "7d", do: Manufacturing.recent_dispatch_cutoff()),
      page: socket.assigns.page
    }

    page = max(socket.assigns.page || 1, 1)
    window = Map.merge(opts, %{page: 1, page_size: page * @page_size})
    packed = Manufacturing.list_shipments_page(organization_id, window)

    legacy =
      if pending?,
        do: %{entries: [], total_entries: 0},
        else: legacy_shipments(organization_id, window)

    pending_count =
      Manufacturing.list_shipments_page(organization_id, %{status: "pending", page_size: 1}).total_entries

    total_entries = packed.total_entries + legacy.total_entries
    total_pages = max(ceil(total_entries / @page_size), 1)
    page_number = min(page, total_pages)

    rows =
      (Enum.map(packed.entries, &packed_row/1) ++ Enum.map(legacy.entries, &legacy_row/1))
      |> Enum.sort_by(& &1.updated_at, {:desc, DateTime})
      |> Enum.slice((page_number - 1) * @page_size, @page_size)

    socket
    |> assign(:pending_count, pending_count)
    |> assign(:page_info, %{
      page_number: page_number,
      page_size: @page_size,
      total_pages: total_pages,
      total_entries: total_entries
    })
    |> stream(:shipments, rows, reset: true)
  end

  defp legacy_shipments(_organization_id, %{shipped_since: %DateTime{}}),
    do: %{entries: [], total_entries: 0}

  defp legacy_shipments(organization_id, opts) do
    Distributor.list_shipments(organization_id, Map.put(opts, :participant_tier, "manufacturer"))
  end

  defp packed_row(shipment) do
    %{
      id: "m-#{shipment.id}",
      reference: shipment.reference,
      order_number: shipment.order_number,
      legacy?: false,
      status: shipment.status,
      pallet_codes: pallet_codes(shipment.shipper_ssccs),
      shipper_codes:
        shipment.shipper_ssccs |> Enum.map(& &1.code) |> Enum.reject(&blank?/1) |> Enum.sort(),
      created_at: shipment.inserted_at,
      db_id: shipment.id,
      batch: packed_batches(shipment.shipper_ssccs),
      destination_company: shipment.destination_company || shipment.destination_gln,
      destination_gln: shipment.destination_gln,
      unit_count: packed_unit_count(shipment.shipper_ssccs),
      shipped_at: shipment.shipped_at || shipment.updated_at,
      updated_at: shipment.updated_at,
      path: ~p"/manufacturer/shipments/#{shipment.id}"
    }
  end

  defp legacy_row(shipment) do
    %{
      id: "d-#{shipment.id}",
      reference: shipment.reference,
      order_number: shipment.order_number,
      legacy?: true,
      status: shipment.status,
      pallet_codes: [],
      shipper_codes: shipment.shippers |> Enum.map(& &1.sscc) |> Enum.reject(&blank?/1),
      created_at: shipment.inserted_at,
      db_id: shipment.id,
      batch:
        shipment.shippers
        |> Enum.map(& &1.batch)
        |> Enum.reject(&blank?/1)
        |> Enum.uniq()
        |> Enum.join(", "),
      destination_company: shipment.destination_company,
      destination_gln: nil,
      unit_count: length(shipment.shippers),
      shipped_at: shipment.updated_at,
      updated_at: shipment.updated_at,
      path: ~p"/manufacturer/shipments/legacy/#{shipment.id}"
    }
  end

  defp pallet_codes(shippers) do
    shippers
    |> Enum.map(&(&1.pallet && &1.pallet.code))
    |> Enum.reject(&blank?/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp packed_batches(shippers) do
    shippers
    |> Enum.flat_map(&(&1.batches || []))
    |> Enum.map(& &1.batch_no)
    |> Enum.reject(&blank?/1)
    |> Enum.uniq()
    |> Enum.join(", ")
  end

  defp packed_unit_count(shippers) do
    pallets =
      shippers |> Enum.map(& &1.manufacturer_pallet_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    loose = Enum.count(shippers, &is_nil(&1.manufacturer_pallet_id))
    length(pallets) + loose
  end

  defp blank?(value), do: is_nil(value) or String.trim(to_string(value)) == ""

  defp filter_path(socket, changes), do: shipment_path(Map.merge(socket.assigns.filters, changes))
  defp tab_path(filters, tab), do: shipment_path(%{filters | "tab" => tab, "shipped" => ""})

  defp pagination_path(filters), do: shipment_path(filters)

  defp shipment_path(filters),
    do:
      ~p"/manufacturer/shipments?#{filters |> Enum.reject(fn {_k, v} -> v in [nil, ""] end) |> Map.new()}"

  defp page_number(params) do
    case Integer.parse(params["page"] || "1") do
      {n, ""} when n > 0 -> n
      _ -> 1
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/shipments"}
      crumb="Shipments"
    >
      <.td_list_page
        title="Shipments"
        subtitle="Packed stock waits here until you dispatch it. Dispatching sends the shipping event to TNT."
      >
        <:tabs>
          <.td_tab
            id="shipments-awaiting-tab"
            label="Awaiting dispatch"
            count={@awaiting_total}
            active={@filters["tab"] == "awaiting"}
            patch={tab_path(@filters, "awaiting")}
          />
          <.td_tab
            :if={@pending_count > 0 or @filters["tab"] == "pending"}
            id="shipments-pending-tab"
            label="Pending"
            count={@pending_count}
            active={@filters["tab"] == "pending"}
            patch={tab_path(@filters, "pending")}
          />
          <.td_tab
            id="shipments-dispatched-tab"
            label="Dispatched"
            count={@dispatched_total}
            active={@filters["tab"] == "dispatched"}
            patch={tab_path(@filters, "dispatched")}
          />
        </:tabs>
        <:actions>
          <.td_button
            id="refresh-manufacturer-shipments"
            variant="secondary"
            glyph="arrows-clockwise"
            label="Refresh"
            phx-click="refresh"
            phx-disable-with="Refreshing…"
          />
        </:actions>
        <:filters>
          <.td_table_search
            id="manufacturer-shipment-search"
            class="is-grow"
            value={@filters["search"]}
            placeholder={
              if(@filters["tab"] == "awaiting",
                do: "Search SSCC, product or lot",
                else: "Search shipment, order, destination or GLN"
              )
            }
            debounce="300"
          />
          <.td_segmented :if={@filters["tab"] == "awaiting"}>
            <.td_segment
              :for={
                {kind, label} <- [
                  {"", "All"},
                  {"shipper", "Shippers"},
                  {"pallet", "Pallets"},
                  {"batch", "Batches"}
                ]
              }
              id={"awaiting-kind-#{if kind == "", do: "all", else: kind}"}
              label={label}
              active={@filters["kind"] == kind or (kind == "" and @filters["kind"] == "all")}
              phx-click="set_kind"
              phx-value-category={kind}
            />
          </.td_segmented>
          <%= if @filters["tab"] == "awaiting" do %>
            <.td_filter_menu
              id="awaiting-filter"
              field="gtin"
              label="Product"
              value={@filters["gtin"]}
              options={@gtin_options}
              searchable
            />
            <.td_filter_menu
              id="awaiting-filter"
              field="lot"
              label="Batch"
              value={@filters["lot"]}
              options={@lot_options}
              searchable
            />
            <.td_filter_menu
              id="awaiting-filter"
              field="group"
              label="Group by"
              value={@filters["group"]}
              options={[{"", "None"}, {"product", "Product (GTIN)"}, {"batch", "Batch"}]}
            />
            <button
              :if={
                @filters["gtin"] != "" or @filters["lot"] != "" or
                  @filters["date"] not in [nil, ""]
              }
              id="awaiting-clear-filters"
              type="button"
              class="td-table-link td-hint"
              phx-click="clear_awaiting_filters"
            >
              Clear filters
            </button>
          <% end %>
          <.td_date_filter
            id="manufacturer-shipments-date"
            label="Date"
            preset={@filters["date"]}
            date_from={@filters["date_from"]}
            date_to={@filters["date_to"]}
          />
        </:filters>

        <.td_glance_strip :if={@filters["tab"] == "awaiting"} id="awaiting-glance">
          <.td_glance_cell
            tone="info"
            caption="Ready to dispatch"
            value={number(@awaiting_counts.ready)}
          >
            <:icon><.td_icon name="truck" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell tone="neutral" caption="Pallets" value={number(@awaiting_counts.pallet)}>
            <:icon><.td_icon name="stack" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            tone="success"
            caption="Loose shippers"
            value={number(@awaiting_counts.shipper)}
          >
            <:icon><.td_icon name="package" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell tone="neutral" caption="Units" value={number(@awaiting_counts.units)}>
            <:icon><.td_icon name="pill" /></:icon>
          </.td_glance_cell>
          <.td_glance_cell
            id="awaiting-glance-dispatched"
            tone="success"
            caption="Dispatched"
            value={number(@dispatched_total)}
            patch={tab_path(@filters, "dispatched")}
          >
            <:icon><.td_icon name="check-circle" /></:icon>
          </.td_glance_cell>
        </.td_glance_strip>

        <div
          :if={@filters["tab"] == "awaiting" and @awaiting_counts.blocked > 0}
          id="awaiting-blocked-note"
          class="td-pad td-note"
        >
          {count_noun(@awaiting_counts.blocked, "item")} cannot be dispatched right now and {if(
            @awaiting_counts.blocked == 1,
            do: "is",
            else: "are"
          )} not counted above. The reason is shown on the row.
        </div>

        <.td_data_table
          :if={@filters["tab"] == "awaiting" and @filters["group"] != ""}
          id="awaiting-groups"
          rows={@streams.awaiting_groups}
          row_id={fn {id, _group} -> id end}
          row_click={
            fn {_id, group} -> JS.push("open_group", value: %{gtin: group.gtin, lot: group.lot}) end
          }
        >
          <:col :let={{_id, group}} label="Product">
            <div>{group.product}</div>
            <div :if={group.gtin != ""} class="td-hint td-mono">GTIN {group.gtin}</div>
          </:col>
          <:col
            :let={{_id, group}}
            label={if(@filters["group"] == "batch", do: "Batch", else: "Batches")}
          >
            <span class="td-mono">
              {if(@filters["group"] == "batch",
                do: present_or_dash(group.lot),
                else: present_or_dash(Enum.join(group.lots, ", "))
              )}
            </span>
          </:col>
          <:col :let={{_id, group}} label="Contents">
            {[
              group.pallets > 0 && count_noun(group.pallets, "pallet"),
              group.shippers > 0 && count_noun(group.shippers, "shipper")
            ]
            |> Enum.filter(& &1)
            |> Enum.join(" · ")}
          </:col>
          <:col :let={{_id, group}} label="Units">{number(group.units)}</:col>
          <:col :let={{_id, group}} label="Last packed">{date_time(group.latest)}</:col>
          <:col :let={{id, group}} label="">
            <.td_button
              id={"#{id}-open"}
              label={"View #{count_noun(group.items, "item")}"}
              glyph="arrow-right"
              phx-click="open_group"
              phx-value-gtin={group.gtin}
              phx-value-lot={group.lot}
            />
          </:col>
          <:empty>
            <.td_empty
              icon="truck"
              title="Nothing waiting for dispatch"
              hint="No packed stock matches these filters."
            />
          </:empty>
        </.td_data_table>

        <.td_data_table
          :if={@filters["tab"] == "awaiting" and @filters["group"] == ""}
          id="awaiting-dispatch"
          rows={@streams.awaiting}
          row_id={fn {id, _row} -> id end}
          row_click={
            fn {_id, row} -> JS.push("open_dispatch", value: %{id: row.id, mode: "view"}) end
          }
        >
          <:col :let={{_id, row}} label={if(@filters["kind"] == "batch", do: "Batch", else: "SSCC")}>
            <div class="flex items-center gap-2">
              <.td_badge tone={kind_tone(row.kind)} label={kind_label(row.kind)} />
              <span class="td-mono">{row.code}</span>
            </div>
            <button
              :if={row.children != []}
              id={"#{row.id}-toggle"}
              type="button"
              class="td-table-link td-hint"
              phx-click={JS.toggle(to: "##{row.id}-children")}
            >
              {children_label(row)}
            </button>
            <div id={"#{row.id}-children"} class="hidden flex-col gap-0.5 pt-1">
              <span :for={child <- row.children} class="td-mono td-hint text-[12px]">{child}</span>
            </div>
          </:col>
          <:col :let={{_id, row}} label="Product">
            <div>{row.product}</div>
            <div :if={row.lot not in [nil, ""]} class="td-hint">
              {if(row.kind == :batch, do: "GTIN #{row.lot}", else: "Lot #{row.lot}")}
            </div>
          </:col>
          <:col :let={{_id, row}} label="Contents">
            {contents_label(row)}
          </:col>
          <:col :let={{_id, row}} label="Units">{number(row.units)}</:col>
          <:col
            :let={{_id, row}}
            label={if(@filters["kind"] == "batch", do: "Completed", else: "Packed")}
          >
            {date_time(row.at)}
          </:col>
          <:col :let={{_id, row}} label="">
            <div class="flex items-center justify-end gap-2">
              <.td_button
                id={"view-#{row.id}"}
                variant="secondary"
                label={"View #{String.downcase(kind_label(row.kind))}#{if(row.kind == :batch, do: "", else: " SSCC")}"}
                phx-click={JS.push("open_dispatch", value: %{id: row.id, mode: "view"})}
              />
              <span :if={row.blocked} id={"blocked-#{row.id}"} title={dispatch_error(row.blocked)}>
                <.td_badge tone="warning" label={blocked_label(row.blocked)} />
              </span>
              <.td_button
                :if={is_nil(row.blocked)}
                id={"dispatch-#{row.id}"}
                label="Dispatch"
                glyph="truck"
                phx-click="open_dispatch"
                phx-value-id={row.id}
              />
            </div>
          </:col>
          <:empty>
            <.td_empty
              icon="truck"
              title={
                if(@filters["kind"] == "batch",
                  do: "No batches ready to ship whole",
                  else: "Nothing waiting for dispatch"
                )
              }
              hint={
                if(@filters["kind"] == "batch",
                  do:
                    "A batch is listed when it is completed, all of it is packed, none of it has shipped and no pallet or shipper mixes in another batch.",
                  else: "Packed shippers and completed pallets appear here until they ship."
                )
              }
            />
          </:empty>
        </.td_data_table>

        <div :if={@filters["shipped"] == "7d"} id="shipped-filter-note" class="td-pad td-note">
          Showing shipments dispatched in the last 7 days.
          <.link patch={~p"/manufacturer/shipments"} class="td-table-link">Show all</.link>
        </div>

        <.td_data_table
          :if={@filters["tab"] == "pending"}
          id="manufacturer-pending-shipments"
          rows={@streams.shipments}
          row_id={fn {id, _shipment} -> id end}
          row_click={fn {_id, shipment} -> JS.navigate(shipment.path) end}
        >
          <:col :let={{_id, shipment}} label="Destination">
            <div>{present_or_dash(shipment.destination_company)}</div>
            <div :if={shipment.destination_gln} class="td-hint td-mono">
              {shipment.destination_gln}
            </div>
          </:col>
          <:col :let={{_id, shipment}} label="Order">
            <.link
              id={"pending-shipment-#{shipment.id}-link"}
              navigate={shipment.path}
              class="td-table-link td-mono"
            >
              {shipment.order_number || shipment.reference}
            </.link>
          </:col>
          <:col :let={{_id, shipment}} label="Pallet SSCCs">
            <.sscc_chips codes={shipment.pallet_codes} />
          </:col>
          <:col :let={{_id, shipment}} label="Shipper SSCCs">
            <.sscc_chips codes={shipment.shipper_codes} />
          </:col>
          <:col :let={{_id, shipment}} label="Created">{date_time(shipment.created_at)}</:col>
          <:col :let={{_id, shipment}} label="">
            <.td_button
              id={"dispatch-shipment-#{shipment.id}"}
              label="Dispatch"
              glyph="truck"
              phx-click="dispatch"
              phx-value-id={shipment.db_id}
              phx-disable-with="Dispatching…"
              disabled={shipment.shipper_codes == []}
              data-confirm={"Dispatch order #{shipment.order_number || shipment.reference}? The stock leaves the plant and the shipping event is sent to TNT."}
            />
          </:col>
          <:empty>
            <.td_empty
              icon="truck"
              title="No pending shipments"
              hint="Create a shipment from packed pallets or shippers to dispatch it here."
            />
          </:empty>
        </.td_data_table>

        <.td_data_table
          :if={@filters["tab"] == "dispatched"}
          id="manufacturer-shipments"
          rows={@streams.shipments}
          row_id={fn {id, _shipment} -> id end}
          row_click={fn {_id, shipment} -> JS.navigate(shipment.path) end}
        >
          <:col :let={{_id, shipment}} label="Destination">
            <div>{present_or_dash(shipment.destination_company)}</div>
            <div :if={shipment.destination_gln} class="td-hint td-mono">
              {shipment.destination_gln}
            </div>
          </:col>
          <:col :let={{_id, shipment}} label="Shipper SSCC">
            <.sscc_chips codes={shipment.shipper_codes} />
          </:col>
          <:col :let={{_id, shipment}} label="Batch">{present_or_dash(shipment.batch)}</:col>
          <:col :let={{_id, shipment}} label="Units">{number(shipment.unit_count)}</:col>
          <:col :let={{_id, shipment}} label="Dispatched">{date_time(shipment.shipped_at)}</:col>
          <:empty>
            <.td_empty
              icon="truck"
              title="No shipments here"
              hint="Ship a packed pallet or shipper SSCC to add it here."
            />
          </:empty>
        </.td_data_table>
      </.td_list_page>
      <.pagination :if={@page_info} page={@page_info} path={pagination_path(@filters)} />

      <.td_modal
        :if={@dispatching}
        id="dispatch-modal"
        show
        width={if(@dispatch_mode == :view, do: 680, else: 520)}
        title={
          if(@dispatch_mode == :view,
            do:
              "#{kind_label(@dispatching.kind)}#{if(@dispatching.kind == :batch, do: "", else: " SSCC")}",
            else: "Dispatch #{String.downcase(kind_label(@dispatching.kind))}"
          )
        }
        subtitle={@dispatching.label}
        on_cancel={JS.push("close_dispatch")}
      >
        <:body>
          <nav
            :if={@dispatch_mode == :view}
            id="unit-view-tabs"
            class="td-tabs"
            aria-label="Contents"
          >
            <.td_tab
              id="unit-view-tab-details"
              label="Details"
              active={@view_tab == "details"}
              phx-click="view_tab"
              phx-value-tab="details"
            />
            <.td_tab
              :if={@dispatching.kind != :shipper}
              id="unit-view-tab-shippers"
              label="Shippers"
              count={length(@dispatching.shippers)}
              active={@view_tab == "shippers"}
              phx-click="view_tab"
              phx-value-tab="shippers"
            />
            <.td_tab
              id="unit-view-tab-serials"
              label="Serials"
              active={@view_tab == "serials"}
              phx-click="view_tab"
              phx-value-tab="serials"
            />
          </nav>
          <.unit_shippers
            :if={@dispatch_mode == :view and @view_tab == "shippers"}
            unit={@dispatching}
          />
          <.unit_serials
            :if={@dispatch_mode == :view and @view_tab == "serials"}
            unit={@dispatching}
            shipper={@view_shipper}
            serials={@view_serials}
            limit={@serials_shown}
          />
          <.form
            :if={@dispatch_mode == :dispatch or @view_tab == "details"}
            for={@dispatch_form}
            id="dispatch-form"
            phx-change="validate_dispatch"
            phx-submit="confirm_dispatch"
            class="td-modal-form"
          >
            <p :if={@dispatching.blocked} id="dispatch-blocked" class="td-note">
              {dispatch_error(@dispatching.blocked)}
            </p>
            <dl id="dispatch-details" class="grid grid-cols-2 gap-x-6 gap-y-3 text-sm">
              <div>
                <dt class="td-hint">Product</dt>
                <dd>{@dispatching.product}</dd>
              </div>
              <div :if={@dispatching.lot not in [nil, ""]}>
                <dt class="td-hint">{if(@dispatching.kind == :batch, do: "GTIN", else: "Lot")}</dt>
                <dd class="td-mono">{@dispatching.lot}</dd>
              </div>
              <div>
                <dt class="td-hint">{if(@dispatching.kind == :batch, do: "Batch", else: "SSCC")}</dt>
                <dd class="td-mono">{@dispatching.code}</dd>
              </div>
              <div>
                <dt class="td-hint">Units</dt>
                <dd>{number(@dispatching.units)}</dd>
              </div>
              <div>
                <dt class="td-hint">
                  {if(@dispatching.kind == :batch, do: "Completed", else: "Packed")}
                </dt>
                <dd>{date_time(@dispatching.at)}</dd>
              </div>
              <div
                :if={@dispatch_mode == :dispatch and @dispatching.children != []}
                class="col-span-2"
              >
                <dt class="td-hint">{children_label(@dispatching)}</dt>
                <dd id="dispatch-children" class="flex max-h-32 flex-col gap-0.5 overflow-y-auto pt-1">
                  <span :for={child <- @dispatching.children} class="td-mono text-[12px]">
                    {child}
                  </span>
                </dd>
              </div>
            </dl>
            <div
              :if={@dispatching.destination == %{} and @dispatch_mode == :dispatch}
              id="dispatch-destination-picker"
              class="flex flex-col gap-2"
            >
              <p id="dispatch-destination-missing" class="td-note">
                No destination was recorded when this was packed. Choose where it is going.
              </p>
              <ThamaniDawaWeb.DestinationAddress.address_toggle
                id="dispatch-address-toggle"
                address_mode={@dispatch_address?}
              />
              <ThamaniDawaWeb.DestinationAddress.address_fields
                :if={@dispatch_address?}
                id="dispatch-address-fields"
                form={@dispatch_form}
                fields={@address_field_map}
              />
              <div :if={!@dispatch_address?}>
                <.live_component
                  module={GlnField}
                  id="dispatch-destination-gln"
                  name="dispatch[destination_gln]"
                  label="Destination"
                  organization_id={@current_scope.organization_id}
                  api_token={Organizations.gs1_api_key(@current_scope.organization_id)}
                  selected={@dispatch_party}
                  required
                />
              </div>
              <span
                :for={{message, _opts} <- Keyword.get_values(@dispatch_form.errors, :destination_gln)}
                id="dispatch-destination-error"
                class="td-field-error"
              >
                {message}
              </span>
            </div>
            <div :if={@dispatching.destination != %{}} id="dispatch-destination" class="td-stack">
              <span class="thamani-label">Destination</span>
              <div class="flex flex-wrap items-center gap-2">
                <.td_badge
                  :if={destination_name(@dispatching.destination)}
                  tone="info"
                  label={destination_name(@dispatching.destination)}
                />
                <span
                  :if={@dispatching.destination["destination_gln"] not in [nil, ""]}
                  id="dispatch-destination-gln"
                  class="td-badge is-neutral td-mono"
                >
                  GLN {@dispatching.destination["destination_gln"]}
                </span>
                <span
                  :if={@dispatching.destination["destination_gln"] in [nil, ""]}
                  id="dispatch-destination-address"
                  class="td-badge is-neutral"
                >
                  {destination_address(@dispatching.destination)}
                </span>
              </div>
            </div>
            <div :if={@dispatching.order_number} id="dispatch-order-number">
              <span class="thamani-label">Order number</span>
              <div><.td_badge label={@dispatching.order_number} /></div>
            </div>
            <.td_input
              :if={!@dispatching.order_number and @dispatch_mode == :dispatch}
              field={@dispatch_form[:order_number]}
              label="Order number"
              hint="Required when the destination is outside your organization."
            />
            <div :if={@dispatch_mode == :dispatch} class="td-hint">
              {number(@dispatching.units)} units · {contents_label(@dispatching)}.
              Dispatching creates the shipment, marks {dispatch_scope(@dispatching)} shipped and sends the shipping event to TNT.
            </div>
          </.form>
        </:body>
        <:footer>
          <.td_button
            id="dispatch-cancel"
            variant="secondary"
            label={if(@dispatch_mode == :view, do: "Close", else: "Cancel")}
            phx-click="close_dispatch"
          />
          <.td_button
            :if={@dispatch_mode == :view and is_nil(@dispatching.blocked)}
            id="dispatch-start"
            label="Dispatch"
            glyph="truck"
            phx-click="start_dispatch"
          />
          <.td_button
            :if={@dispatch_mode == :dispatch}
            id="dispatch-confirm"
            label="Dispatch"
            glyph="truck"
            type="submit"
            form="dispatch-form"
            phx-disable-with="Dispatching…"
            disabled={
              @dispatching.destination == %{} and not @dispatch_address? and is_nil(@dispatch_party)
            }
          />
        </:footer>
      </.td_modal>
    </Layouts.manufacturer_shell>
    """
  end

  attr :unit, :map, required: true

  defp unit_shippers(assigns) do
    ~H"""
    <div id="unit-view-shippers" class="td-list-table max-h-96 overflow-auto">
      <table class="td-rows">
        <thead>
          <tr>
            <th>Shipper SSCC</th>
            <th :if={@unit.kind == :batch}>Pallet SSCC</th>
            <th>Product</th>
            <th class="is-num">Units</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={shipper <- @unit.shippers}
            id={"unit-view-shipper-#{shipper.id}"}
            class="is-link"
            phx-click="view_shipper"
            phx-value-id={shipper.id}
          >
            <td>
              <button
                type="button"
                class="td-table-link td-mono"
                phx-click="view_shipper"
                phx-value-id={shipper.id}
                aria-label={"View serials in shipper #{shipper.code}"}
              >
                {shipper.code}
              </button>
            </td>
            <td :if={@unit.kind == :batch} class="td-mono">{present_or_dash(shipper.pallet)}</td>
            <td>
              {shipper.product}
              <span class="td-sub">Batch {present_or_dash(shipper.batch)}</span>
            </td>
            <td class="is-num">{number(shipper.units)}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :unit, :map, required: true
  attr :shipper, :map, default: nil
  attr :serials, :list, required: true
  attr :limit, :integer, required: true

  defp unit_serials(assigns) do
    ~H"""
    <div id="unit-view-serials" class="flex flex-col gap-3">
      <div :if={@shipper} class="flex flex-wrap items-center justify-between gap-2">
        <div>
          <div id="unit-view-serials-shipper" class="text-sm">
            Shipper <span class="td-mono">{@shipper.code}</span>
          </div>
          <div class="td-hint">{count_noun(length(@serials), "serial")}</div>
        </div>
        <button
          :if={length(@unit.shippers) > 1}
          id="unit-view-change-shipper"
          type="button"
          class="td-table-link td-hint"
          phx-click="view_tab"
          phx-value-tab="shippers"
        >
          Choose another shipper
        </button>
      </div>
      <p :if={@serials == []} class="td-note">No serials recorded for this shipper.</p>
      <div :if={@serials != []} class="flex max-h-80 flex-wrap gap-2 overflow-y-auto">
        <span :for={serial <- Enum.take(@serials, @limit)} class="td-serial-chip td-mono">
          {serial}
        </span>
      </div>
      <p :if={length(@serials) > @limit} id="unit-view-serials-more" class="td-note">
        Showing the first {number(@limit)}.
        <.link navigate={~p"/manufacturer/aggregations/ssccs/#{@shipper.id}"} class="td-table-link">
          Open the shipper to see all
        </.link>
      </p>
    </div>
    """
  end

  attr :codes, :list, required: true

  defp sscc_chips(assigns) do
    assigns =
      assign(assigns,
        shown: Enum.take(assigns.codes, 2),
        extra: max(length(assigns.codes) - 2, 0)
      )

    ~H"""
    <span :if={@codes == []} class="td-hint">—</span>
    <div :if={@codes != []} class="flex flex-col gap-0.5">
      <span :for={code <- @shown} class="td-mono text-[12px]">{code}</span>
      <span :if={@extra > 0} class="td-hint">{@extra} more</span>
    </div>
    """
  end

  defp kind_tone(:pallet), do: "neutral"
  defp kind_tone(:shipper), do: "success"
  defp kind_tone(:batch), do: "info"

  defp kind_label(:pallet), do: "Pallet"
  defp kind_label(:shipper), do: "Shipper"
  defp kind_label(:batch), do: "Batch"

  defp children_label(%{kind: :pallet, children: children}),
    do: "#{number(length(children))} shippers"

  defp children_label(%{children: children}), do: "#{number(length(children))} SSCCs"

  defp dispatch_scope(%{kind: :pallet}), do: "this pallet and its shippers"
  defp dispatch_scope(%{kind: :shipper}), do: "this shipper"
  defp dispatch_scope(%{kind: :batch}), do: "every SSCC in this batch"

  defp present_or_dash(value) when is_binary(value) and value != "", do: value
  defp present_or_dash(_value), do: "—"
end
