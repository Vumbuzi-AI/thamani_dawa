defmodule ThamaniDawaWeb.ManufacturerBatchLive.Show do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Manufacturing.PalletPacking
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.EpcisReporting

  import ThamaniDawaWeb.SerialLabelComponents, only: [serial_label: 1]
  alias ThamaniDawaWeb.SerialLabelComponents

  @tabs ~w(overview serials shippers pallets reporting)
  @serial_filters ~w(all not_packed packed damaged unused)
  @sealed_shipper_statuses ~w(completed in_transit)
  @serials_per_page 10
  @declare_kinds ~w(damaged unused)

  def mount(%{"id" => id}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    batch = Manufacturing.get_batch!(organization_id, id)
    product = Manufacturing.get_product!(organization_id, batch.manufacturer_product_id)

    if connected?(socket) do
      Manufacturing.adopt_external_serials(organization_id, product, batch)
      ThamaniDawa.Manufacturing.Operations.subscribe_product(product.id)
      Outbox.subscribe_batch(batch.id)
    end

    {:ok,
     socket
     |> assign(:page_title, "Batch #{batch.batch_no}")
     |> assign(:organization_id, organization_id)
     |> assign(:batch, batch)
     |> assign(:product, product)
     |> assign(:tab, "overview")
     |> assign(:label_sscc, nil)
     |> assign(:all_shipper_labels, nil)
     |> assign(:admin?, Scope.admin?(socket.assigns.current_scope))
     |> assign(:return_to, ~p"/manufacturer/inventory?tab=batches")
     |> assign(:serial_filter, "all")
     |> assign(:serial_query, "")
     |> assign(:serial_page, 1)
     |> assign(:preview_serial, nil)
     |> assign(:packing_open?, false)
     |> assign(:packing_review, nil)
     |> assign(:packing_blockers, [])
     |> assign(:complete_open?, false)
     |> assign(:complete_review, nil)
     |> assign(:add_serials_open?, false)
     |> assign(:add_serials_form, to_form(%{"quantity" => ""}, as: :additional_serials))
     |> assign(:completion_blockers, [])
     |> assign(:selected_serials, MapSet.new())
     |> assign(:pallet_groups, nil)
     |> assign(:open_pallet_id, nil)
     |> assign(:open_serials_shipper_id, nil)
     |> assign(:label_pallet, nil)
     |> assign(:pallet_selection, MapSet.new())
     |> assign_pallet_po("")
     |> assign(:pallet_error, nil)
     |> assign(:write_off_scan, nil)
     |> assign(:declare_kind, nil)
     |> assign(:declare_errors, [])
     |> assign(:declare_form, to_form(%{"note" => ""}, as: :declaration))
     |> stream_configure(:serials, dom_id: fn row -> "batch-serial-#{row.id}" end)
     |> reload()}
  end

  def handle_params(params, _url, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "overview"

    socket =
      socket
      |> assign(:tab, tab)
      |> assign(:return_to, ThamaniDawaWeb.ReturnTo.path(params, socket.assigns.return_to))

    socket = if tab == "serials", do: stream_serials(socket), else: socket

    {:noreply, socket}
  end

  def handle_event("filter_serials", %{"mode" => filter}, socket)
      when filter in @serial_filters do
    {:noreply,
     socket
     |> assign(:serial_filter, filter)
     |> assign(:serial_page, 1)
     |> stream_serials()}
  end

  def handle_event("filter_serials", _params, socket), do: {:noreply, socket}

  def handle_event("open_add_serials", _params, socket) do
    if is_nil(socket.assigns.batch.packing_confirmed_at) and
         is_nil(socket.assigns.batch.manufacturing_completed_at) do
      {:noreply,
       socket
       |> assign(:add_serials_open?, true)
       |> assign(:add_serials_form, to_form(%{"quantity" => ""}, as: :additional_serials))}
    else
      {:noreply, put_flash(socket, :error, "Serials cannot be added after packing is closed.")}
    end
  end

  def handle_event("cancel_add_serials", _params, socket),
    do: {:noreply, assign(socket, :add_serials_open?, false)}

  def handle_event("add_serials", %{"additional_serials" => %{"quantity" => value}}, socket) do
    with {quantity, ""} when quantity > 0 <- Integer.parse(value || ""),
         {:ok, %{operation: operation}} <-
           Operations.prepare_additional_generation(
             socket.assigns.current_scope,
             socket.assigns.organization_id,
             socket.assigns.batch.id,
             quantity
           ),
         {:ok, _job} <- Operations.enqueue_generation(operation) do
      {:noreply,
       socket
       |> assign(:add_serials_open?, false)
       |> put_flash(
         :info,
         "Generating #{quantity} more serials for batch #{socket.assigns.batch.batch_no}…"
       )
       |> reload()}
    else
      :error ->
        {:noreply, invalid_additional_quantity(socket, value)}

      {quantity, _rest} when is_integer(quantity) ->
        {:noreply, invalid_additional_quantity(socket, value)}

      {:error, :batch_closed} ->
        {:noreply,
         socket
         |> assign(:add_serials_open?, false)
         |> put_flash(:error, "Serials cannot be added after packing is closed.")}

      {:error, :unauthorized} ->
        {:noreply,
         socket
         |> assign(:add_serials_open?, false)
         |> put_flash(:error, "You cannot generate serials for this batch.")}

      {:error, _reason} ->
        {:noreply,
         put_flash(socket, :error, "The additional serials could not be queued. Try again.")}
    end
  end

  def handle_event("search_serials", %{"search" => query}, socket) when is_binary(query) do
    {:noreply,
     socket
     |> assign(:serial_query, String.trim(query))
     |> assign(:serial_page, 1)
     |> stream_serials()}
  end

  def handle_event("search_serials", _params, socket), do: {:noreply, socket}

  def handle_event("serial_page", %{"to" => to}, socket) do
    case Integer.parse(to) do
      {page, ""} -> {:noreply, socket |> assign(:serial_page, page) |> stream_serials()}
      _other -> {:noreply, socket}
    end
  end

  def handle_event("open_pallet_builder", _params, socket) do
    %{organization_id: org_id, product: product, batch: batch} = socket.assigns
    owner = {:user, socket.assigns.current_scope.user}

    groups =
      PalletPacking.list_batch_pallet_candidates(org_id, owner, product.gtin, batch.batch_no)

    selection =
      case groups do
        [only] -> MapSet.new(only.shippers, & &1.id)
        _ -> MapSet.new()
      end

    {:noreply,
     socket
     |> assign(:pallet_groups, groups)
     |> assign(:pallet_selection, selection)
     |> assign_pallet_po(suggested_pallet_po(groups, selection))
     |> assign(:pallet_error, nil)}
  end

  def handle_event("close_pallet_builder", _params, socket),
    do: {:noreply, assign(socket, pallet_groups: nil, pallet_selection: MapSet.new())}

  def handle_event("toggle_pallet_shipper", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         group when not is_nil(group) <- pallet_group_of(socket.assigns.pallet_groups, id) do
      current = socket.assigns.pallet_selection
      # Shippers on one pallet must share a destination: picking from
      # another destination starts a fresh selection there.
      current =
        if MapSet.subset?(current, MapSet.new(group.shippers, & &1.id)),
          do: current,
          else: MapSet.new()

      selection =
        if MapSet.member?(current, id),
          do: MapSet.delete(current, id),
          else: MapSet.put(current, id)

      {:noreply,
       socket
       |> assign(pallet_selection: selection, pallet_error: nil)
       |> assign_pallet_po(suggested_pallet_po(socket.assigns.pallet_groups, selection))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("toggle_pallet_group", %{"key" => key}, socket) do
    case Enum.find(socket.assigns.pallet_groups || [], &(&1.key == key)) do
      nil ->
        {:noreply, socket}

      group ->
        ids = MapSet.new(group.shippers, & &1.id)

        selection =
          if MapSet.equal?(socket.assigns.pallet_selection, ids), do: MapSet.new(), else: ids

        {:noreply,
         socket
         |> assign(:pallet_selection, selection)
         |> assign_pallet_po(suggested_pallet_po(socket.assigns.pallet_groups, selection))
         |> assign(:pallet_error, nil)}
    end
  end

  def handle_event("pallet_po", %{"pallet" => %{"order_number" => po}}, socket),
    do: {:noreply, assign_pallet_po(socket, po)}

  def handle_event("build_pallet", params, socket) do
    po = get_in(params, ["pallet", "order_number"]) || socket.assigns.pallet_po
    scope = socket.assigns.current_scope
    ids = MapSet.to_list(socket.assigns.pallet_selection)

    case PalletPacking.build_pallet(scope, scope.organization_id, {:user, scope.user}, ids, po) do
      {:ok, saved} ->
        {:noreply,
         socket
         |> assign(pallet_groups: nil, pallet_selection: MapSet.new())
         |> assign_pallet_po("")
         |> put_flash(
           :info,
           "Pallet SSCC #{saved.sscc} created with #{plural(length(ids), "shipper")}."
         )
         |> reload()}

      {:error, reason} ->
        {:noreply, assign(socket, :pallet_error, pallet_error(reason))}
    end
  end

  def handle_event("review_outstanding", _params, socket) do
    %{batch: batch, return_to: return_to} = socket.assigns

    {:noreply,
     socket
     |> assign(:serial_filter, "not_packed")
     |> assign(:serial_query, "")
     |> assign(:serial_page, 1)
     |> push_patch(to: batch_tab_path(batch.id, "serials", return_to))}
  end

  def handle_event("toggle_serial", %{"serial" => serial}, socket) do
    selected = socket.assigns.selected_serials

    selected =
      cond do
        MapSet.member?(selected, serial) -> MapSet.delete(selected, serial)
        declarable?(socket, serial) -> MapSet.put(selected, serial)
        true -> selected
      end

    {:noreply, socket |> assign(:selected_serials, selected) |> stream_serials()}
  end

  def handle_event("toggle_serial_page", _params, socket) do
    %{selected_serials: selected, serial_page_declarable: page} = socket.assigns

    selected =
      if page != [] and Enum.all?(page, &MapSet.member?(selected, &1)),
        do: MapSet.difference(selected, MapSet.new(page)),
        else: MapSet.union(selected, MapSet.new(page))

    {:noreply, socket |> assign(:selected_serials, selected) |> stream_serials()}
  end

  def handle_event("select_all_outstanding", _params, socket) do
    {:noreply,
     socket
     |> assign(:selected_serials, MapSet.new(declarable_serials(socket)))
     |> stream_serials()}
  end

  def handle_event("pack_selected", _params, socket) do
    %{batch: batch, selected_serials: selected} = socket.assigns

    if MapSet.size(selected) > 0 and not batch.shipper_labels_requested do
      return_to = ~p"/manufacturer/batches/#{batch.id}?tab=serials"

      {:noreply,
       push_navigate(socket,
         to:
           ~p"/manufacturer/aggregations/batches/#{batch.id}/prepare?#{%{serials: selected |> MapSet.to_list() |> Enum.sort() |> Enum.join(","), return_to: return_to}}"
       )}
    else
      {:noreply, socket}
    end
  end

  def handle_event("clear_selection", _params, socket) do
    {:noreply,
     socket
     |> assign(:selected_serials, MapSet.new())
     |> assign(:write_off_scan, nil)
     |> stream_serials()}
  end

  def handle_event("scan_write_off", %{"raw_gs1" => raw}, socket) when is_binary(raw) do
    {:noreply, scan_write_off(socket, raw)}
  end

  def handle_event("scan_write_off", _params, socket), do: {:noreply, socket}

  def handle_event("open_declare", %{"mode" => kind}, socket) when kind in @declare_kinds do
    if MapSet.size(socket.assigns.selected_serials) > 0 and
         socket.assigns.status.lifecycle != :completed do
      {:noreply,
       socket
       |> assign(:declare_kind, kind)
       |> assign(:declare_errors, [])
       |> assign(:declare_form, to_form(%{"note" => ""}, as: :declaration))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("open_declare", _params, socket), do: {:noreply, socket}

  def handle_event("set_declare_kind", %{"mode" => kind}, socket)
      when kind in @declare_kinds and is_binary(socket.assigns.declare_kind) do
    {:noreply, assign(socket, :declare_kind, kind)}
  end

  def handle_event("set_declare_kind", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_declare", _params, socket),
    do: {:noreply, socket |> assign(:declare_kind, nil) |> assign(:declare_errors, [])}

  def handle_event("declare_note", %{"declaration" => params}, socket),
    do: {:noreply, assign(socket, :declare_form, to_form(params, as: :declaration))}

  def handle_event("declare_note", _params, socket), do: {:noreply, socket}

  def handle_event("confirm_declare", params, %{assigns: %{declare_kind: kind}} = socket)
      when kind in @declare_kinds do
    %{current_scope: scope, organization_id: org_id, batch: batch} = socket.assigns
    serials = socket.assigns.selected_serials |> MapSet.to_list() |> Enum.sort()
    note = get_in(params, ["declaration", "note"]) || ""

    case Manufacturing.declare_serials(scope, org_id, scope.user, batch.id, kind, serials,
           note: note
         ) do
      {:ok, _declaration} ->
        {:noreply,
         socket
         |> assign(:declare_kind, nil)
         |> assign(:declare_errors, [])
         |> assign(:selected_serials, MapSet.new())
         |> assign(:write_off_scan, nil)
         |> reload()
         |> put_flash(:info, "#{plural(length(serials), "serial")} declared #{kind}.")}

      {:error, {:invalid_serials, invalid}} ->
        errors = Enum.map(invalid, &"#{&1.serial}: #{declare_error(&1.reason)}")
        {:noreply, socket |> reload() |> assign(:declare_errors, errors)}

      {:error, reason} ->
        {:noreply, assign(socket, :declare_errors, [declare_error(reason)])}
    end
  end

  def handle_event("confirm_declare", _params, socket), do: {:noreply, socket}

  def handle_event("preview_serial", %{"id" => id}, socket) do
    row =
      case Integer.parse(id) do
        {serial_id, ""} ->
          Manufacturing.get_batch_serial_row(
            socket.assigns.organization_id,
            socket.assigns.batch.id,
            serial_id
          )

        _other ->
          nil
      end

    {:noreply, assign(socket, :preview_serial, row)}
  end

  def handle_event("close_serial_preview", _params, socket),
    do: {:noreply, assign(socket, :preview_serial, nil)}

  def handle_event(
        "open_packing",
        _params,
        %{assigns: %{status: %{stage: :ready_to_confirm_packing}}} = socket
      ) do
    reconciliation =
      Manufacturing.batch_reconciliation(socket.assigns.organization_id, socket.assigns.batch)

    review =
      reconciliation
      |> Map.put(:planned_quantity, socket.assigns.batch.pack_quantity)
      |> Map.put(
        :policy,
        "Confirm packing once every generated shipper is filled and every serial is accounted for."
      )

    {:noreply,
     socket
     |> assign(:packing_open?, true)
     |> assign(:packing_review, review)
     |> assign(:packing_blockers, [])}
  end

  def handle_event("open_packing", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_packing", _params, socket),
    do:
      {:noreply,
       socket
       |> assign(:packing_open?, false)
       |> assign(:packing_blockers, [])}

  def handle_event(
        "confirm_packing",
        _params,
        %{
          assigns: %{
            packing_open?: true,
            status: %{stage: :ready_to_confirm_packing},
            batch: batch,
            organization_id: org_id
          }
        } = socket
      ) do
    case Manufacturing.confirm_packing(socket.assigns.current_scope, org_id, batch.id) do
      {:ok, _updated} ->
        {:noreply,
         socket
         |> reload()
         |> assign(:packing_open?, false)
         |> assign(:packing_blockers, [])
         |> put_flash(:info, "Packing is confirmed for batch #{batch.batch_no}.")}

      {:error, :already_confirmed} ->
        {:noreply,
         socket
         |> reload()
         |> assign(:packing_open?, false)
         |> put_flash(:info, "Packing was already confirmed for this batch.")}

      {:error, {:not_ready, blockers}} ->
        {:noreply, assign(socket, :packing_blockers, blockers)}

      {:error, :unauthorized} ->
        {:noreply,
         socket
         |> assign(:packing_open?, false)
         |> put_flash(:error, "You cannot confirm packing for this batch.")}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:packing_open?, false)
         |> put_flash(:error, "Packing could not be confirmed. Try again.")}
    end
  end

  def handle_event("confirm_packing", _params, socket), do: {:noreply, socket}

  def handle_event(
        "open_complete",
        _params,
        %{assigns: %{status: %{stage: :ready_to_complete}, admin?: true}} = socket
      ) do
    org_id = socket.assigns.organization_id
    reconciliation = Manufacturing.batch_reconciliation(org_id, socket.assigns.batch)

    review =
      reconciliation
      |> Map.put(:planned_quantity, socket.assigns.batch.pack_quantity)
      |> Map.put(:policy, "Everything on the TNT reporting tab is sent to TNT when you complete.")

    {:noreply,
     socket
     |> assign(:complete_open?, true)
     |> assign(:complete_review, review)
     |> assign(:completion_blockers, [])}
  end

  def handle_event("open_complete", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_complete", _params, socket),
    do:
      {:noreply,
       socket
       |> assign(:complete_open?, false)
       |> assign(:completion_blockers, [])}

  def handle_event(
        "confirm_complete",
        _params,
        %{assigns: %{complete_open?: true, batch: batch, organization_id: org_id}} = socket
      ) do
    case Manufacturing.complete_batch(socket.assigns.current_scope, org_id, batch.id) do
      {:ok, _updated} ->
        {:noreply,
         socket
         |> reload()
         |> assign(:complete_open?, false)
         |> assign(:completion_blockers, [])
         |> put_flash(:info, "Batch #{batch.batch_no} is complete. Sending its reports to TNT.")}

      {:error, :already_completed} ->
        {:noreply,
         socket
         |> reload()
         |> assign(:complete_open?, false)
         |> put_flash(:info, "This batch is already complete.")}

      {:error, {:not_ready, blockers}} ->
        {:noreply, assign(socket, :completion_blockers, blockers)}

      {:error, :unauthorized} ->
        {:noreply,
         socket
         |> assign(:complete_open?, false)
         |> put_flash(:error, "Only a manufacturer administrator can complete a batch.")}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:complete_open?, false)
         |> put_flash(:error, "This batch could not be completed. Try again.")}
    end
  end

  def handle_event("confirm_complete", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_pallet", %{"id" => id}, socket) do
    id = parse_id(id)
    open = if socket.assigns.open_pallet_id == id, do: nil, else: id
    {:noreply, assign(socket, open_pallet_id: open, open_serials_shipper_id: nil)}
  end

  def handle_event("toggle_shipper_serials", %{"id" => id}, socket) do
    id = parse_id(id)
    open = if socket.assigns.open_serials_shipper_id == id, do: nil, else: id
    {:noreply, assign(socket, :open_serials_shipper_id, open)}
  end

  def handle_event("open_pallet_label", %{"id" => id}, socket) do
    id = parse_id(id)
    {:noreply, assign(socket, :label_pallet, Enum.find(socket.assigns.pallets, &(&1.id == id)))}
  end

  def handle_event("close_pallet_label", _params, socket),
    do: {:noreply, assign(socket, :label_pallet, nil)}

  def handle_event("open_shipper_label", %{"id" => id}, socket) do
    with {shipper_id, ""} <- Integer.parse(to_string(id)),
         true <- Enum.any?(socket.assigns.shippers, &(&1.id == shipper_id)) do
      org_id = socket.assigns.organization_id

      sscc =
        org_id
        |> Manufacturing.get_sscc_group!(shipper_id)
        |> then(&Manufacturing.ensure_shipper_parties(org_id, &1))

      {:noreply, assign(socket, :label_sscc, sscc)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("close_shipper_label", _params, socket),
    do: {:noreply, assign(socket, :label_sscc, nil)}

  def handle_event("open_all_shipper_labels", _params, socket) do
    org_id = socket.assigns.organization_id

    labels =
      socket.assigns.shippers
      |> Enum.sort_by(& &1.code)
      |> Enum.map(fn shipper ->
        org_id
        |> Manufacturing.get_sscc_group!(shipper.id)
        |> then(&Manufacturing.ensure_shipper_parties(org_id, &1))
      end)

    {:noreply, assign(socket, :all_shipper_labels, labels)}
  end

  def handle_event("close_all_shipper_labels", _params, socket),
    do: {:noreply, assign(socket, :all_shipper_labels, nil)}

  defp invalid_additional_quantity(socket, value) do
    assign(
      socket,
      :add_serials_form,
      to_form(%{"quantity" => value || ""},
        as: :additional_serials,
        errors: [quantity: {"must be a positive integer", []}]
      )
    )
  end

  def handle_info({:generation_updated, _operation_id}, socket), do: {:noreply, reload(socket)}
  def handle_info({:epcis_batch_updated, _batch_id}, socket), do: {:noreply, reload(socket)}

  defp reload(socket) do
    %{organization_id: org_id, batch: batch, product: product} = socket.assigns
    batch = Manufacturing.get_batch!(org_id, batch.id)
    status = Manufacturing.batch_status(org_id, batch)
    events = Outbox.list_events_for_batch(org_id, batch.id)
    organization = Organizations.get_organization!(org_id)

    {shippers, by_serial} =
      Manufacturing.list_batch_shippers(org_id, product.gtin, batch.batch_no)

    pallet_ids =
      shippers |> Enum.map(& &1.manufacturer_pallet_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    pallets = Manufacturing.list_pallets_by_ids(org_id, pallet_ids)

    socket
    |> assign(:batch, batch)
    |> assign(:status, status)
    |> assign(:organization, organization)
    |> assign(:events, events)
    |> assign(:shippers, shippers)
    |> assign(:pallets, pallets)
    |> assign(:serials_by_shipper, serials_by_shipper(by_serial))
    |> assign(:serial_counts, Manufacturing.batch_serial_state_counts(org_id, batch.id))
    |> prune_selection()
    |> assign(:report, report_state(events, organization, status.lifecycle))
    |> stream_serials()
  end

  defp stream_serials(socket) do
    %{
      organization_id: org_id,
      batch: batch,
      serial_filter: filter,
      serial_query: query
    } = socket.assigns

    page =
      Manufacturing.page_batch_serials(org_id, batch.id,
        page: socket.assigns.serial_page,
        page_size: @serials_per_page,
        state: filter,
        search: query
      )

    page_rows = page.entries
    total = page.total_entries
    pages = page.total_pages
    offset = (page.page_number - 1) * @serials_per_page

    socket
    |> assign(:serials_visible, total)
    |> assign(:serial_page, page.page_number)
    |> assign(:serial_pages, pages)
    |> assign(:serial_offset, offset)
    |> assign(:serial_page_count, length(page_rows))
    |> assign(
      :serial_page_declarable,
      for(row <- page_rows, declarable_row?(socket, row), do: row.serial)
    )
    |> stream(:serials, page_rows, reset: true)
  end

  defp prune_selection(socket) do
    kept =
      if socket.assigns.status.lifecycle == :completed do
        []
      else
        Manufacturing.declarable_among(
          socket.assigns.organization_id,
          socket.assigns.batch.id,
          MapSet.to_list(socket.assigns.selected_serials)
        )
      end

    assign(socket, :selected_serials, MapSet.new(kept))
  end

  defp declarable_serials(socket) do
    if socket.assigns.status.lifecycle == :completed do
      []
    else
      Manufacturing.list_declarable_serials(
        socket.assigns.organization_id,
        socket.assigns.batch.id
      )
    end
  end

  defp declarable?(socket, serial) do
    socket.assigns.status.lifecycle != :completed and
      Enum.any?(socket.assigns.serial_page_declarable, &(&1 == serial))
  end

  defp declarable_row?(socket, row),
    do: row.state == "not_packed" and socket.assigns.status.lifecycle != :completed

  defp scan_write_off(%{assigns: %{status: %{lifecycle: :completed}}} = socket, _raw),
    do: write_off_feedback(socket, :error, "This batch is complete", nil)

  defp scan_write_off(socket, raw) do
    outcomes =
      raw
      |> ThamaniDawa.GS1Decoder.split()
      |> Enum.flat_map(&write_off_outcomes(socket, &1))
      |> Enum.uniq_by(&outcome_serial/1)

    selected = socket.assigns.selected_serials

    added =
      for {:ok, serial} <- outcomes, not MapSet.member?(selected, serial), uniq: true, do: serial

    socket = assign(socket, :selected_serials, MapSet.union(selected, MapSet.new(added)))
    problems = for {:problem, label, text} <- outcomes, do: {label, text}
    problems = Enum.reject(problems, fn {serial, _} -> serial in added end)

    repeats =
      for {:ok, serial} <- outcomes, serial not in added, uniq: true, do: serial

    socket
    |> write_off_summary(outcomes, added, repeats, problems)
    |> stream_serials()
  end

  defp write_off_summary(socket, [], _added, _repeats, _problems), do: socket

  defp write_off_summary(socket, [_single], [], [], [{label, text}]) do
    {title, detail} =
      case text do
        {:issue, reason} -> {"#{label} not added", write_off_issue(reason)}
        {title, detail} -> {title, detail}
      end

    write_off_feedback(socket, :error, title, detail)
  end

  defp write_off_summary(socket, _outcomes, [], [serial | _], []),
    do: write_off_feedback(socket, :error, "#{serial} is already in the list", nil)

  defp write_off_summary(socket, _outcomes, added, _repeats, []) do
    write_off_feedback(
      socket,
      :ok,
      "#{Enum.join(added, ", ")} added",
      "#{number(MapSet.size(socket.assigns.selected_serials))} selected"
    )
  end

  defp write_off_summary(socket, outcomes, added, _repeats, problems) do
    problems = Enum.uniq_by(problems, &elem(&1, 0))
    total = outcomes |> Enum.map(&outcome_serial/1) |> Enum.uniq() |> length()

    detail =
      problems
      |> Enum.group_by(&problem_group/1, &problem_item/1)
      |> Enum.map_join(" · ", fn {group, items} -> "#{group}: #{Enum.join(items, ", ")}" end)

    title =
      if added == [],
        do: "No packs added",
        else: "Added #{number(length(added))} of #{number(total)} packs"

    write_off_feedback(socket, :error, title, detail)
  end

  defp outcome_serial({:ok, serial}), do: serial
  defp outcome_serial({:problem, serial, _text}), do: serial

  defp problem_group({_serial, {:issue, {:in_shipper, _code}}}),
    do: "Packed — remove from the shipper first"

  defp problem_group({_serial, {:issue, reason}}), do: write_off_group(reason)
  defp problem_group({_serial, {title, _detail}}), do: title

  defp problem_item({serial, {:issue, {:in_shipper, code}}}) when is_binary(code),
    do: "#{serial} (#{code})"

  defp problem_item({serial, _text}), do: serial

  defp write_off_group(:unknown), do: "Not issued for this product"
  defp write_off_group(:other_batch), do: "From another batch"
  defp write_off_group({:already_declared, status}), do: "Already marked #{status}"
  defp write_off_group(:being_packed), do: "Being packed right now"
  defp write_off_group(_reason), do: "Packed — remove from the shipper first"

  defp write_off_outcomes(socket, code) do
    %{organization_id: org_id, batch: batch, product: product} = socket.assigns

    case Manufacturing.check_declaration_scan(org_id, batch, product, code) do
      {:ok, ok, issues} ->
        Enum.map(ok, &{:ok, &1}) ++
          Enum.map(issues, &{:problem, &1.serial, {:issue, &1.reason}})

      {:error, {:mismatch, :gtin}} ->
        [
          {:problem, scanned_serial(code),
           {"Wrong product", "This pack isn't #{product.name}. Put it aside."}}
        ]

      {:error, {:mismatch, :batch}} ->
        [
          {:problem, scanned_serial(code),
           {"Wrong batch", "This pack isn't from batch #{batch.batch_no}. Put it aside."}}
        ]

      {:error, _reason} ->
        [
          {:problem, scanned_serial(code),
           {"Couldn't read that code", "Scan the DataMatrix on the pack."}}
        ]
    end
  end

  defp scanned_serial(code) do
    case ThamaniDawa.GS1Decoder.parse(code) do
      {:ok, %{serial: serial}} when is_binary(serial) -> serial
      _ -> code
    end
  end

  defp write_off_feedback(socket, tone, title, detail) do
    socket
    |> assign(:write_off_scan, %{tone: tone, title: title, detail: detail})
    |> push_event("scan_feedback", %{ok: tone == :ok})
  end

  defp write_off_issue(:unknown), do: "This serial wasn't issued for this product."
  defp write_off_issue(:other_batch), do: "It belongs to another batch of this product."

  defp write_off_issue({:already_declared, status}),
    do: "It's already written off as #{status}."

  defp write_off_issue({:in_shipper, code}) when is_binary(code),
    do: "It's packed in shipper #{code}. Remove it from that shipper's page first."

  defp write_off_issue({:in_shipper, _code}), do: "It's already packed in a shipper."

  defp write_off_issue(:being_packed),
    do: "Someone is packing it into a shipper right now. Ask them to remove it first."

  defp declare_error(:unknown), do: "not found in this batch."
  defp declare_error(:other_batch), do: "belongs to another batch."
  defp declare_error(:already_declared), do: "already declared."
  defp declare_error({:in_shipper, code}), do: "packed in shipper #{code}."
  defp declare_error(:batch_completed), do: "This batch is already complete."
  defp declare_error(:unauthorized), do: "You don't have permission to declare serials."
  defp declare_error(_reason), do: "The serials could not be declared. Try again."

  defp declare_help("damaged"),
    do: "Physically spoiled packs. Reported to TNT as decommissioned and cannot be reused."

  defp declare_help("unused"), do: "Codes generated but never applied to a pack."

  defp serial_events(events, serial) do
    needle = "." <> serial <> "\""

    Enum.filter(events, fn event ->
      event.payload |> Jason.encode!() |> String.contains?(needle)
    end)
  end

  defp report_state(events, organization, lifecycle) do
    failed = Enum.filter(events, &(&1.status in ["rejected", "dead", "blocked"]))
    accepted_events = Enum.filter(events, &(&1.status in ["accepted", "warning"]))
    paused? = Organizations.epcis_tier_paused?(organization, "manufacturer")

    %{
      state: report_phase(events, length(accepted_events), failed, paused?, lifecycle),
      total: length(events),
      accepted: length(accepted_events),
      failed: failed,
      last_accepted_at:
        accepted_events |> Enum.map(& &1.updated_at) |> Enum.max(NaiveDateTime, fn -> nil end)
    }
  end

  defp report_phase(events, accepted, _failed, true, _lifecycle)
       when events == [] or accepted < length(events),
       do: :paused

  defp report_phase(_events, _accepted, [_ | _], _paused?, _lifecycle), do: :failed

  defp report_phase([_ | _], _accepted, _failed, _paused?, lifecycle)
       when lifecycle != :completed,
       do: :ongoing

  defp report_phase(_events, _accepted, _failed, _paused?, lifecycle)
       when lifecycle != :completed,
       do: :before

  defp report_phase([_ | _] = events, accepted, _failed, _paused?, _lifecycle)
       when accepted == length(events),
       do: :accepted

  defp report_phase(_events, _accepted, _failed, _paused?, _lifecycle), do: :sending

  @report_order ~w(commissioning packing pallet_packing damaged decommissioning shipping)

  defp report_rows(events) do
    events
    |> Enum.group_by(& &1.event_type)
    |> Enum.map(fn {type, group} ->
      %{
        id: "batch-report-#{type}",
        type: type,
        label: event_label(type),
        quantity: report_quantity(type, group),
        status: group_status(group),
        accepted_at:
          group
          |> Enum.filter(&(&1.status in ["accepted", "warning"]))
          |> Enum.map(& &1.updated_at)
          |> Enum.max(NaiveDateTime, fn -> nil end)
      }
    end)
    |> Enum.sort_by(&(Enum.find_index(@report_order, fn t -> t == &1.type end) || 99))
  end

  defp report_quantity(type, group) when type in ~w(commissioning damaged decommissioning),
    do: plural(group |> Enum.map(&epc_count/1) |> Enum.sum(), "serial")

  defp report_quantity("packing", group), do: plural(length(group), "shipper")
  defp report_quantity("pallet_packing", group), do: plural(length(group), "pallet")
  defp report_quantity(_type, group), do: plural(length(group), "report")

  defp epc_count(%{payload: %{"epcList" => epcs}}) when is_list(epcs), do: length(epcs)
  defp epc_count(_event), do: 0

  defp group_status(group) do
    statuses = Enum.map(group, & &1.status)

    cond do
      Enum.any?(statuses, &(&1 in ["rejected", "dead", "blocked"])) -> :rejected
      Enum.any?(group, &(&1.status == "pending" and &1.attempts > 0)) -> :retrying
      Enum.any?(statuses, &(&1 == "pending")) -> :sending
      true -> :accepted
    end
  end

  defp row_badge(:accepted), do: {"success", "Accepted"}
  defp row_badge(:sending), do: {"info", "Sending"}
  defp row_badge(:retrying), do: {"warning", "Retrying"}
  defp row_badge(:rejected), do: {"danger", "Rejected"}

  defp report_tone(%{state: :ongoing} = report),
    do: if(caught_up?(report), do: :accepted, else: :sending)

  defp report_tone(%{state: state}), do: state

  defp caught_up?(%{accepted: accepted, total: total}), do: accepted >= total

  defp event_label("commissioning"), do: "Serials commissioned"
  defp event_label("packing"), do: "Shippers packed"
  defp event_label("pallet_packing"), do: "Pallets built"

  defp event_label("damaged"), do: "Damaged declared"
  defp event_label("decommissioning"), do: "Unused declared"
  defp event_label("shipping"), do: "Shipped"
  defp event_label(type) when is_binary(type), do: Phoenix.Naming.humanize(type)
  defp event_label(_type), do: "Report"

  defp old_event_note(events) do
    threshold = DateTime.utc_now() |> DateTime.add(-5 * 24 * 60 * 60, :second)

    oldest_waiting =
      events
      |> Enum.filter(&(&1.status == "pending"))
      |> Enum.min_by(& &1.occurred_at, fn -> nil end)

    if oldest_waiting && DateTime.compare(oldest_waiting.occurred_at, threshold) == :lt,
      do: "TNT flags events older than 7 days. Send this batch soon.",
      else: nil
  end

  defp batch_tab_path(batch_id, tab, return_to),
    do:
      ThamaniDawaWeb.ReturnTo.with_query(
        ~p"/manufacturer/batches/#{batch_id}?tab=#{tab}",
        return_to
      )

  defp batch_aggregation_path(batch_id, return_to),
    do:
      ThamaniDawaWeb.ReturnTo.with_query(
        ~p"/manufacturer/aggregations/batches/#{batch_id}/prepare",
        return_to
      )

  defp edit_shipment_path(batch_id, return_to),
    do:
      ThamaniDawaWeb.ReturnTo.with_query(
        ~p"/manufacturer/aggregations/batches/#{batch_id}/prepare?mode=edit_shipment",
        return_to
      )

  defp lifecycle_steps, do: [:serials, :packing, :complete]

  defp step_label(:serials), do: "Serials"
  defp step_label(:packing), do: "Packing"
  defp step_label(:complete), do: "Complete"

  defp stage_step(:generating), do: 0

  defp stage_step(stage) when stage in [:ready_to_pack, :packing, :ready_to_confirm_packing],
    do: 1

  defp stage_step(:ready_to_complete), do: 2
  defp stage_step(:completed), do: 3

  defp step_state(stage, step) do
    index = Enum.find_index(lifecycle_steps(), &(&1 == step))

    cond do
      index < stage_step(stage) -> "done"
      index == stage_step(stage) -> "current"
      true -> "upcoming"
    end
  end

  defp lifecycle_label(:generating), do: "Generating"
  defp lifecycle_label(:ready_to_pack), do: "Ready to pack"
  defp lifecycle_label(:packing), do: "Packing"
  defp lifecycle_label(:ready_to_confirm_packing), do: "Awaiting packing"
  defp lifecycle_label(:ready_to_complete), do: "Ready to complete"
  defp lifecycle_label(:completed), do: "Completed"

  defp pre_assigned?(batch),
    do: batch.shipper_labels_requested and is_nil(batch.packing_confirmed_at)

  defp packed_word(_batch), do: "packed"

  defp checked_shippers(shippers),
    do:
      {Enum.count(shippers, &(&1.generation_operation_id && &1.packed_at)),
       Enum.count(shippers, & &1.generation_operation_id)}

  defp left_to_pack(%{reconciliation: r}), do: r.outstanding

  defp shippers_needed(batch, left) do
    case batch.packs_per_shipper do
      per when is_integer(per) and per > 0 -> div(left + per - 1, per)
      _other -> nil
    end
  end

  defp plural(1, word), do: "1 #{word}"
  defp plural(n, word), do: "#{n} #{word}s"

  defp next_step(assigns) do
    %{status: status, batch: batch, admin?: admin?, return_to: return_to} = assigns
    left = left_to_pack(status)

    ctx = %{
      generated: status.reconciliation.generated,
      left: left,
      hint: shipper_hint(batch.packs_per_shipper, left),
      pack_path: batch_aggregation_path(batch.id, return_to),
      check_path: ~p"/manufacturer/batches/#{batch.id}/pack",
      checked: checked_shippers(assigns.shippers)
    }

    step_for(status.stage, admin?, ctx)
  end

  defp shipper_hint(per, left) when is_integer(per) and per > 0 and left > 0 do
    case {div(left, per), rem(left, per)} do
      {0, rest} -> "1 shipper of #{number(rest)}"
      {1, 0} -> "1 full shipper of #{number(per)}"
      {full, 0} -> "#{number(full)} full shippers of #{number(per)}"
      {1, rest} -> "1 full shipper of #{number(per)}, plus 1 of #{number(rest)}"
      {full, rest} -> "#{number(full)} full shippers of #{number(per)}, plus 1 of #{number(rest)}"
    end
  end

  defp shipper_hint(_per, _left), do: nil

  defp shipper_total(batch, shippers, left) do
    case shippers_needed(batch, left) do
      nil -> nil
      needed -> {sealed_count(shippers), sealed_count(shippers) + needed}
    end
  end

  defp leftover?(%{status: status, serial_counts: counts, batch: batch}) do
    r = status.reconciliation
    per = batch.packs_per_shipper

    status.lifecycle != :completed and Map.get(counts, "not_packed", 0) > 0 and
      r.packed + r.damaged + r.unused > 0 and
      (not is_integer(per) or r.outstanding < per)
  end

  defp expiry_note(nil), do: nil

  defp expiry_note(%Date{} = date) do
    days = Date.diff(date, Date.utc_today())

    cond do
      days < 0 -> "Expired"
      days == 0 -> "Expires today"
      days < 60 -> "in #{plural(days, "day")}"
      days < 730 -> "in #{plural(div(days, 30), "month")}"
      true -> "in #{plural(div(days, 365), "year")}"
    end
  end

  defp step_for(:generating, _admin?, _ctx),
    do: %{title: "Generating serials", hint: "This page updates when allocation finishes."}

  defp step_for(:ready_to_pack, _admin?, ctx),
    do: %{
      title: "Pack into shippers",
      hint: ctx.hint,
      label: "Create shippers",
      navigate: ctx.pack_path
    }

  defp step_for(:packing, _admin?, %{left: 0} = ctx),
    do: %{title: "Finish the open shippers", label: "Continue packing", navigate: ctx.pack_path}

  defp step_for(:packing, _admin?, ctx),
    do: %{
      title: "Pack into shippers",
      hint: ctx.hint,
      label: "Continue packing",
      navigate: ctx.pack_path
    }

  defp step_for(:ready_to_confirm_packing, _admin?, %{checked: {checked, _total}} = ctx),
    do: %{
      title: "Scan shippers to check packing",
      hint:
        "Shippers were registered with their serials when the labels were generated. Pack them as printed, then scan each shipper and its serials.",
      label: if(checked > 0, do: "Continue checking", else: "Scan shippers"),
      navigate: ctx.check_path
    }

  defp step_for(:ready_to_complete, true, _ctx),
    do: %{
      title: "Complete this batch",
      hint: "Its reports are sent to TNT when you complete it.",
      label: "Complete batch",
      event: "open_complete"
    }

  defp step_for(:ready_to_complete, _admin?, _ctx),
    do: %{
      title: "Ready to complete",
      hint: "A manufacturer administrator can complete this batch."
    }

  defp step_for(:completed, _admin?, _ctx),
    do: %{
      title: "Batch complete",
      hint: "Its shippers remain available in inventory.",
      label: "View shippers",
      navigate: ~p"/manufacturer/inventory?tab=shippers",
      secondary?: true
    }

  defp overview_percent(%{batch: batch, checked: {checked, total}} = assigns) do
    cond do
      not pre_assigned?(batch) -> progress_percent(assigns.status)
      total == 0 -> 0
      true -> round(checked * 100 / total)
    end
  end

  defp share(_part, 0), do: 0
  defp share(part, total), do: Float.round(part * 100 / total, 2)

  defp progress_percent(%{reconciliation: %{generated: 0}}), do: 0

  defp progress_percent(%{reconciliation: r}),
    do: round((r.packed + r.damaged + r.unused) * 100 / r.generated)

  defp shipper_tone("completed"), do: "success"
  defp shipper_tone("in_transit"), do: "success"
  defp shipper_tone("awaiting_verification"), do: "warning"
  defp shipper_tone("awaiting_packing"), do: "warning"
  defp shipper_tone("available"), do: "neutral"
  defp shipper_tone(_status), do: "neutral"

  defp shipper_label("completed"), do: "Sealed"
  defp shipper_label("in_transit"), do: "Shipped"
  defp shipper_label("awaiting_verification"), do: "Awaiting label scan"
  defp shipper_label("awaiting_packing"), do: "Awaiting packing"
  defp shipper_label("available"), do: "Empty"
  defp shipper_label(status), do: Phoenix.Naming.humanize(status)

  defp pallet_tone("completed"), do: "success"
  defp pallet_tone("draft"), do: "neutral"
  defp pallet_tone(_status), do: "info"

  defp serial_export_path(product, batch, format),
    do:
      ~p"/manufacturer/products/#{product.gtin}/batches/#{batch.batch_no}/serials/export?format=#{format}"

  defp serial_hri_json(product, batch, serial) do
    product
    |> SerialLabelComponents.gs1_text(batch, serial)
    |> ThamaniDawaWeb.Gs1Hri.elements()
    |> Enum.map(fn {_ai, label, value} -> [label, value] end)
    |> Jason.encode!()
  end

  defp serial_state_label("packed"), do: "Packed"
  defp serial_state_label("not_packed"), do: "Not packed"
  defp serial_state_label("damaged"), do: "Damaged"
  defp serial_state_label("unused"), do: "Unused"

  defp serial_state_tone("packed"), do: "success"
  defp serial_state_tone("not_packed"), do: "warning"
  defp serial_state_tone("damaged"), do: "danger"
  defp serial_state_tone("unused"), do: "neutral"

  defp serial_filter_label("all"), do: "All"
  defp serial_filter_label(state), do: serial_state_label(state)

  defp sealed_count(shippers), do: Enum.count(shippers, &(&1.status in @sealed_shipper_statuses))

  defp assign_pallet_po(socket, po) do
    socket
    |> assign(:pallet_po, po)
    |> assign(:pallet_form, to_form(%{"order_number" => po}, as: :pallet))
  end

  defp parse_id(id) do
    case Integer.parse(to_string(id)) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp serials_by_shipper(by_serial) do
    by_serial
    |> Enum.group_by(fn {_serial, shipper} -> shipper.id end, fn {serial, _} -> serial end)
    |> Map.new(fn {id, serials} -> {id, Enum.sort(serials)} end)
  end

  defp shipper_units(shipper, serials_by_shipper) do
    case Map.get(serials_by_shipper, shipper.id, []) do
      [] -> shipper.count_of_trade_items || 0
      serials -> length(serials)
    end
  end

  defp pallet_units(pallet, serials_by_shipper),
    do: pallet.shipper_ssccs |> Enum.map(&shipper_units(&1, serials_by_shipper)) |> Enum.sum()

  defp pallet_group_of(groups, id),
    do: Enum.find(groups || [], fn group -> Enum.any?(group.shippers, &(&1.id == id)) end)

  defp suggested_pallet_po(groups, selection) do
    (groups || [])
    |> Enum.flat_map(& &1.shippers)
    |> Enum.filter(&MapSet.member?(selection, &1.id))
    |> Manufacturing.suggested_po()
    |> Kernel.||("")
  end

  defp pallet_selected_units(groups, selection) do
    (groups || [])
    |> Enum.flat_map(& &1.shippers)
    |> Enum.filter(&MapSet.member?(selection, &1.id))
    |> Enum.map(&(&1.count_of_trade_items || 0))
    |> Enum.sum()
  end

  defp pallet_error(:empty_pallet), do: "Pick at least one shipper for the pallet."

  defp pallet_error(:unconfigured),
    do: "GS1 isn't set up for your organization. Add your GS1 key in organization settings."

  defp pallet_error(reason) when reason in [:unauthorized, :forbidden],
    do: "You don't have permission to build pallets, or GS1 rejected the API key."

  defp pallet_error(:unavailable), do: "We couldn't reach GS1 to mint the pallet SSCC. Try again."

  defp pallet_error(:manufacturing_site_required),
    do: "Choose a manufacturing site with a GLN before building pallets."

  defp pallet_error(:different_destination),
    do: "All shippers on a pallet must go to the same destination."

  defp pallet_error(_reason),
    do: "One of the selected shippers is no longer available. Reopen the picker and try again."

  defp unpalletized_sealed(shippers),
    do:
      Enum.count(
        shippers,
        &(&1.status in @sealed_shipper_statuses and is_nil(&1.manufacturer_pallet_id))
      )

  defp ppb_summary(%{state: :before}), do: {"neutral", "Not reported yet"}
  defp ppb_summary(%{state: :sending}), do: {"info", "Sending reports…"}

  defp ppb_summary(%{state: :ongoing, accepted: accepted, total: total}) when accepted >= total,
    do: {"success", "Up to date"}

  defp ppb_summary(%{state: :ongoing, accepted: accepted, total: total}),
    do: {"info", "#{number(accepted)} of #{plural(total, "report")} sent"}

  defp ppb_summary(%{state: :accepted}), do: {"success", "Up to date"}
  defp ppb_summary(%{state: :paused}), do: {"warning", "Reporting paused"}

  defp ppb_summary(%{state: :failed, failed: failed}),
    do: {"danger", "#{plural(length(failed), "report")} need attention"}

  defp blocker_rows(assigns) do
    ~H"""
    <div :if={@blockers != []} id={@id_prefix <> "-blockers"} class="td-stack">
      <p
        :for={{blocker, index} <- Enum.with_index(@blockers, 1)}
        id={"#{@id_prefix}-blocker-#{index}"}
        class="td-bnr is-warning"
      >
        <.td_icon name="warning-circle" />
        <span>
          {blocker.message}
          <.link
            :if={is_binary(blocker.path) and blocker.path != ""}
            navigate={blocker.path}
            class="td-table-link"
          >
            Open
          </.link>
        </span>
      </p>
    </div>
    """
  end

  defp review_list(assigns) do
    ~H"""
    <dl class="td-kv-list">
      <div>
        <dt>Planned quantity</dt>
        <dd>{number(@review.planned_quantity || "—")}</dd>
      </div>
      <div>
        <dt>Serials generated</dt>
        <dd>{number(@review.generated)}</dd>
      </div>
      <div>
        <dt>{String.capitalize(packed_word(@batch))}</dt>
        <dd>{number(@review.packed)}</dd>
      </div>
      <div>
        <dt>Declared damaged</dt>
        <dd>{@review.damaged}</dd>
      </div>
      <div>
        <dt>Declared unused</dt>
        <dd>{number(@review.unused)}</dd>
      </div>
      <div>
        <dt>Not packed</dt>
        <dd>{number(@review.outstanding)}</dd>
      </div>
      <div>
        <dt>Sealed shippers</dt>
        <dd>{number(@review.completed_shippers)}</dd>
      </div>
      <div :if={Map.get(@review, :allocated_unused_shipper_codes, []) != []}>
        <dt>Allocated, unused SSCCs</dt>
        <dd class="td-batch-code">{Enum.join(@review.allocated_unused_shipper_codes, ", ")}</dd>
      </div>
    </dl>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :next, next_step(assigns))

    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/batches/#{@batch.id}"}
      crumb="Batch"
      crumb_parent="Inventory"
      back={~p"/manufacturer/inventory"}
      back_label="Back to inventory"
    >
      <section id="batch-detail" class="td-recipe td-list-page td-detail-page">
        <.td_page_header title={"Batch #{@batch.batch_no}"}>
          <:status>
            <span :if={@status.needs_attention?} id="batch-attention">
              <.td_badge tone="warning" label="Needs attention" />
            </span>
          </:status>
          <:meta>
            <span id="batch-identity" class="td-batch-identity">
              <.link navigate={~p"/manufacturer/products/#{@product.id}"} class="td-batch-product">
                {@product.name}
              </.link>
              <span class="td-batch-code">GTIN {@product.gtin}</span>
            </span>
          </:meta>
          <:actions>
            <.td_button
              :if={@status.lifecycle != :completed and not @batch.shipper_labels_requested}
              id="batch-edit-shipment"
              label="Edit shipment details"
              glyph="pencil-simple"
              navigate={edit_shipment_path(@batch.id, @return_to)}
            />
            <.td_button
              :if={is_nil(@batch.packing_confirmed_at) and is_nil(@batch.manufacturing_completed_at)}
              id="batch-add-serials"
              label="Add serials"
              phx-click="open_add_serials"
            />
            <.td_button
              :if={@status.stage == :ready_to_confirm_packing}
              id="batch-mark-packing-done"
              label="Mark packing done"
              glyph="check-circle"
              phx-click="open_packing"
            />
            <div
              id="batch-lifecycle"
              class="td-steps"
              aria-label={"Batch stage: #{lifecycle_label(@status.stage)}"}
            >
              <.td_step
                :for={{step, index} <- Enum.with_index(lifecycle_steps(), 1)}
                id={"batch-step-#{step}"}
                number={index}
                label={step_label(step)}
                state={step_state(@status.stage, step)}
              />
            </div>
          </:actions>
        </.td_page_header>

        <nav id="batch-tabs" class="td-tabs" aria-label="Batch sections">
          <.td_tab
            id="batch-tab-overview"
            label="Overview"
            active={@tab == "overview"}
            aria-current={@tab == "overview" && "page"}
            patch={batch_tab_path(@batch.id, "overview", @return_to)}
          />
          <.td_tab
            id="batch-tab-serials"
            label="Serials"
            count={@serial_counts["all"]}
            active={@tab == "serials"}
            aria-current={@tab == "serials" && "page"}
            patch={batch_tab_path(@batch.id, "serials", @return_to)}
          />
          <.td_tab
            id="batch-tab-shippers"
            label="Shippers"
            count={length(@shippers)}
            active={@tab == "shippers"}
            aria-current={@tab == "shippers" && "page"}
            patch={batch_tab_path(@batch.id, "shippers", @return_to)}
          />
          <.td_tab
            id="batch-tab-pallets"
            label="Pallets"
            count={length(@pallets)}
            active={@tab == "pallets"}
            aria-current={@tab == "pallets" && "page"}
            patch={batch_tab_path(@batch.id, "pallets", @return_to)}
          />
          <.td_tab
            id="batch-tab-reporting"
            label="TNT reporting"
            active={@tab == "reporting"}
            aria-current={@tab == "reporting" && "page"}
            patch={batch_tab_path(@batch.id, "reporting", @return_to)}
          />
        </nav>

        <div id="batch-body" class="td-batch-body">
          <%= case @tab do %>
            <% "overview" -> %>
              {render_overview(assigns)}
            <% "serials" -> %>
              {render_serials(assigns)}
            <% "shippers" -> %>
              {render_shippers(assigns)}
            <% "pallets" -> %>
              {render_pallets(assigns)}
            <% "reporting" -> %>
              {render_reporting(assigns)}
          <% end %>
        </div>
      </section>

      <.td_drawer
        :if={@preview_serial}
        id="serial-preview-drawer"
        title={"Serial #{@preview_serial.serial}"}
        subtitle={"#{@product.name} · Batch #{@batch.batch_no}"}
        on_close="close_serial_preview"
      >
        <div id="serial-preview-label" class="td-serial-preview">
          <.serial_label
            id={"serial-preview-label-#{@preview_serial.id}"}
            product={@product}
            batch={@batch}
            serial={@preview_serial}
          />
        </div>
        <div id="serial-preview-downloads" class="flex flex-wrap gap-td-2">
          <.td_button
            :for={format <- ~w(svg png pdf)}
            id={"serial-preview-download-#{format}"}
            type="button"
            glyph="download-simple"
            label={String.upcase(format)}
            tip={"Save this label as #{String.upcase(format)}"}
            phx-hook="SerialLabelExport"
            data-format={format}
            data-serial={@preview_serial.serial}
            data-name={@product.name}
            data-gs1-text={SerialLabelComponents.gs1_text(@product, @batch, @preview_serial)}
            data-hri={serial_hri_json(@product, @batch, @preview_serial)}
          />
        </div>
        <div class="td-kv-list">
          <div class="td-kv">
            <span class="td-kv-label">Status</span>
            <span id="serial-preview-status" class="td-kv-value">
              <.td_badge
                tone={serial_state_tone(@preview_serial.state)}
                label={serial_state_label(@preview_serial.state)}
              />
            </span>
          </div>
          <div class="td-kv">
            <span class="td-kv-label">Shipper</span>
            <span id="serial-preview-shipper" class="td-kv-value is-mono">
              <.link
                :if={@preview_serial.shipper_id}
                navigate={~p"/manufacturer/aggregations/ssccs/#{@preview_serial.shipper_id}"}
                class="td-table-link"
              >
                {@preview_serial.shipper_code || "View shipper"}
              </.link>
              <span :if={!@preview_serial.shipper_id}>Not packed</span>
            </span>
          </div>
        </div>
        <section id="serial-preview-events">
          <h3 class="td-batch-section-title">TNT events</h3>
          <ul :if={serial_events(@events, @preview_serial.serial) != []} class="td-kv-list">
            <li
              :for={event <- serial_events(@events, @preview_serial.serial)}
              id={"serial-preview-event-#{event.id}"}
              class="td-kv"
            >
              <span class="td-kv-label">
                {EpcisReporting.business_step_label(event)} · {EpcisReporting.format_eat(
                  event.occurred_at
                )}
              </span>
              <span class="td-kv-value">
                <.td_badge
                  tone={event.status |> EpcisReporting.display_status() |> elem(1)}
                  label={event.status |> EpcisReporting.display_status() |> elem(0)}
                />
              </span>
            </li>
          </ul>
          <p :if={serial_events(@events, @preview_serial.serial) == []} class="td-note">
            No TNT events name this serial yet.
          </p>
        </section>
      </.td_drawer>

      <.td_modal
        :if={@add_serials_open?}
        id="batch-add-serials-modal"
        show
        title="Add serials"
        subtitle={"Generate more serials for batch #{@batch.batch_no}. Existing serials will stay unchanged."}
        on_cancel={JS.push("cancel_add_serials")}
      >
        <:body>
          <.form for={@add_serials_form} id="batch-add-serials-form" phx-submit="add_serials">
            <.input
              field={@add_serials_form[:quantity]}
              type="number"
              min="1"
              label="Additional quantity"
              required
            />
          </.form>
        </:body>
        <:footer>
          <.td_button id="batch-add-serials-cancel" label="Cancel" phx-click="cancel_add_serials" />
          <.td_button
            id="batch-add-serials-submit"
            variant="primary"
            label="Generate serials"
            type="submit"
            form="batch-add-serials-form"
            phx-disable-with="Queuing…"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@declare_kind}
        id="batch-declare-modal"
        show
        title={"Write off #{plural(MapSet.size(@selected_serials), "serial")}"}
        subtitle={"#{@product.name} · #{@batch.batch_no}"}
        on_cancel={JS.push("cancel_declare")}
      >
        <:body>
          <.form
            for={@declare_form}
            id="batch-declare-form"
            class="td-stack"
            phx-change="declare_note"
            phx-submit="confirm_declare"
          >
            <div class="td-stack">
              <span class="td-field-label">Declare as</span>
              <.td_segmented>
                <.td_segment
                  :for={kind <- ~w(damaged unused)}
                  id={"batch-declare-kind-#{kind}"}
                  label={String.capitalize(kind)}
                  active={@declare_kind == kind}
                  aria-pressed={to_string(@declare_kind == kind)}
                  phx-click="set_declare_kind"
                  phx-value-mode={kind}
                />
              </.td_segmented>
              <p id="batch-declare-help" class="td-note">{declare_help(@declare_kind)}</p>
            </div>
            <div id="batch-declare-serials" class="td-batch-declare-list">
              <span
                :for={serial <- @selected_serials |> Enum.sort() |> Enum.take(4)}
                class="td-batch-code"
              >
                {serial}
              </span>
              <span :if={MapSet.size(@selected_serials) > 4} class="td-note">
                and {number(MapSet.size(@selected_serials) - 4)} more
              </span>
            </div>
            <.td_textarea
              field={@declare_form[:note]}
              id="batch-declare-note"
              label="Note"
              optional
              rows="3"
              placeholder="What happened?"
            />
            <p
              :for={{message, index} <- Enum.with_index(@declare_errors, 1)}
              id={"batch-declare-error-#{index}"}
              class="td-bnr is-warning"
            >
              <.td_icon name="warning-circle" /> <span>{message}</span>
            </p>
          </.form>
        </:body>
        <:footer>
          <.td_button
            id="batch-declare-cancel"
            label="Cancel"
            phx-click="cancel_declare"
          />
          <.td_button
            id="batch-declare-confirm"
            type="submit"
            form="batch-declare-form"
            variant={if(@declare_kind == "damaged", do: "danger", else: "primary")}
            label={"Declare #{number(MapSet.size(@selected_serials))} #{@declare_kind}"}
            phx-disable-with="Declaring…"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@pallet_groups}
        id="batch-pallet-modal"
        show
        class="is-tall"
        title="Build a pallet"
        subtitle={"Pick the sealed shippers from #{@batch.batch_no} to join on one pallet."}
        on_cancel={JS.push("close_pallet_builder")}
      >
        <:body>
          <div :if={@pallet_groups == []} id="batch-pallet-modal-empty" class="td-note">
            No sealed shippers from this batch are free to palletize. Shippers already on a pallet,
            on a shipment, or held in another draft don't appear here.
          </div>

          <div :if={@pallet_error} id="batch-pallet-error" class="td-ban is-danger mb-3">
            <.td_icon name="warning-circle" class="size-4" />
            <span>{@pallet_error}</span>
          </div>

          <p :if={length(@pallet_groups) > 1} class="td-note mb-3">
            Shippers on one pallet must share a destination, so you can pick from one group at a time.
          </p>

          <section
            :for={group <- @pallet_groups}
            id={"batch-pallet-group-#{group.key |> :erlang.phash2()}"}
            class="mb-4"
          >
            <div class="flex items-center justify-between gap-3 mb-2">
              <div>
                <b>{group.name}</b>
                <span :if={group.gln} class="td-mono td-sub">{group.gln}</span>
                <span :if={group.address} class="td-sub td-s12">{group.address}</span>
              </div>
              <.td_button
                id={"batch-pallet-group-toggle-#{group.key |> :erlang.phash2()}"}
                label={
                  if MapSet.equal?(@pallet_selection, MapSet.new(group.shippers, & &1.id)),
                    do: "Clear",
                    else: "Select all #{number(length(group.shippers))}"
                }
                phx-click="toggle_pallet_group"
                phx-value-key={group.key}
              />
            </div>

            <div class="td-card">
              <div class="td-table">
                <table>
                  <thead>
                    <tr>
                      <th><span class="sr-only">Select</span></th>
                      <th>Shipper SSCC</th>
                      <th>Order</th>
                      <th class="is-num">Units</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={shipper <- group.shippers}
                      id={"batch-pallet-shipper-#{shipper.id}"}
                      class="is-link"
                      phx-click="toggle_pallet_shipper"
                      phx-value-id={shipper.id}
                    >
                      <td>
                        <input
                          type="checkbox"
                          id={"batch-pallet-check-#{shipper.id}"}
                          checked={MapSet.member?(@pallet_selection, shipper.id)}
                          aria-label={"Select shipper #{shipper.code}"}
                          class="pointer-events-none"
                          tabindex="-1"
                        />
                      </td>
                      <td class="td-mono">{shipper.code}</td>
                      <td>{shipper.order_number || "—"}</td>
                      <td class="is-num">{number(shipper.count_of_trade_items || 0)}</td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>
          </section>

          <.form
            :if={@pallet_groups != []}
            for={@pallet_form}
            id="batch-pallet-form"
            phx-change="pallet_po"
            phx-submit="build_pallet"
          >
            <.input
              field={@pallet_form[:order_number]}
              type="text"
              label="Order number (optional)"
            />
          </.form>
        </:body>
        <:footer>
          <span id="batch-pallet-selection-summary" class="td-note mr-auto">
            {plural(MapSet.size(@pallet_selection), "shipper")} · {plural(
              pallet_selected_units(@pallet_groups, @pallet_selection),
              "unit"
            )}
          </span>
          <.td_button id="batch-pallet-cancel" label="Cancel" phx-click="close_pallet_builder" />
          <.td_button
            id="batch-pallet-submit"
            variant="primary"
            label="Create pallet SSCC"
            type="submit"
            form="batch-pallet-form"
            disabled={MapSet.size(@pallet_selection) == 0}
            phx-disable-with="Creating"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@packing_open?}
        id="batch-packing-modal"
        show
        title={"Mark packing done for #{@batch.batch_no}?"}
        subtitle="Check the figures before closing the packing stage."
        on_cancel={JS.push("cancel_packing")}
      >
        <:body>
          <div class="td-stack">
            {blocker_rows(%{blockers: @packing_blockers, id_prefix: "batch-packing"})}
            {if @packing_blockers == [],
              do: review_list(%{review: @packing_review, batch: @batch})}
            <p class="td-note">{@packing_review.policy}</p>
          </div>
        </:body>
        <:footer>
          <.td_button
            id="batch-packing-cancel"
            variant="secondary"
            label="Cancel"
            phx-click="cancel_packing"
          />
          <.td_button
            :if={@packing_blockers == []}
            id="batch-packing-confirm"
            variant="primary"
            label="Mark packing done"
            phx-click="confirm_packing"
            phx-disable-with="Confirming…"
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@complete_open?}
        id="batch-complete-modal"
        show
        title={"Complete batch #{@batch.batch_no}?"}
        subtitle="Check the figures below before closing manufacturing."
        on_cancel={JS.push("cancel_complete")}
      >
        <:body>
          <div class="td-stack">
            {blocker_rows(%{blockers: @completion_blockers, id_prefix: "batch-complete"})}
            {if @completion_blockers == [],
              do: review_list(%{review: @complete_review, batch: @batch})}
            <p class="td-note">{@complete_review.policy}</p>
          </div>
        </:body>
        <:footer>
          <.td_button
            id="batch-complete-cancel"
            variant="secondary"
            label="Cancel"
            phx-click="cancel_complete"
          />
          <.td_button
            :if={@completion_blockers == []}
            id="batch-complete-confirm"
            variant="primary"
            label="Complete batch"
            phx-click="confirm_complete"
            phx-disable-with="Completing…"
          />
        </:footer>
      </.td_modal>

      <ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel.modal
        :if={@label_pallet}
        pallet={@label_pallet}
        on_cancel={JS.push("close_pallet_label")}
      />

      <ThamaniDawaWeb.ManufacturerSsccLive.Label.modal
        :if={@label_sscc}
        sscc={@label_sscc}
        product_name={@product.name}
        batch_count={length(@shippers)}
        on_cancel={JS.push("close_shipper_label")}
      />

      <.td_modal
        :if={@all_shipper_labels}
        id="batch-all-shipper-labels-modal"
        show
        width={480}
        title="All shipper labels"
        subtitle={"#{plural(length(@all_shipper_labels), "label")} · batch #{@batch.batch_no}"}
        on_cancel={JS.push("close_all_shipper_labels")}
      >
        <:body>
          <div id="batch-all-shipper-labels" class="flex flex-col items-center gap-td-4">
            <ThamaniDawaWeb.ManufacturerSsccLive.Label.sheet
              :for={sscc <- @all_shipper_labels}
              sscc={sscc}
              product_name={@product.name}
              id_prefix="batch-all-sscc-label"
            />
          </div>
        </:body>
        <:footer>
          <.td_button type="button" label="Cancel" phx-click="close_all_shipper_labels" />
          <.td_button
            id="batch-print-all-shipper-labels"
            type="button"
            variant="primary"
            glyph="printer"
            label={"Print #{plural(length(@all_shipper_labels), "label")}"}
            phx-hook="PrintAllLabels"
            data-print-container="#batch-all-shipper-labels"
            data-print-target=".printable-sscc-label"
            data-label-size="100mm auto"
            data-print-title={"#{@product.gtin}-#{@batch.batch_no}-shipper-labels"}
          />
        </:footer>
      </.td_modal>
    </Layouts.manufacturer_shell>
    """
  end

  defp render_overview(assigns) do
    assigns =
      assigns
      |> assign(:r, assigns.status.reconciliation)
      |> assign(:left, left_to_pack(assigns.status))
      |> assign(:checked, checked_shippers(assigns.shippers))
      |> then(&assign(&1, :percent, overview_percent(&1)))
      |> assign(:ppb, ppb_summary(assigns.report))
      |> assign(:leftover?, leftover?(assigns))
      |> then(&assign(&1, :shipper_total, shipper_total(&1.batch, &1.shippers, &1.left)))

    ~H"""
    <div class="td-batch-overview">
      <section id="batch-next-step" class="td-batch-card td-batch-next">
        <header class="td-batch-next-head">
          <div class="td-batch-next-copy">
            <h2 id="batch-next-title">{@next.title}</h2>
            <p :if={@next[:hint]} id="batch-next-hint">{@next.hint}</p>
          </div>
          <%= cond do %>
            <% @next[:event] -> %>
              <.td_button
                id="batch-primary-action"
                variant="primary"
                label={@next.label}
                phx-click={@next.event}
                phx-disable-with="Working…"
              />
            <% @next[:navigate] -> %>
              <.td_button
                id="batch-primary-action"
                variant={if(@next[:secondary?], do: "secondary", else: "primary")}
                label={@next.label}
                navigate={@next.navigate}
              />
            <% true -> %>
          <% end %>
        </header>

        <div class="td-batch-next-body">
          <div :if={@r.generated > 0} id="batch-pack-progress" class="td-batch-progress">
            <div class="td-batch-stats">
              <div id="batch-progress-packed" class="td-batch-stat">
                <%= if pre_assigned?(@batch) do %>
                  <span class="td-batch-stat-value">
                    {elem(@checked, 0)}<small> of {elem(@checked, 1)}</small>
                  </span>
                  <span class="td-batch-stat-label">shippers checked</span>
                <% else %>
                  <span class="td-batch-stat-value">
                    {number(@r.packed)}<small> of {number(@r.generated)}</small>
                  </span>
                  <span class="td-batch-stat-label">serials {packed_word(@batch)}</span>
                <% end %>
              </div>
              <div
                :if={@shipper_total && not pre_assigned?(@batch)}
                id="batch-progress-shippers"
                class="td-batch-stat is-end"
              >
                <span class="td-batch-stat-value">
                  {number(elem(@shipper_total, 0))}<small> of {number(elem(@shipper_total, 1))}</small>
                </span>
                <span class="td-batch-stat-label">shippers sealed</span>
              </div>
              <div
                :if={pre_assigned?(@batch)}
                id="batch-progress-remaining"
                class="td-batch-stat is-end"
              >
                <span class="td-batch-stat-value">{elem(@checked, 1) - elem(@checked, 0)}</span>
                <span class="td-batch-stat-label">left to check</span>
              </div>
            </div>
            <div
              class="td-batch-progress-track"
              role="progressbar"
              aria-valuemin="0"
              aria-valuemax="100"
              aria-valuenow={@percent}
              aria-label={
                if(pre_assigned?(@batch), do: "Shippers checked", else: "Serials accounted for")
              }
            >
              <%= if pre_assigned?(@batch) do %>
                <div class="td-batch-progress-fill" style={"width: #{@percent}%"}></div>
              <% else %>
                <div
                  class="td-batch-progress-fill"
                  style={"width: #{share(@r.packed, @r.generated)}%"}
                >
                </div>
                <div
                  class="td-batch-progress-fill is-damaged"
                  style={"width: #{share(@r.damaged, @r.generated)}%"}
                >
                </div>
                <div
                  class="td-batch-progress-fill is-written-off"
                  style={"width: #{share(@r.unused, @r.generated)}%"}
                >
                </div>
              <% end %>
            </div>
            <p
              :if={@r.damaged + @r.unused > 0}
              id="batch-progress-written-off"
              class="td-batch-progress-legend"
            >
              <span class="td-batch-key is-packed"></span>
              Packed <span :if={@r.damaged > 0} class="td-batch-key is-damaged"></span>
              <span :if={@r.damaged > 0}>{@r.damaged} damaged</span>
              <span :if={@r.unused > 0} class="td-batch-key is-unused"></span>
              <span :if={@r.unused > 0}>{number(@r.unused)} unused</span>
            </p>
          </div>

          <div :if={@leftover?} id="batch-outstanding" class="td-batch-leftover">
            <div class="td-batch-next-copy">
              <b>{plural(Map.get(@serial_counts, "not_packed", 0), "serial")} not packed</b>
              <span class="td-note">Pack them, or write them off as damaged or unused.</span>
            </div>
            <.td_button
              id="batch-review-outstanding"
              label={"Write off #{plural(Map.get(@serial_counts, "not_packed", 0), "serial")}"}
              phx-click="review_outstanding"
            />
          </div>

          <ul
            :if={@r.open_sessions > 0 or @r.awaiting_verification > 0}
            id="batch-attention-list"
            class="td-batch-attention"
          >
            <li :if={@r.open_sessions > 0} id="batch-unresolved-open-sessions">
              <.link navigate={batch_aggregation_path(@batch.id, @return_to)} class="td-table-link">
                {plural(@r.open_sessions, "open shipper session")}
              </.link>
              <span class="td-note"> · finish and verify the shipper</span>
            </li>
            <li :if={@r.awaiting_verification > 0} id="batch-unresolved-awaiting">
              <.link
                patch={batch_tab_path(@batch.id, "shippers", @return_to)}
                class="td-table-link"
              >
                {plural(@r.awaiting_verification, "shipper")} waiting for a label scan
              </.link>
            </li>
          </ul>
        </div>
      </section>

      <section id="batch-summary" class="td-batch-card" aria-labelledby="batch-summary-title">
        <header class="td-card-header">
          <h2 id="batch-summary-title">Details</h2>
        </header>
        <dl class="td-batch-facts">
          <div id="batch-fact-expires">
            <dt>Expires</dt>
            <dd>{ThamaniDawaWeb.TimeFormat.date(@batch.expiry_date)}</dd>
            <dd :if={expiry_note(@batch.expiry_date)} class="td-note">
              {expiry_note(@batch.expiry_date)}
            </dd>
          </div>
          <div id="batch-fact-produced">
            <dt>Produced</dt>
            <dd>{ThamaniDawaWeb.TimeFormat.date(@batch.production_date)}</dd>
          </div>
          <div :if={@batch.packs_per_shipper} id="batch-fact-pack-size">
            <dt>Pack size</dt>
            <dd>{number(@batch.packs_per_shipper)} units per shipper</dd>
          </div>
          <div :if={@batch.order_number} id="batch-fact-order">
            <dt>Order</dt>
            <dd class="td-batch-code">{@batch.order_number}</dd>
          </div>
          <div>
            <dt>TNT reporting</dt>
            <dd>
              <.link
                id="batch-ppb-line"
                patch={batch_tab_path(@batch.id, "reporting", @return_to)}
                class={["td-batch-ppb", "is-#{elem(@ppb, 0)}"]}
              >
                <.td_icon :if={elem(@ppb, 0) == "success"} name="check" class="size-3.5" />
                <span>{elem(@ppb, 1)}</span>
              </.link>
            </dd>
          </div>
        </dl>
      </section>
    </div>
    """
  end

  defp render_serials(assigns) do
    assigns =
      assign(
        assigns,
        :declarable?,
        assigns.status.lifecycle != :completed and
          Map.get(assigns.serial_counts, "not_packed", 0) > 0
      )

    ~H"""
    <section id="batch-serials" class="td-batch-section">
      <div :if={@declarable?} id="batch-write-off-scan" class="flex flex-col gap-2">
        <label class="td-field" for="batch-write-off-scan-input">
          <span class="td-field-label">Scan damaged or unused packs</span>
          <input
            id="batch-write-off-scan-input"
            type="text"
            class="td-field-control font-mono"
            placeholder="Scan a pack's DataMatrix to add it to the write-off list…"
            autocomplete="off"
            phx-hook="ScanCapture"
            data-scan-event="scan_write_off"
          />
        </label>
        <div
          :if={@write_off_scan}
          id="batch-write-off-feedback"
          role="status"
          aria-live="polite"
          class={["td-bnr", if(@write_off_scan.tone == :ok, do: "is-success", else: "is-danger")]}
        >
          <.td_icon
            name={if(@write_off_scan.tone == :ok, do: "check-circle", else: "warning-circle")}
            class="size-4"
          />
          <p>
            <b>{@write_off_scan.title}</b>
            <span :if={@write_off_scan.detail}>{" "}{@write_off_scan.detail}</span>
          </p>
        </div>
      </div>
      <div
        :if={MapSet.size(@selected_serials) > 0}
        id="batch-selection-bar"
        class="td-batch-toolbar td-batch-selection"
        role="region"
        aria-label="Selected serials"
      >
        <span class="td-batch-selection-count">
          <b id="batch-selection-count">{number(MapSet.size(@selected_serials))} selected</b>
          <button
            :if={MapSet.size(@selected_serials) < Map.get(@serial_counts, "not_packed", 0)}
            id="batch-select-all-outstanding"
            type="button"
            class="td-table-link"
            phx-click="select_all_outstanding"
          >
            Select all {number(Map.get(@serial_counts, "not_packed", 0))} not packed
          </button>
        </span>
        <span class="td-batch-selection-actions">
          <.td_button id="batch-selection-clear" label="Clear" phx-click="clear_selection" />
          <.td_button
            :if={!@batch.shipper_labels_requested}
            id="batch-pack-selected"
            variant="primary"
            glyph="package"
            label="Pack…"
            tip="Pack the selected serials into a shipper."
            phx-click="pack_selected"
          />
          <.td_button
            id="batch-mark-unused"
            label="Mark unused…"
            phx-click="open_declare"
            phx-value-mode="unused"
          />
          <.td_button
            id="batch-mark-damaged"
            variant="danger"
            label="Mark damaged…"
            phx-click="open_declare"
            phx-value-mode="damaged"
          />
        </span>
      </div>
      <div :if={MapSet.size(@selected_serials) == 0} class="td-batch-toolbar">
        <div id="batch-serial-filters" aria-label="Filter serials">
          <.td_segmented>
            <.td_segment
              :for={filter <- ~w(all not_packed packed damaged unused)}
              :if={filter in ~w(all not_packed packed) or Map.get(@serial_counts, filter, 0) > 0}
              id={"batch-serial-filter-#{filter}"}
              label={"#{serial_filter_label(filter)} #{number(Map.get(@serial_counts, filter, 0))}"}
              active={@serial_filter == filter}
              aria-pressed={to_string(@serial_filter == filter)}
              phx-click="filter_serials"
              phx-value-mode={filter}
            />
          </.td_segmented>
        </div>
        <form id="batch-serial-search" phx-change="search_serials" phx-submit="search_serials">
          <.td_search
            id="batch-serial-search-input"
            placeholder="Find serial"
            value={@serial_query}
            phx-debounce="200"
            autocomplete="off"
          />
        </form>
        <.td_button
          id="batch-serials-download-csv"
          glyph="download-simple"
          label="CSV"
          tip="Download every serial in this batch as CSV"
          href={serial_export_path(@product, @batch, "csv")}
          download
        />
        <.td_button
          id="batch-serials-download-xlsx"
          glyph="download-simple"
          label="Excel"
          tip="Download every serial in this batch as Excel"
          href={serial_export_path(@product, @batch, "xlsx")}
          download
        />
      </div>

      <div class="td-card">
        <div class="td-table">
          <table>
            <thead>
              <tr>
                <th :if={@declarable?} class="td-batch-check-col">
                  <label :if={@serial_page_declarable != []} class="td-cb">
                    <input
                      id="batch-serial-select-page"
                      type="checkbox"
                      checked={
                        Enum.all?(@serial_page_declarable, &MapSet.member?(@selected_serials, &1))
                      }
                      phx-click="toggle_serial_page"
                      aria-label="Select serials on this page"
                    />
                  </label>
                </th>
                <th>Serial</th>
                <th>Status</th>
                <th>Shipper</th>
              </tr>
            </thead>
            <tbody id="batch-serial-rows" phx-update="stream">
              <tr id="batch-serials-empty" class="hidden only:table-row">
                <td colspan={if(@declarable?, do: 4, else: 3)} class="td-note">No serials match.</td>
              </tr>
              <tr
                :for={{dom_id, row} <- @streams.serials}
                id={dom_id}
                phx-click="preview_serial"
                phx-value-id={row.id}
                class={[
                  "td-row-clickable",
                  MapSet.member?(@selected_serials, row.serial) && "is-selected"
                ]}
              >
                <td :if={@declarable?} class="td-batch-check-col">
                  <label :if={row.state == "not_packed"} class="td-cb">
                    <input
                      id={"select-serial-#{row.id}"}
                      type="checkbox"
                      checked={MapSet.member?(@selected_serials, row.serial)}
                      phx-click="toggle_serial"
                      phx-value-serial={row.serial}
                      aria-label={"Select #{row.serial}"}
                    />
                  </label>
                </td>
                <td class="td-batch-code">
                  <button
                    id={"preview-serial-#{row.id}"}
                    type="button"
                    class="td-table-link td-batch-code"
                    phx-click="preview_serial"
                    phx-value-id={row.id}
                  >
                    {row.serial}
                  </button>
                </td>
                <td>
                  <.td_badge
                    tone={serial_state_tone(row.state)}
                    label={serial_state_label(row.state)}
                  />
                </td>
                <td>
                  <.link
                    :if={row.shipper_id}
                    navigate={~p"/manufacturer/aggregations/ssccs/#{row.shipper_id}"}
                    class="td-table-link td-batch-code"
                  >
                    {row.shipper_code || "View shipper"}
                  </.link>
                  <span :if={!row.shipper_id} class="td-note">—</span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
      <.td_pagination
        id="batch-serials-pagination"
        from={@serial_offset + 1}
        to={@serial_offset + @serial_page_count}
        total={@serials_visible}
        current={@serial_page}
        pages={@serial_pages}
        noun="serials"
        event="serial_page"
      />
      <p :if={@declarable?} class="td-note">
        Scan packs or tick serials that weren't packed to pack them into a shipper, or mark them damaged or unused.
      </p>
    </section>
    """
  end

  defp render_shippers(assigns) do
    assigns =
      assigns
      |> assign(:left, left_to_pack(assigns.status))
      |> assign(:needed, shippers_needed(assigns.batch, left_to_pack(assigns.status)))

    ~H"""
    <section id="batch-shippers" class="td-batch-section">
      <div class="td-batch-toolbar">
        <p id="batch-shippers-summary" class="td-note">
          <b class="td-batch-strong">{plural(length(@shippers), "shipper")}</b>
          · {number(sealed_count(@shippers))} sealed · {number(
            Enum.count(@shippers, & &1.manufacturer_pallet_id)
          )} on a pallet
        </p>
        <div class="flex flex-wrap gap-td-2">
          <.td_button
            :if={@shippers != []}
            id="batch-shippers-print-all"
            glyph="printer"
            label="Print all shipper labels"
            phx-click="open_all_shipper_labels"
          />
          <.td_button
            :if={@shippers != []}
            id="batch-shippers-download-xlsx"
            glyph="download-simple"
            label="Shippers and serials"
            tip="Download every shipper SSCC with its serials as Excel"
            href={
              ~p"/manufacturer/products/#{@product.gtin}/batches/#{@batch.batch_no}/shippers/export"
            }
            download
          />
          <.td_button
            :if={@status.lifecycle != :completed and @left > 0}
            id="batch-shippers-create"
            variant="primary"
            label="Create shippers"
            navigate={batch_aggregation_path(@batch.id, @return_to)}
          />
        </div>
      </div>

      <.td_empty
        :if={@shippers == []}
        id="batch-shippers-empty"
        icon="package"
        title="No shippers yet"
        hint={
          if(@needed,
            do:
              "#{plural(@needed, "shipper")} of #{number(@batch.packs_per_shipper)} units will hold this batch.",
            else: "Create shippers to pack this batch's serials."
          )
        }
      />

      <div :if={@shippers != []} class="td-card">
        <div class="td-table">
          <table>
            <thead>
              <tr>
                <th>SSCC</th>
                <th>Units</th>
                <th>Status</th>
                <th>Pallet</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={shipper <- @shippers} id={"batch-shipper-#{shipper.id}"}>
                <td class="td-batch-code">
                  <.link
                    navigate={~p"/manufacturer/aggregations/ssccs/#{shipper.id}"}
                    class="td-table-link"
                  >
                    {shipper.code}
                  </.link>
                </td>
                <td>
                  {number(shipper.count_of_trade_items || 0)}<span
                    :if={@batch.packs_per_shipper}
                    class="td-note"
                  >/{number(@batch.packs_per_shipper)}</span>
                </td>
                <td>
                  <.td_badge
                    tone={shipper_tone(shipper.status)}
                    label={shipper_label(shipper.status)}
                  />
                </td>
                <td>
                  <.link
                    :if={shipper.manufacturer_pallet_id}
                    id={"batch-shipper-pallet-#{shipper.id}"}
                    patch={batch_tab_path(@batch.id, "pallets", @return_to)}
                    class="td-table-link"
                  >
                    On pallet
                  </.link>
                  <span :if={!shipper.manufacturer_pallet_id} class="td-note">—</span>
                </td>
                <td class="td-row-actions">
                  <.td_button
                    id={"batch-shipper-label-#{shipper.id}"}
                    variant="secondary"
                    glyph="printer"
                    label="Shipper label"
                    phx-click="open_shipper_label"
                    phx-value-id={shipper.id}
                  />
                </td>
              </tr>
              <tr
                :if={(@status.lifecycle != :completed and @needed) && @needed > 0}
                id="batch-shippers-needed"
              >
                <td colspan="5" class="td-note">
                  {if @needed == 1, do: "1 more shipper", else: "#{number(@needed)} more shippers"} needed for the {plural(
                    @left,
                    "serial"
                  )} left to pack
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </section>
    """
  end

  defp render_pallets(assigns) do
    assigns = assign(assigns, :ready, unpalletized_sealed(assigns.shippers))

    ~H"""
    <section id="batch-pallets" class="td-batch-section">
      <div class="td-batch-toolbar">
        <p id="batch-pallets-summary" class="td-note">
          <%= if @ready > 0 do %>
            <b class="td-batch-strong">{plural(@ready, "sealed shipper")}</b> ready to palletize
          <% else %>
            No sealed shippers waiting for a pallet
          <% end %>
        </p>
        <div :if={@ready > 0} class="flex items-center gap-2">
          <.td_button
            id="batch-pallets-scan"
            label="Scan to build"
            navigate={
              ~p"/manufacturer/aggregations/pallets/new?#{%{q: @batch.batch_no, return_to: ~p"/manufacturer/batches/#{@batch.id}?tab=pallets"}}"
            }
            tip="Open the full pallet builder to scan shipper labels."
            tip_align="end"
          />
          <.td_button
            id="batch-pallets-build"
            variant="primary"
            label="Build pallet"
            glyph="plus"
            phx-click="open_pallet_builder"
          />
        </div>
      </div>

      <.td_empty
        :if={@pallets == []}
        id="batch-pallets-empty"
        icon="stack"
        title="No pallets yet"
        hint="Pallets group sealed shippers for dispatch. Each pallet gets its own SSCC and label."
      />

      <div :if={@pallets != []} class="td-card" id="batch-pallets-table">
        <div class="td-table">
          <table>
            <thead>
              <tr>
                <th class="w-8"><span class="sr-only">Expand</span></th>
                <th>SSCC</th>
                <th class="is-num">Shippers</th>
                <th class="is-num">Units</th>
                <th>Status</th>
                <th><span class="sr-only">Actions</span></th>
              </tr>
            </thead>
            <tbody :for={pallet <- @pallets} id={"batch-pallet-group-row-#{pallet.id}"}>
              <tr
                id={"batch-pallet-#{pallet.id}"}
                class="is-link"
                phx-click="toggle_pallet"
                phx-value-id={pallet.id}
                aria-expanded={to_string(@open_pallet_id == pallet.id)}
              >
                <td>
                  <.td_icon
                    name={if @open_pallet_id == pallet.id, do: "caret-down", else: "caret-right"}
                    class="size-4 transition-transform"
                  />
                </td>
                <td class="td-batch-code">{pallet.code || "Draft pallet"}</td>
                <td class="is-num">{number(length(pallet.shipper_ssccs))}</td>
                <td class="is-num">{number(pallet_units(pallet, @serials_by_shipper))}</td>
                <td>
                  <.td_badge
                    tone={pallet_tone(pallet.status)}
                    label={Phoenix.Naming.humanize(pallet.status)}
                  />
                </td>
                <td class="td-row-actions">
                  <.td_button
                    :if={pallet.code}
                    id={"batch-pallet-label-#{pallet.id}"}
                    glyph="printer"
                    label="Print label"
                    phx-click={JS.push("open_pallet_label", value: %{id: pallet.id})}
                  />
                  <.td_button
                    id={"batch-pallet-view-#{pallet.id}"}
                    label="View pallet"
                    navigate={
                      ThamaniDawaWeb.ReturnTo.with_query(
                        ~p"/manufacturer/aggregations/pallets/#{pallet.id}",
                        batch_tab_path(@batch.id, "pallets", @return_to)
                      )
                    }
                  />
                </td>
              </tr>

              <tr
                :if={@open_pallet_id == pallet.id}
                id={"batch-pallet-detail-#{pallet.id}"}
                class="td-expand-row"
              >
                <td colspan="6" class="!p-0">
                  <div class="bg-[var(--color-td-wash)] px-6 py-4">
                    <p class="td-note mb-2">Shipper SSCCs on this pallet</p>
                    <table class="td-rows">
                      <thead>
                        <tr>
                          <th>Shipper SSCC</th>
                          <th>Batch</th>
                          <th class="is-num">Serials</th>
                          <th><span class="sr-only">Actions</span></th>
                        </tr>
                      </thead>
                      <tbody :for={shipper <- pallet.shipper_ssccs}>
                        <tr id={"batch-pallet-shipper-row-#{shipper.id}"}>
                          <td class="td-mono">{shipper.code}</td>
                          <td class="td-mono">{shipper.batch || "—"}</td>
                          <td class="is-num">
                            {number(shipper_units(shipper, @serials_by_shipper))}
                          </td>
                          <td class="td-row-actions">
                            <.td_button
                              :if={Map.get(@serials_by_shipper, shipper.id, []) != []}
                              id={"batch-pallet-shipper-serials-#{shipper.id}"}
                              label={
                                if @open_serials_shipper_id == shipper.id,
                                  do: "Hide serials",
                                  else: "Show serials"
                              }
                              phx-click={JS.push("toggle_shipper_serials", value: %{id: shipper.id})}
                            />
                            <.td_button
                              :if={Enum.any?(@shippers, &(&1.id == shipper.id))}
                              id={"batch-pallet-shipper-label-#{shipper.id}"}
                              glyph="printer"
                              label="Label"
                              phx-click={JS.push("open_shipper_label", value: %{id: shipper.id})}
                            />
                            <.td_button
                              id={"batch-pallet-shipper-open-#{shipper.id}"}
                              label="Open"
                              navigate={~p"/manufacturer/sscc/#{shipper.id}/serials"}
                            />
                          </td>
                        </tr>
                        <tr
                          :if={@open_serials_shipper_id == shipper.id}
                          id={"batch-pallet-shipper-serial-list-#{shipper.id}"}
                        >
                          <td colspan="4">
                            <div class="flex flex-wrap gap-1.5 py-1">
                              <span
                                :for={serial <- Map.get(@serials_by_shipper, shipper.id, [])}
                                class="td-mono td-chip"
                              >
                                {serial}
                              </span>
                            </div>
                          </td>
                        </tr>
                      </tbody>
                    </table>
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </section>
    """
  end

  defp render_reporting(assigns) do
    assigns =
      assigns
      |> assign(:r, assigns.status.reconciliation)
      |> assign(
        :rows,
        if(assigns.report.state == :before, do: [], else: report_rows(assigns.events))
      )
      |> assign(:paused?, Organizations.epcis_tier_paused?(assigns.organization, "manufacturer"))

    ~H"""
    <section id="batch-reporting" class="td-batch-section">
      <div
        id="batch-reporting-status"
        class={[
          "td-batch-report",
          "is-#{report_tone(@report)}"
        ]}
      >
        <span class="td-batch-report-icon" aria-hidden="true">
          <.td_icon name={
            case @report.state do
              :before -> "clock"
              :sending -> "arrows-clockwise"
              :ongoing -> if(caught_up?(@report), do: "check", else: "arrows-clockwise")
              :accepted -> "check"
              :paused -> "pause"
              :failed -> "warning-circle"
            end
          } />
        </span>
        <div class="td-batch-report-copy">
          <%= case @report.state do %>
            <% :before -> %>
              <h2>Not reported yet</h2>
              <p>Everything below is sent to TNT when you complete the batch.</p>
            <% :sending -> %>
              <h2>Sending to TNT</h2>
              <p>{number(@report.accepted)} of {plural(@report.total, "report")} accepted</p>
            <% :ongoing -> %>
              <h2>Reporting as you go</h2>
              <p>
                {number(@report.accepted)} of {plural(@report.total, "report")} accepted. New steps are sent as you do them; the rest goes when you complete the batch.
              </p>
            <% :accepted -> %>
              <h2>Reported to TNT</h2>
              <p>
                All {plural(@report.total, "report")} accepted<span :if={@report.last_accepted_at}> · {ThamaniDawaWeb.TimeFormat.datetime(
                  @report.last_accepted_at
                )}</span>
              </p>
            <% :paused -> %>
              <h2>Reporting paused</h2>
              <p>Reports stay queued until your TNT API key is updated.</p>
            <% :failed -> %>
              <h2>
                TNT rejected {number(length(@report.failed))} of {plural(@report.total, "report")}
              </h2>
              <p>
                {number(@report.accepted)} accepted. Fix the cause, then resubmit from TNT reporting.
              </p>
          <% end %>
        </div>
        <.td_button
          :if={@report.state == :failed}
          id="batch-reporting-open"
          variant="primary"
          label="Open TNT reporting"
          navigate={~p"/manufacturer/epcis"}
        />
        <div
          :if={@report.state in [:sending, :ongoing] and @report.total > 0}
          id="batch-reporting-progress"
          class="td-batch-progress td-batch-report-progress"
        >
          <div
            class="td-batch-progress-track"
            role="progressbar"
            aria-valuemin="0"
            aria-valuemax={@report.total}
            aria-valuenow={@report.accepted}
            aria-label="Reports accepted by TNT"
          >
            <div
              class="td-batch-progress-fill"
              style={"width: #{round(@report.accepted * 100 / @report.total)}%"}
            >
            </div>
          </div>
        </div>
      </div>

      <p :if={@paused?} id="batch-reporting-paused" class="td-bnr is-warning">
        <.td_icon name="warning-circle" /> Reporting paused: update your TNT API key.
        <.link
          :if={@admin?}
          navigate={~p"/manufacturer/settings?tab=integrations"}
          class="td-table-link"
        >
          Open integrations
        </.link>
      </p>

      <ul :if={@report.failed != []} id="batch-reporting-failures" class="td-batch-failures">
        <li :for={event <- @report.failed} id={"batch-reporting-failure-#{event.id}"}>
          <b>{event_label(event.event_type)}</b>
          <span>{EpcisReporting.event_detail(event) || "TNT did not accept this report."}</span>
        </li>
      </ul>

      <p :if={old_event_note(@events)} id="batch-reporting-old-event" class="td-bnr is-warning">
        <.td_icon name="warning-circle" /> {old_event_note(@events)}
      </p>

      <section aria-labelledby="batch-reporting-list-title">
        <h2 id="batch-reporting-list-title" class="td-batch-section-title">
          {if @rows == [], do: "What TNT will receive", else: "What was reported"}
        </h2>
        <div class="td-card">
          <dl :if={@rows == []} id="batch-reporting-preview" class="td-batch-rows">
            <div>
              <dt>Serials commissioned</dt>
              <dd>{number(@r.generated)}</dd>
            </div>
            <div>
              <dt>Shippers packed</dt>
              <dd>{number(sealed_count(@shippers))}</dd>
            </div>
            <div>
              <dt>Pallets built</dt>
              <dd>{number(length(@pallets))}</dd>
            </div>
            <div>
              <dt>Declared damaged</dt>
              <dd>{@r.damaged}</dd>
            </div>
          </dl>
          <dl :if={@rows != []} id="batch-reporting-sent" class="td-batch-rows">
            <div :for={row <- @rows} id={row.id}>
              <dt>
                {row.label} <span class="td-note">· {number(row.quantity)}</span>
              </dt>
              <dd class="td-batch-row-status">
                <span :if={row.status == :accepted and row.accepted_at} class="td-note">
                  {ThamaniDawaWeb.TimeFormat.short_datetime(row.accepted_at)}
                </span>
                <.td_badge
                  tone={elem(row_badge(row.status), 0)}
                  label={elem(row_badge(row.status), 1)}
                />
              </dd>
            </div>
          </dl>
        </div>
      </section>

      <p
        :if={@report.state == :before and @status.lifecycle != :completed and @r.outstanding > 0}
        id="batch-reporting-unpacked"
        class="td-bnr is-warning"
      >
        <.td_icon name="warning-circle" />
        {if @r.outstanding == 1,
          do: "1 serial hasn't",
          else: "#{number(@r.outstanding)} serials haven't"} been packed or declared damaged or unused. Sort them out before you complete the batch.
      </p>
    </section>
    """
  end
end
