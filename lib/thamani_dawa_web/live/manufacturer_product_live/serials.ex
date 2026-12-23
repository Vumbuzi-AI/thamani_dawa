defmodule ThamaniDawaWeb.ManufacturerProductLive.Serials do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.RegistryCache
  alias ThamaniDawaWeb.DistributorPagination
  import ThamaniDawaWeb.SerialLabelComponents, only: [serial_label: 1, print_labels_modal: 1]

  @page_size 50
  @preview_size 10

  def mount(%{"gtin" => gtin}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    product = Manufacturing.get_product_by_gtin!(organization_id, gtin)

    if connected?(socket) do
      Operations.subscribe_product(product.id)
    end

    {:ok,
     socket
     |> assign(:page_title, "Product serials")
     |> assign(:label_shipper, nil)
     |> assign(:preview_serial, nil)
     |> assign(:product, product)
     |> assign(:search, "")
     |> assign(:batches, nil)
     |> assign(:batches_error, nil)
     |> assign(:batches_loading, false)
     |> assign(:page_params, %{})
     |> assign(:selected_batch, nil)
     |> assign(:requested_batch, nil)
     |> assign(:generation_op, nil)
     |> assign(:generation_progress, nil)
     |> assign(:serials_cache, %{})
     |> assign(:serials_error, nil)
     |> assign(:serials_loading, false)
     |> assign(:serials_loading_batch, nil)
     |> assign(:serial_page, nil)
     |> assign(:print_serials, [])
     |> assign(:batch_shipper_page, empty_shipper_page())
     |> assign(:generated_shipper_sets, [])
     |> assign(:selected_shipper_set, nil)
     |> assign(:shipper_progress, 0)
     |> assign(:batch_fully_packed, false)
     |> assign(:batch_serial_total, 0)
     |> assign(:batch_packed, 0)
     |> assign(:label_serial, nil)}
  end

  # The batch list is fetched once per visit (`getbarcode_batches`). Serial
  # rows come from `manufacturer_serials`. GS1 `get_batch_serials` runs only
  # for a batch that has no local rows yet, and only for that batch. Nothing
  # is fetched on the static (disconnected) render.
  def handle_params(params, _url, socket) do
    search = Map.get(params, "search", "")
    requested_batch = Map.get(params, "batch")

    section =
      if params["section"] in ~w(serials packed unpacked shippers details label),
        do: params["section"],
        else: "serials"

    socket =
      socket
      |> assign(:section, section)
      |> assign(:search, search)
      |> assign(:page_params, params)
      |> assign(:requested_batch, requested_batch)
      |> assign(:view, if(params["view"] == "serials", do: "serials", else: "batch"))
      |> assign(
        :state_filter,
        cond do
          section in ["packed", "unpacked"] -> section
          params["state"] in ["packed", "unpacked"] -> params["state"]
          true -> ""
        end
      )
      |> assign(:return_to, ThamaniDawaWeb.ReturnTo.safe(params["return_to"] || "", ""))
      |> assign(:back_path, ThamaniDawaWeb.ReturnTo.path(params, ~p"/manufacturer/products"))
      |> assign_new(:print_open, fn -> false end)
      |> load_generation_status()
      |> ensure_batches()

    {:noreply, select_batch(socket, requested_batch, search, params)}
  end

  defp load_generation_status(socket) do
    op =
      Operations.generation_status_for_product(
        org_id(socket),
        socket.assigns.product.id,
        socket.assigns.requested_batch
      )

    if connected?(socket) and generation_pending?(op) do
      Process.send_after(self(), :refresh_pending_generation, 2_000)
    end

    assign_generation(socket, op)
  end

  defp assign_generation(socket, op) do
    socket
    |> assign(:generation_op, op)
    |> assign(:shipper_progress, shipper_progress(op))
    |> assign(:generation_progress, serial_progress(op))
  end

  defp serial_progress(op) do
    if serial_generation_pending?(op) and not generation_problem?(op),
      do: ThamaniDawa.Manufacturing.Generation.progress(op)
  end

  defp current_generation(socket) do
    Operations.generation_status_for_product(
      org_id(socket),
      socket.assigns.product.id,
      socket.assigns.requested_batch
    )
  end

  defp generating_batch?(op, batch_no) do
    serial_generation_pending?(op) and not generation_problem?(op) and
      op.batch.batch_no == batch_no
  end

  defp progress_percent(%{total: total}) when total <= 0, do: 0
  defp progress_percent(%{done: done, total: total}), do: floor(done * 100 / total)

  defp time_left_label(%{seconds_left: nil}), do: "Estimating time left…"
  defp time_left_label(%{seconds_left: s}) when s <= 0, do: "Taking a little longer than usual…"
  defp time_left_label(%{seconds_left: s}) when s < 20, do: "Almost done"
  defp time_left_label(%{seconds_left: s}) when s < 60, do: "Less than a minute left"
  defp time_left_label(%{seconds_left: s}), do: "About #{max(round(s / 60), 1)} min left"

  defp format_count(n) when is_integer(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp format_count(n), do: to_string(n)

  defp ready_flash(socket, previous, op) do
    finished? =
      serial_generation_pending?(previous) and not generation_problem?(previous) and
        not generation_pending?(op) and not generation_problem?(op)

    if finished?,
      do:
        put_flash(
          socket,
          :info,
          "#{format_count(previous.serial_quantity)} serials ready for batch #{previous.batch.batch_no}."
        ),
      else: socket
  end

  defp generation_pending?(op) do
    is_map(op) and not generation_problem?(op) and
      (serial_generation_pending?(op) or shipper_generation_pending?(op))
  end

  defp serial_generation_pending?(%{} = op) do
    op.serial_allocation_status in ["pending", "allocating"] or
      (op.status in ["pending", "allocating"] and
         op.request_status in ["pending", "sent", "in_flight", "reconciling", "partial"] and
         op.serial_allocation_status != "completed")
  end

  defp serial_generation_pending?(_), do: false

  defp shipper_generation_pending?(%{} = op) do
    op.create_shippers and op.serial_allocation_status == "completed" and
      op.sscc_allocation_status in ["pending", "allocating"]
  end

  defp generation_reconciliation?(op) do
    is_map(op) and
      (op.status in ["reconciliation_required", "needs_attention"] or
         op.serial_allocation_status in ["reconciliation_required", "needs_attention"] or
         op.sscc_allocation_status in ["reconciliation_required", "needs_attention"] or
         op.request_status in [
           "unknown_outcome",
           "unknown",
           "reconciling",
           "needs_attention",
           "partial"
         ])
  end

  defp generation_failed?(op) do
    is_map(op) and
      (op.status == "failed" or op.serial_allocation_status == "failed" or
         op.sscc_allocation_status == "failed" or op.request_status == "failed") and
      not generation_reconciliation?(op)
  end

  defp generation_problem?(op), do: generation_reconciliation?(op) or generation_failed?(op)

  defp shipper_progress(op) when is_map(op) do
    cond do
      is_integer(op.shippers_confirmed_count) and op.shippers_confirmed_count > 0 ->
        op.shippers_confirmed_count

      op.create_shippers ->
        Operations.generated_shipper_count(op.id)

      true ->
        0
    end
  end

  defp shipper_progress(_op), do: 0

  defp ensure_batches(%{assigns: %{batches: nil, batches_loading: false}} = socket) do
    if connected?(socket) do
      org_id = org_id(socket)
      gtin = socket.assigns.product.gtin

      socket
      |> assign(:batches_loading, true)
      |> start_async(:batches, fn -> Manufacturing.fetch_product_batches(org_id, gtin) end)
      |> maybe_start_priority_serials()
    else
      socket
    end
  end

  defp ensure_batches(socket), do: socket

  # Start GS1 serials for the open batch only when nothing is stored locally,
  # so that fetch overlaps the catalogue request. `?batch=` if present,
  # otherwise the newest batch this app already knows.
  defp maybe_start_priority_serials(socket) do
    batch_no = socket.assigns.requested_batch || newest_local_batch_no(socket)

    if is_binary(batch_no) and batch_no != "" and not local_serials_ready?(socket, batch_no) do
      maybe_start_serials_async(socket, %{batch_no: batch_no})
    else
      socket
    end
  end

  defp local_serials_ready?(socket, batch_no) do
    case Enum.find(local_batches(socket), &(&1.batch_no == batch_no)) do
      %{local_id: id} when is_integer(id) -> Manufacturing.issued_serials?(org_id(socket), id)
      _ -> false
    end
  end

  defp newest_local_batch_no(socket) do
    case local_batches(socket) do
      [%{batch_no: batch_no} | _] -> batch_no
      _ -> nil
    end
  end

  def handle_async(:batches, {:ok, {:ok, batches}}, socket),
    do: {:noreply, finish_batches(socket, batches, nil)}

  def handle_async(:batches, {:ok, {:error, reason}}, socket),
    do: {:noreply, finish_batches(socket, local_batches(socket), reason)}

  def handle_async(:batches, {:exit, _reason}, socket),
    do: {:noreply, finish_batches(socket, local_batches(socket), :unavailable)}

  def handle_async(:serials, {:ok, {batch_no, result}}, socket),
    do: {:noreply, finish_serials(socket, batch_no, result)}

  def handle_async(:serials, {:exit, reason}, socket)
      when reason in [:cancel, {:shutdown, :cancel}],
      do: {:noreply, socket}

  def handle_async(:serials, {:exit, _reason}, socket) do
    {:noreply,
     finish_serials(socket, socket.assigns.serials_loading_batch, {:error, :unavailable})}
  end

  defp local_batches(socket),
    do: Manufacturing.local_product_batches(org_id(socket), socket.assigns.product.gtin)

  defp overlay_packaging(socket, batches) when is_list(batches) do
    organization_id = org_id(socket)

    local_batches =
      Manufacturing.local_product_batches(organization_id, socket.assigns.product.gtin)

    by_no = Map.new(local_batches, &{&1.batch_no, &1})

    Enum.map(batches, fn batch ->
      case Map.get(by_no, batch.batch_no) do
        nil ->
          batch

        local ->
          Map.merge(
            batch,
            Map.take(local, [:pack_quantity, :packs_per_shipper, :expected_shipper_count])
          )
      end
    end)
  end

  defp finish_batches(socket, batches, error) do
    socket
    |> assign(
      batches: overlay_packaging(socket, batches),
      batches_error: error,
      batches_loading: false
    )
    |> select_batch(
      socket.assigns.requested_batch,
      socket.assigns.search,
      socket.assigns.page_params
    )
  end

  defp select_batch(%{assigns: %{batches: nil}} = socket, _batch_no, _search, _params),
    do: socket

  defp select_batch(socket, batch_no, search, params) do
    visible = filter_batches(socket.assigns.batches, search)
    selected = Enum.find(visible, &(&1.batch_no == batch_no)) || List.first(visible)

    case selected do
      nil ->
        assign(socket,
          selected_batch: nil,
          serial_page: nil,
          serials_error: nil,
          serials_loading: false,
          serials_loading_batch: nil,
          batch_shipper_page: empty_shipper_page(),
          generated_shipper_sets: [],
          selected_shipper_set: nil,
          batch_fully_packed: false,
          label_serial: nil
        )

      batch ->
        socket
        |> assign_selected_batch(batch, params)
        |> load_batch_serials(batch, search, params)
    end
  end

  defp assign_selected_batch(socket, batch, params) do
    same_batch? =
      is_map(socket.assigns.selected_batch) &&
        socket.assigns.selected_batch.batch_no == batch.batch_no

    shipper_page =
      Manufacturing.page_batch_shipper_cards(
        org_id(socket),
        socket.assigns.product.gtin,
        batch.batch_no,
        page: DistributorPagination.page_number(params, "shipper_page"),
        per_page: @page_size
      )

    set = selected_shipper_set(socket, batch)

    socket =
      if same_batch?,
        do: socket,
        else: assign(socket, print_open: false, print_serials: [])

    assign(socket,
      selected_batch: batch,
      batch_shipper_page: shipper_page,
      generated_shipper_sets: List.wrap(set),
      selected_shipper_set: set
    )
  end

  defp empty_shipper_page do
    %{
      entries: [],
      page_number: 1,
      page_size: @page_size,
      total_entries: 0,
      total_pages: 1
    }
  end

  defp selected_shipper_set(socket, batch) do
    org = org_id(socket)
    gtin = socket.assigns.product.gtin

    shipper =
      case Map.get(batch, :local_id) do
        id when is_integer(id) ->
          Manufacturing.first_generated_shipper(org, id) ||
            Manufacturing.first_batch_shipper(org, gtin, batch.batch_no)

        _ ->
          Manufacturing.first_batch_shipper(org, gtin, batch.batch_no)
      end

    case shipper do
      nil ->
        nil

      shipper ->
        %{shipper: shipper, serials: Manufacturing.shipper_label_serials(org, shipper)}
    end
  end

  defp load_batch_serials(socket, batch, search, params) do
    cond do
      is_integer(batch.local_id) &&
          Manufacturing.issued_serials?(org_id(socket), batch.local_id) ->
        socket
        |> assign(serials_loading: false, serials_loading_batch: nil)
        |> assign_local_serials(batch, search, params)

      is_list(Map.get(socket.assigns.serials_cache, batch.batch_no)) ->
        socket
        |> assign(serials_loading: false, serials_loading_batch: nil)
        |> assign_memory_serials(
          batch,
          Map.get(socket.assigns.serials_cache, batch.batch_no),
          search,
          params
        )

      true ->
        socket
        |> assign_serials_loading(batch)
        |> maybe_start_serials_async(batch)
    end
  end

  defp assign_serials_loading(socket, batch) do
    assign(socket,
      serial_page: nil,
      serials_error: nil,
      serials_loading: true,
      batch_fully_packed: false,
      batch_serial_total: batch.serial_count || 0,
      label_serial: nil
    )
  end

  defp maybe_start_serials_async(socket, batch) do
    cond do
      not connected?(socket) ->
        socket

      socket.assigns.serials_loading_batch == batch.batch_no ->
        socket

      true ->
        org_id = org_id(socket)
        product = socket.assigns.product
        batch_no = batch.batch_no

        socket
        |> assign(:serials_loading_batch, batch_no)
        |> start_async(:serials, fn ->
          {batch_no, Manufacturing.sync_batch_serials(org_id, product, batch)}
        end)
    end
  end

  defp finish_serials(socket, batch_no, {:ok, %{serials: serials, batch_id: batch_id}}) do
    socket =
      socket
      |> put_local_id(batch_no, batch_id)
      |> assign(:serials_cache, Map.put(socket.assigns.serials_cache, batch_no, serials))

    socket =
      if socket.assigns.serials_loading_batch == batch_no do
        assign(socket, serials_loading: false, serials_loading_batch: nil)
      else
        socket
      end

    selected = socket.assigns.selected_batch

    if is_map(selected) and selected.batch_no == batch_no do
      show_fetched_serials(socket, selected, serials)
    else
      socket
    end
  end

  defp finish_serials(socket, batch_no, {:error, reason}) do
    socket =
      if socket.assigns.serials_loading_batch == batch_no do
        assign(socket, serials_loading: false, serials_loading_batch: nil)
      else
        socket
      end

    selected = socket.assigns.selected_batch

    if is_map(selected) and selected.batch_no == batch_no do
      assign(socket, serial_page: nil, serials_error: reason, label_serial: nil)
    else
      socket
    end
  end

  defp finish_serials(socket, _batch_no, _result), do: socket

  defp show_fetched_serials(socket, batch, serials) do
    if is_integer(batch.local_id) and
         Manufacturing.issued_serials?(org_id(socket), batch.local_id) do
      socket
      |> assign_selected_batch(batch, socket.assigns.page_params)
      |> assign_local_serials(batch, socket.assigns.search, socket.assigns.page_params)
    else
      assign_memory_serials(
        socket,
        batch,
        serials,
        socket.assigns.search,
        socket.assigns.page_params
      )
    end
  end

  defp put_local_id(socket, _batch_no, nil), do: socket

  defp put_local_id(socket, batch_no, batch_id) do
    set = fn
      %{batch_no: ^batch_no} = batch -> %{batch | local_id: batch_id}
      batch -> batch
    end

    batches =
      case socket.assigns.batches do
        list when is_list(list) -> Enum.map(list, set)
        other -> other
      end

    selected =
      case socket.assigns.selected_batch do
        %{} = batch -> set.(batch)
        other -> other
      end

    assign(socket, batches: batches, selected_batch: selected)
  end

  defp assign_local_serials(socket, batch, search, params) do
    org = org_id(socket)
    stats = Manufacturing.batch_serial_stats(org, batch.local_id)

    page =
      Manufacturing.page_issued_serials(org, batch.local_id,
        page: DistributorPagination.page_number(params),
        per_page: serial_page_size(socket.assigns.view),
        search: serial_search_term(search, batch),
        state: socket.assigns.state_filter
      )

    assign(socket,
      serial_page: page,
      serials_error: nil,
      batch_fully_packed: stats.total > 0 and stats.packed + stats.written_off >= stats.total,
      batch_serial_total: stats.total,
      batch_packed: stats.packed,
      label_serial: Manufacturing.first_issued_serial(org, batch.local_id)
    )
  end

  defp assign_memory_serials(socket, batch, serials, search, params) do
    by_serial =
      Manufacturing.packed_serial_index(
        org_id(socket),
        socket.assigns.product.gtin,
        batch.batch_no
      )

    page =
      serials
      |> filter_serials(search, batch)
      |> filter_state(socket.assigns.state_filter, by_serial)
      |> DistributorPagination.page(
        DistributorPagination.page_number(params),
        serial_page_size(socket.assigns.view)
      )

    entries = Enum.map(page.entries, &Map.put(&1, :shipper, Map.get(by_serial, &1.serial)))

    assign(socket,
      serial_page: %{page | entries: entries},
      serials_error: nil,
      batch_fully_packed: fully_packed?({:ok, serials}, by_serial),
      batch_serial_total: length(serials),
      batch_packed: Enum.count(serials, &Map.has_key?(by_serial, &1.serial)),
      label_serial: List.first(serials)
    )
  end

  defp serials_panel_title("packed", batch_no), do: "Packed serials in #{batch_no}"
  defp serials_panel_title("unpacked", batch_no), do: "Unpacked serials in #{batch_no}"
  defp serials_panel_title(_section, batch_no), do: "Serials in #{batch_no}"

  defp serials_panel_subtitle("packed", _total, packed),
    do: "#{number(packed)} serials packed into shipper SSCCs."

  defp serials_panel_subtitle("unpacked", total, packed),
    do: "#{number(max(total - packed, 0))} serials not yet packed."

  defp serials_panel_subtitle(_section, total, _packed),
    do: "#{number(total)} serials in this batch."

  defp serial_page_size("serials"), do: @page_size
  defp serial_page_size(_view), do: @preview_size

  # Every issued serial in the batch already sits in a shipper SSCC.
  defp fully_packed?({:ok, [_ | _] = serials}, by_serial),
    do: Enum.all?(serials, &Map.has_key?(by_serial, &1.serial))

  defp fully_packed?(_result, _by_serial), do: false

  defp shipper_serial_container_id(set),
    do: "shipper-set-serials-#{set.shipper.id}"

  # A search matching the batch number shows the whole batch; otherwise it
  # narrows the batch's serials.
  # Narrow to batches whose number matches; when none do, the term is
  # treated as a serial and searched within the selected batch.
  defp filter_batches(batches, search) do
    term = search |> String.trim() |> String.downcase()

    matching =
      if term == "",
        do: batches,
        else: Enum.filter(batches, &String.contains?(String.downcase(&1.batch_no), term))

    if matching == [], do: batches, else: matching
  end

  defp filter_state(serials, "packed", by_serial),
    do: Enum.filter(serials, &Map.has_key?(by_serial, &1.serial))

  defp filter_state(serials, "unpacked", by_serial),
    do: Enum.reject(serials, &Map.has_key?(by_serial, &1.serial))

  defp filter_state(serials, _state, _by_serial), do: serials

  # A search that matches the batch number shows the whole batch.
  defp serial_search_term(search, batch) do
    term = search |> to_string() |> String.trim()

    if term == "" or String.contains?(String.downcase(batch.batch_no), String.downcase(term)),
      do: "",
      else: term
  end

  defp filter_serials(serials, "", _batch), do: serials

  defp filter_serials(serials, search, batch) do
    term = String.downcase(String.trim(search))

    if term == "" or String.contains?(String.downcase(batch.batch_no), term),
      do: serials,
      else: Enum.filter(serials, &String.contains?(String.downcase(&1.serial), term))
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply,
     push_patch(socket,
       to:
         ~p"/manufacturer/products/#{socket.assigns.product.gtin}/serials?#{search_params(socket, search)}"
     )}
  end

  def handle_event("set_filter", %{"field" => "state", "value" => value}, socket) do
    query = page_query(socket.assigns, state: value)

    {:noreply,
     push_patch(socket,
       to: ~p"/manufacturer/products/#{socket.assigns.product.gtin}/serials?#{query}"
     )}
  end

  def handle_event("open_print", _params, socket) do
    batch = socket.assigns.selected_batch

    serials =
      case batch do
        %{local_id: id} when is_integer(id) ->
          Manufacturing.list_issued_serial_codes(org_id(socket), id)

        %{batch_no: batch_no} ->
          Map.get(socket.assigns.serials_cache, batch_no, [])

        _ ->
          []
      end

    {:noreply, assign(socket, print_open: true, print_serials: serials)}
  end

  def handle_event("preview_serial", %{"serial" => serial}, socket) do
    entries =
      case socket.assigns.serial_page do
        %{entries: entries} -> entries
        _ -> []
      end

    {:noreply, assign(socket, :preview_serial, Enum.find(entries, &(&1.serial == serial)))}
  end

  def handle_event("close_preview_serial", _params, socket),
    do: {:noreply, assign(socket, :preview_serial, nil)}

  def handle_event("close_print", _params, socket),
    do: {:noreply, assign(socket, print_open: false, print_serials: [])}

  def handle_event("open_shipper_label", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {shipper_id, ""} ->
        case Manufacturing.get_shipper_sscc(org_id(socket), shipper_id) do
          nil -> {:noreply, socket}
          shipper -> {:noreply, assign(socket, :label_shipper, shipper)}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("close_shipper_label", _params, socket),
    do: {:noreply, assign(socket, :label_shipper, nil)}

  def handle_event("reset", _params, socket) do
    to =
      if socket.assigns.view == "serials",
        do: view_serials_path(socket.assigns, search: "", state: ""),
        else: ~p"/manufacturer/products/#{socket.assigns.product.gtin}/serials"

    {:noreply, push_patch(socket, to: to)}
  end

  def handle_event("retry", _params, socket) do
    {:noreply,
     socket
     |> invalidate_gs1_cache()
     |> stop_background_fetches()
     |> assign(
       batches: nil,
       serials_cache: %{},
       serial_page: nil,
       print_open: false,
       print_serials: []
     )
     |> push_patch(to: ~p"/manufacturer/products/#{socket.assigns.product.gtin}/serials")}
  end

  def handle_event("reconcile_serials", _params, socket) do
    operation = socket.assigns.generation_op

    if reconcilable?(operation) do
      {:noreply,
       apply_reconciliation(
         socket,
         Operations.reconcile_serial_allocation(
           socket.assigns.current_scope,
           socket.assigns.current_scope.organization_id,
           operation.id
         )
       )}
    else
      {:noreply,
       socket
       |> put_flash(:info, "This batch no longer needs checking.")
       |> reload_after_generation()}
    end
  end

  defp reconcilable?(operation) when is_map(operation) do
    operation.serial_allocation_status in ["reconciliation_required", "needs_attention"] or
      operation.sscc_allocation_status in ["reconciliation_required", "needs_attention"] or
      operation.status in ["reconciliation_required", "needs_attention"] or
      operation.request_status in ~w(unknown_outcome unknown reconciling sent in_flight partial needs_attention)
  end

  defp reconcilable?(_operation), do: false

  defp apply_reconciliation(socket, {:ok, %{result: :recovered}}) do
    socket
    |> put_flash(:info, "GS1 confirmed the serials. They're now saved for this batch.")
    |> reload_after_generation()
  end

  defp apply_reconciliation(socket, {:ok, %{result: :awaiting_gs1}}) do
    socket
    |> put_flash(
      :info,
      "GS1 doesn't show these serials yet. It can take a few minutes, so we'll keep checking before trying again."
    )
    |> reload_after_generation()
  end

  defp apply_reconciliation(socket, {:ok, %{result: :retry_scheduled}}) do
    socket
    |> put_flash(:info, "GS1 confirmed no serials were created. We'll try again now.")
    |> reload_after_generation()
  end

  defp apply_reconciliation(socket, {:ok, %{result: :manual_review}}) do
    socket
    |> put_flash(
      :error,
      "GS1 has serials for this batch, but they need manual review before retrying."
    )
    |> reload_after_generation()
  end

  defp apply_reconciliation(socket, {:ok, %{operation: op}}),
    do: socket |> assign(:generation_op, op) |> reload_after_generation()

  defp apply_reconciliation(socket, {:ok, op}) when is_map(op),
    do: socket |> assign(:generation_op, op) |> reload_after_generation()

  defp apply_reconciliation(socket, {:error, :forbidden}),
    do: put_flash(socket, :error, "You do not have permission for that action.")

  defp apply_reconciliation(socket, {:error, _reason}),
    do:
      put_flash(
        socket,
        :error,
        "We couldn't finish checking with GS1 just now. Try again in a moment."
      )

  def handle_info({:generation_updated, _operation_id}, socket) do
    op = current_generation(socket)

    if generation_pending?(op) do
      {:noreply, assign_generation(socket, op)}
    else
      {:noreply,
       socket
       |> ready_flash(socket.assigns.generation_op, op)
       |> reload_after_generation()}
    end
  end

  def handle_info(:refresh_pending_generation, socket) do
    op = current_generation(socket)

    if generation_pending?(op) do
      Process.send_after(self(), :refresh_pending_generation, 2_000)
      {:noreply, assign_generation(socket, op)}
    else
      {:noreply,
       socket
       |> ready_flash(socket.assigns.generation_op, op)
       |> reload_after_generation()}
    end
  end

  defp reload_after_generation(socket) do
    socket
    |> invalidate_gs1_cache()
    |> stop_background_fetches()
    |> assign(
      batches: nil,
      serials_cache: %{},
      serial_page: nil,
      print_open: false,
      print_serials: []
    )
    |> load_generation_status()
    |> ensure_batches()
    |> select_batch(socket.assigns.requested_batch, socket.assigns.search, %{})
  end

  # The member API is the source of truth but slow, so reads are cached for a
  # minute. A completed generation is the one thing that changes those reads
  # from this app's side, so drop the affected keys before reloading.
  defp invalidate_gs1_cache(socket) do
    gtin = socket.assigns.product.gtin
    organization_id = org_id(socket)

    RegistryCache.delete({:gs1_product_batches, organization_id, gtin})

    batch_numbers =
      [
        socket.assigns.requested_batch,
        socket.assigns.selected_batch && socket.assigns.selected_batch.batch_no
        | Enum.map(socket.assigns.batches || [], & &1.batch_no)
      ]
      |> Enum.filter(&(is_binary(&1) and &1 != ""))
      |> Enum.uniq()

    for batch_no <- batch_numbers do
      RegistryCache.delete({:gs1_batch_serials, organization_id, gtin, batch_no})
    end

    socket
  end

  defp stop_background_fetches(socket) do
    socket
    |> cancel_async(:serials)
    |> assign(serials_loading: false, serials_loading_batch: nil)
  end

  defp search_params(socket, search), do: page_query(socket.assigns, search: search)

  # Query for this page, keeping batch, view, state and return_to.
  defp page_query(assigns, overrides) do
    base = [
      batch: assigns.selected_batch && assigns.selected_batch.batch_no,
      view: if(assigns.view == "serials", do: "serials"),
      section: if(assigns.section != "serials", do: assigns.section),
      state: assigns.state_filter,
      search: assigns.search,
      return_to: assigns.return_to
    ]

    base
    |> Keyword.merge(overrides)
    |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
  end

  defp batch_path(assigns, batch_no) do
    query =
      Enum.reject(
        [
          batch: batch_no,
          section: if(assigns.section != "serials", do: assigns.section),
          return_to: assigns.return_to
        ],
        fn {_k, v} ->
          v in [nil, ""]
        end
      )

    ~p"/manufacturer/products/#{assigns.product.gtin}/serials?#{query}"
  end

  defp batch_section_path(assigns, section) do
    ~p"/manufacturer/products/#{assigns.product.gtin}/serials?#{page_query(assigns, section: section, state: nil, page: nil)}"
  end

  defp prepare_shippers_path(assigns) do
    batch = assigns.selected_batch

    if batch.local_id do
      ~p"/manufacturer/aggregations/batches/#{batch.local_id}/prepare?#{%{return_to: current_page(assigns)}}"
    else
      ~p"/manufacturer/aggregations/prepare?#{%{gtin: assigns.product.gtin, batch: batch.batch_no, return_to: current_page(assigns)}}"
    end
  end

  defp preview_list_path(assigns) do
    ~p"/manufacturer/products/#{assigns.product.gtin}/serials?#{page_query(assigns, [])}"
  end

  defp view_serials_path(assigns, overrides \\ []) do
    query = page_query(%{assigns | view: "serials"}, overrides)
    ~p"/manufacturer/products/#{assigns.product.gtin}/serials?#{query}"
  end

  defp sscc_serials_path(assigns, shipper) do
    ~p"/manufacturer/sscc/#{shipper.id}/serials?#{%{return_to: current_page(assigns)}}"
  end

  defp current_page(assigns),
    do:
      ~p"/manufacturer/products/#{assigns.product.gtin}/serials?#{page_query(assigns, search: "")}"

  defp org_id(socket), do: socket.assigns.current_scope.organization_id

  defp gtin14(product), do: String.pad_leading(product.gtin, 14, "0")

  defp gs1_text(product, batch, serial) do
    "(01)#{gtin14(product)}(10)#{batch.batch_no}(11)#{date_ai(batch.production_date)}(17)#{date_ai(batch.expiry_date)}(21)#{serial.serial}"
  end

  defp dom_key(value), do: String.replace(value, ~r/[^A-Za-z0-9_-]/, "_")

  defp date_ai(nil), do: ""
  defp date_ai(date), do: Calendar.strftime(date, "%y%m%d")

  defp long_date(nil), do: "—"
  defp long_date(date), do: ThamaniDawaWeb.TimeFormat.date(date)

  defp pack_figure(batch, key) do
    case Map.get(batch, key) do
      n when is_integer(n) and n > 0 -> n
      _ -> "—"
    end
  end

  defp expected_shippers(batch) do
    case Map.get(batch, :expected_shipper_count) do
      n when is_integer(n) and n > 0 ->
        n

      _ ->
        quantity = Map.get(batch, :pack_quantity)
        per = Map.get(batch, :packs_per_shipper)

        if is_integer(quantity) and is_integer(per) and per > 0 and rem(quantity, per) == 0 do
          div(quantity, per)
        else
          "—"
        end
    end
  end

  defp error_message(:unconfigured),
    do: "Add your GS1 API key in organization settings to load serials."

  defp error_message(reason) when reason in [:unauthorized, :forbidden],
    do: "GS1 rejected your API key."

  defp error_message({:invalid, _message}),
    do: "GS1 couldn't load these records. Check the batch details and try again."

  defp error_message(_reason), do: "Couldn't reach GS1 to load serials. Try again shortly."

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      table_search={@view == "serials" and not is_nil(@selected_batch)}
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/products"}
    >
      <%= if @view == "serials" and @selected_batch do %>
        {view_serials(assigns)}
      <% else %>
        <.td_back_link
          id="serials-back"
          to={@back_path}
          label={ThamaniDawaWeb.ReturnTo.label(@back_path, "Back to Products")}
        />
        <div class="td-idh">
          <div class="td-idh-text">
            <h1 class="td-idh-title">{@product.name}</h1>

            <p class="td-idh-sub">
              GTIN <span class="font-mono">{@product.gtin}</span>
              <span :if={is_list(@batches)}> · {number(length(@batches))} {if length(@batches) == 1,
                do: "batch",
                else: "batches"}</span>
            </p>
          </div>

          <div class="td-idh-actions">
            <.td_button
              :if={@product.status == "active"}
              id="serials-generate"
              variant={if(@selected_batch && !@batch_fully_packed, do: "secondary", else: "primary")}
              glyph="plus"
              label="Generate serials"
              navigate={~p"/manufacturer/products/#{@product.gtin}/serials/new"}
              tip="Issue a new GS1 batch and DataMatrix serials for this product."
              tip_align="end"
            />
            <.export_menu :if={@selected_batch} {assigns} />
            <.td_button
              :if={@selected_batch && !@batch_fully_packed}
              id="prepare-batch-shippers"
              variant="primary"
              label="Create shippers"
              navigate={prepare_shippers_path(assigns)}
              tip="Prepare this batch for physical aggregation in the mobile app."
              tip_align="end"
            />
            <span :if={@batch_fully_packed} id="batch-fully-packed">
              <.td_badge tone="success" label="All serials packed" />
            </span>
          </div>
        </div>

        <div
          :if={serial_generation_pending?(@generation_op) and not generation_problem?(@generation_op)}
          id="serial-allocation-pending"
          class="td-pad"
        >
          <div class="td-bnr is-info td-gen-progress" id="serial-generation-progress">
            <.td_icon name="arrows-clockwise" class="size-4 animate-spin" />
            <div class="td-gen-progress-body">
              <p>
                Generating serials for batch <b>{@generation_op.batch.batch_no}</b>
              </p>
              <div
                :if={@generation_progress}
                class="td-gen-bar"
                role="progressbar"
                aria-label="Serial generation progress"
                aria-valuemin="0"
                aria-valuemax={@generation_progress.total}
                aria-valuenow={@generation_progress.done}
              >
                <span style={"width: #{progress_percent(@generation_progress)}%"} />
              </div>
              <p :if={@generation_progress} class="td-gen-meta">
                <span id="serial-generation-count" class="tabular-nums">
                  {format_count(@generation_progress.done)} / {format_count(
                    @generation_progress.total
                  )}
                </span>
                <span aria-hidden="true">·</span>
                <span id="serial-generation-eta">{time_left_label(@generation_progress)}</span>
              </p>
              <p class="td-note">You can leave this page. Generation carries on in the background.</p>
            </div>
          </div>
        </div>

        <div
          :if={generation_problem?(@generation_op)}
          id="serial-allocation-error"
          class="td-pad"
        >
          <div class="td-bnr is-danger">
            <.td_icon name="warning-circle" class="size-4" />
            <div>
              <p>
                <b>Batch {@generation_op.batch.batch_no}:</b> {@generation_op.last_error ||
                  @generation_op.reconciliation_note ||
                  "We couldn't finish setting up the serials for this batch."}
              </p>

              <p :if={generation_failed?(@generation_op)} class="td-note">
                The request was rejected. Review the batch details and try again.
              </p>

              <div :if={generation_failed?(@generation_op)} class="mt-3">
                <.link
                  id="retry-failed-generation"
                  navigate={~p"/manufacturer/products/#{@product.gtin}/serials/new"}
                  class="td-btn td-btn--secondary"
                >
                  Set up serials again
                </.link>
              </div>

              <p :if={generation_reconciliation?(@generation_op)} class="td-note">
                We can check now. We'll only create new serials if we confirm none were made.
              </p>

              <div
                :if={
                  generation_reconciliation?(@generation_op) and
                    ThamaniDawa.Authorization.can?(@current_scope, :mfg_reconcile)
                }
                class="mt-3"
              >
                <.td_button
                  id="reconcile-serial-allocation"
                  label="Check with GS1"
                  phx-click="reconcile_serials"
                  phx-disable-with="Checking…"
                />
              </div>
            </div>
          </div>
        </div>

        <div
          :if={@batches == [] and is_nil(@batches_error) and not generation_pending?(@generation_op)}
          id="manufacturer-serial-batches-empty"
          class="td-pad"
        >
          <div class="td-card">
            <.td_empty
              id="serial-batches-empty"
              icon="stack"
              title="No serials yet"
              hint="Batches appear here after serials are generated for this product."
            />
          </div>
        </div>

        <div
          :if={@batches != [] or not is_nil(@batches_error)}
          id="manufacturer-serial-batches"
          class="td-pad td-batch-split"
        >
          <aside class="td-card td-batch-rail">
            <.td_card_header
              title="Batches"
              subtitle={
                if is_list(@batches),
                  do:
                    "#{number(length(@batches))} #{if length(@batches) == 1, do: "batch", else: "batches"} for this product",
                  else: "Loading from GS1"
              }
            />
            <div :if={is_nil(@batches)} id="serial-batches-loading" aria-busy="true">
              <p class="sr-only">Loading batches from GS1</p>

              <div
                :for={i <- 1..4}
                id={"serial-batch-skeleton-#{i}"}
                class="td-batch-item"
                aria-hidden="true"
              >
                <span class="td-batch-l1">
                  <span class="td-skeleton-block td-skeleton-batch-l1" />
                </span>

                <span class="td-batch-l2">
                  <span class="td-skeleton-block td-skeleton-batch-l2a" />
                  <span class="td-skeleton-block td-skeleton-batch-l2b" />
                </span>
              </div>
            </div>

            <div :if={@batches_error} id="serial-batches-error" class="td-ban is-danger m-3">
              <span>{error_message(@batches_error)}</span>
              <.td_button id="retry-serial-batches" label="Refresh" phx-click="retry" />
            </div>

            <.link
              :for={batch <- @batches || []}
              id={"serial-batch-#{dom_key(batch.batch_no)}"}
              patch={batch_path(assigns, batch.batch_no)}
              class={[
                "td-batch-item",
                @selected_batch && @selected_batch.batch_no == batch.batch_no && "is-on"
              ]}
            >
              <span class="td-batch-l1">
                <span class="font-mono">{batch.batch_no}</span>
                <.td_badge
                  :if={generating_batch?(@generation_op, batch.batch_no)}
                  tone="info"
                  label="Generating"
                />
                <.td_badge
                  :if={new_batch?(batch) and not generating_batch?(@generation_op, batch.batch_no)}
                  tone="info"
                  label="New"
                />
              </span>

              <span class="td-batch-l2">
                <span :if={generating_batch?(@generation_op, batch.batch_no) and @generation_progress}>
                  {format_count(@generation_progress.done)} / {format_count(
                    @generation_progress.total
                  )} serials
                </span>
                <span :if={
                  not (generating_batch?(@generation_op, batch.batch_no) and @generation_progress)
                }>
                  {number(batch.serial_count)} serials
                </span>
                <span id={"serial-batch-created-at-#{dom_key(batch.batch_no)}"}>
                  {ThamaniDawaWeb.TimeFormat.datetime(batch.created_at)}
                </span>
              </span>
            </.link>

            <p :if={is_list(@batches) and @batches != []} class="td-note td-pad">
              A batch appears here each time you generate serials for this product.
            </p>
          </aside>

          <div :if={@selected_batch} id="selected-serial-batch" class="td-batch-col">
            <nav
              id="serial-batch-sections"
              class="td-tabs overflow-x-auto"
              aria-label="Selected batch sections"
            >
              <.td_tab
                id="serial-batch-tab-serials"
                label="Serials"
                count={@batch_serial_total}
                active={@section == "serials"}
                aria-current={@section == "serials" && "page"}
                aria-controls="serial-batch-serials-panel"
                patch={batch_section_path(assigns, "serials")}
              />
              <.td_tab
                id="serial-batch-tab-packed"
                label="Packed"
                count={@batch_packed}
                active={@section == "packed"}
                aria-current={@section == "packed" && "page"}
                aria-controls="serial-batch-serials-panel"
                patch={batch_section_path(assigns, "packed")}
              />
              <.td_tab
                id="serial-batch-tab-unpacked"
                label="Unpacked"
                count={max(@batch_serial_total - @batch_packed, 0)}
                active={@section == "unpacked"}
                aria-current={@section == "unpacked" && "page"}
                aria-controls="serial-batch-serials-panel"
                patch={batch_section_path(assigns, "unpacked")}
              />
              <.td_tab
                id="serial-batch-tab-shippers"
                label="Shipper SSCCs"
                count={@batch_shipper_page.total_entries}
                active={@section == "shippers"}
                aria-current={@section == "shippers" && "page"}
                aria-controls="batch-shipper-panel"
                patch={batch_section_path(assigns, "shippers")}
              />
              <.td_tab
                id="serial-batch-tab-details"
                label="Batch details"
                active={@section == "details"}
                aria-current={@section == "details" && "page"}
                aria-controls="serial-batch-details-panel"
                patch={batch_section_path(assigns, "details")}
              />
              <.td_tab
                id="serial-batch-tab-label"
                label="Label preview"
                active={@section == "label"}
                aria-current={@section == "label" && "page"}
                aria-controls="serial-label-panel"
                patch={batch_section_path(assigns, "label")}
              />
            </nav>

            <section
              id="serial-label-panel"
              hidden={@section != "label"}
              class={[@section != "label" && "hidden"]}
              aria-label="Label preview"
            >
              <p :if={@serials_loading} class="td-note td-pad" role="status">
                Loading label preview?
              </p>

              <div :if={@serials_error} class="td-ban is-danger">
                <span>{error_message(@serials_error)}</span>
                <.td_button id="retry-label-preview" label="Refresh" phx-click="retry" />
              </div>

              <.td_empty
                :if={not @serials_loading and is_nil(@serials_error) and is_nil(@label_serial)}
                title="No serial label to preview"
                hint="Generate serials for this batch to preview its label."
              />
              <div :if={@label_serial} class="td-card" id="serial-label-preview">
                <.td_card_header title="Label preview" subtitle="One label per serial, 50 × 25 mm" />
                <div class="td-pad">
                  <div class="flex flex-wrap items-center gap-6">
                    <.serial_label
                      id="serial-label-sample"
                      product={@product}
                      batch={@selected_batch}
                      serial={@label_serial}
                    />
                    <p class="td-note max-w-sm">
                      All <b>{number(@batch_serial_total)}</b>
                      labels in this batch use this layout. Print them from the header, or export the serial list as CSV.
                    </p>
                  </div>
                </div>
              </div>
            </section>

            <section
              id="serial-batch-details-panel"
              hidden={@section != "details"}
              class={["td-card", @section != "details" && "hidden"]}
              aria-label="Batch details"
            >
              <.td_card_header
                title="Batch details"
                subtitle="GS1 identifiers, dates, and packing progress for this batch."
              />
              <div id="primary-serial-batch-details" class="td-kv-grid is-pad is-6">
                <div id="primary-serial-batch-number" class="td-kv">
                  <span class="td-kv-label">Batch</span>
                  <span class="td-kv-value is-mono">{@selected_batch.batch_no}</span>
                </div>

                <div id="primary-serial-gtin" class="td-kv">
                  <span class="td-kv-label">GTIN</span>
                  <span class="td-kv-value is-mono">{@product.gtin}</span>
                </div>

                <div id="primary-serial-batch-created-at" class="td-kv">
                  <span class="td-kv-label">Created</span>
                  <span class="td-kv-value">
                    <%= if @selected_batch.local_id do %>
                      {ThamaniDawaWeb.TimeFormat.datetime(@selected_batch.created_at)}
                    <% else %>
                      External
                    <% end %>
                  </span>
                </div>

                <div id="primary-serial-production-date" class="td-kv">
                  <span class="td-kv-label">Produced</span>
                  <span class="td-kv-value">{long_date(@selected_batch.production_date)}</span>
                </div>

                <div id="primary-serial-expiry-date" class="td-kv">
                  <span class="td-kv-label">Expires</span>
                  <span class="td-kv-value">{long_date(@selected_batch.expiry_date)}</span>
                </div>

                <div class="td-kv">
                  <span class="td-kv-label">Serials</span>
                  <span class="td-kv-value">{number(@batch_serial_total)}</span>
                </div>

                <div id="primary-serial-packed" class="td-kv">
                  <span class="td-kv-label">Packed</span>
                  <span class="td-kv-value">{number(@batch_packed)} of {number(@batch_serial_total)}</span>
                </div>

                <div id="primary-serial-packs-per-shipper" class="td-kv">
                  <span class="td-kv-label">Packs per shipper</span>
                  <span class="td-kv-value">{number(pack_figure(@selected_batch, :packs_per_shipper))}</span>
                </div>

                <div id="primary-serial-expected-shippers" class="td-kv">
                  <span class="td-kv-label">Expected shippers</span>
                  <span class="td-kv-value">{number(expected_shippers(@selected_batch))}</span>
                </div>
              </div>
            </section>

            <section
              id="serial-batch-serials-panel"
              hidden={@section not in ~w(serials packed unpacked)}
              class={[@section not in ~w(serials packed unpacked) && "hidden"]}
              aria-label="Serials"
            >
              <div :if={@serials_error} id="manufacturer-serials-error" class="td-ban is-danger">
                <span>{error_message(@serials_error)}</span>
                <.td_button id="retry-manufacturer-serials" label="Refresh" phx-click="retry" />
              </div>

              <.serials_loading_panel
                :if={@serials_loading}
                id="manufacturer-serials-loading"
                full={false}
              />
              <div :if={@serial_page} class="td-card" id="serial-preview-card">
                <.td_card_header
                  title={serials_panel_title(@section, @selected_batch.batch_no)}
                  subtitle={serials_panel_subtitle(@section, @batch_serial_total, @batch_packed)}
                >
                  <:actions>
                    <.td_button
                      id="view-all-serials"
                      label="View all serials"
                      patch={view_serials_path(assigns)}
                    />
                  </:actions>
                </.td_card_header>

                <table class="td-rows is-static" id="manufacturer-serials">
                  <thead>
                    <tr>
                      <th>Code</th><th>Serial</th><th>State</th><th>Shipper SSCC</th>
                    </tr>
                  </thead>

                  <tbody>
                    <.serial_row
                      :for={serial <- @serial_page.entries}
                      serial={serial}
                      product={@product}
                      batch={@selected_batch}
                      return_to={current_page(assigns)}
                      full={false}
                    />
                  </tbody>
                </table>

                <.pagination
                  id="serial-preview-pager"
                  page={@serial_page}
                  path={preview_list_path(assigns)}
                  noun="serials"
                  patch
                />
              </div>
            </section>

            <section
              id="batch-shipper-panel"
              hidden={@section != "shippers"}
              class={[@section != "shippers" && "hidden"]}
              aria-label="Shipper SSCCs"
            >
              <div
                :if={@batch_shipper_page.total_entries == 0}
                id="batch-shippers-empty"
                class="td-card td-pad"
              >
                <.td_empty
                  title="No shipper SSCCs yet"
                  hint="Create shippers from this batch to see their SSCCs and packed serials here."
                />
                <.td_button
                  id="batch-shippers-create"
                  label="Create shippers"
                  navigate={prepare_shippers_path(assigns)}
                />
              </div>

              <div
                :if={@batch_shipper_page.total_entries > 0}
                id="batch-shipper-ssccs"
                class="td-card"
              >
                <.td_card_header
                  title={"Shipper SSCCs for #{@selected_batch.batch_no}"}
                  subtitle={"#{number(@batch_shipper_page.total_entries)} #{if @batch_shipper_page.total_entries == 1, do: "shipper", else: "shippers"} packed from this batch"}
                />
                <table class="td-rows is-static">
                  <thead>
                    <tr>
                      <th>SSCC</th><th>To GLN</th><th class="is-num">Serials</th><th>Packed</th><th>
                        <span class="sr-only">Actions</span>
                      </th>
                    </tr>
                  </thead>

                  <tbody>
                    <tr
                      :for={shipper <- @batch_shipper_page.entries}
                      id={"batch-shipper-#{shipper.id}"}
                    >
                      <td class="font-mono">{shipper.code}</td>

                      <td class="font-mono">{shipper.to_gln || "Not set"}</td>

                      <td class="is-num">{number(shipper.count_of_trade_items || 0)}</td>

                      <td>
                        <.td_badge
                          :if={shipper.status == "awaiting_packing"}
                          tone="warning"
                          label="Awaiting packing"
                        />
                        <span :if={shipper.status != "awaiting_packing"}>
                          {ThamaniDawaWeb.TimeFormat.date(
                            shipper.packed_at || shipper.completed_at || shipper.inserted_at
                          )}
                        </span>
                      </td>

                      <td class="td-row-actions">
                        <.td_button
                          :if={
                            shipper.status == "completed" and is_nil(shipper.manufacturer_pallet_id)
                          }
                          id={"batch-shipper-ship-#{shipper.id}"}
                          variant="primary"
                          glyph="truck"
                          label="Ship"
                          navigate={
                            ~p"/manufacturer/shipments/new?#{[shipper_id: shipper.id, return_to: current_page(assigns)]}"
                          }
                        />
                        <.td_button
                          id={"batch-shipper-view-#{shipper.id}"}
                          glyph="eye"
                          label="View SSCC"
                          navigate={
                            ~p"/manufacturer/aggregations/ssccs/#{shipper.id}?#{%{return_to: current_page(assigns)}}"
                          }
                        />
                        <.td_button
                          id={"batch-shipper-serials-#{shipper.id}"}
                          label="Serials"
                          navigate={sscc_serials_path(assigns, shipper)}
                        />
                        <.td_button
                          id={"batch-shipper-label-#{shipper.id}"}
                          glyph="printer"
                          label="Print label"
                          phx-click="open_shipper_label"
                          phx-value-id={shipper.id}
                        />
                      </td>
                    </tr>
                  </tbody>
                </table>

                <.pagination
                  id="batch-shippers-pager"
                  page={@batch_shipper_page}
                  path={batch_section_path(assigns, "shippers")}
                  query_param="shipper_page"
                  noun="shippers"
                  patch
                />
              </div>
            </section>
          </div>
        </div>
      <% end %>

      <.print_labels_modal
        :if={@print_open and @selected_batch}
        product={@product}
        batch={@selected_batch}
        serials={@print_serials}
        labels_url={svg_labels_url(assigns)}
        labels_json={svg_labels_json(assigns)}
      />
      <div
        :if={@selected_shipper_set}
        id="selected-shipper-print-sheet"
        class="td-print-sheet"
        aria-hidden="true"
      >
        <ThamaniDawaWeb.ManufacturerSsccLive.Label.sheet
          sscc={@selected_shipper_set.shipper}
          product_name={@product.name}
          id_prefix="batch-product-shipper-label"
        />
        <div id={shipper_serial_container_id(@selected_shipper_set)}>
          <.serial_label
            :for={serial <- @selected_shipper_set.serials}
            id={"shipper-set-serial-#{dom_key(serial.serial)}"}
            class="printable-serial-label"
            product={@product}
            batch={@selected_batch}
            serial={serial}
          />
        </div>
      </div>

      <.modal
        :if={@preview_serial && @selected_batch}
        id="serial-preview-modal"
        show
        size="form"
        title="Serial label"
        subtitle={"Serial #{@preview_serial.serial} · 50 × 25 mm"}
        on_cancel={JS.push("close_preview_serial")}
      >
        <div class="flex justify-center py-2">
          <.serial_label
            id="serial-preview-label"
            product={@product}
            batch={@selected_batch}
            serial={@preview_serial}
          />
        </div>

        <:footer>
          <.td_button id="close-serial-preview" label="Close" phx-click="close_preview_serial" />
        </:footer>
      </.modal>

      <ThamaniDawaWeb.ManufacturerSsccLive.Label.modal
        :if={@label_shipper}
        sscc={@label_shipper}
        product_name={@product.name}
        on_cancel={JS.push("close_shipper_label")}
      />
    </Layouts.manufacturer_shell>
    """
  end

  defp export_menu(assigns) do
    local? = is_integer(assigns.selected_batch.local_id)

    base =
      ~p"/manufacturer/products/#{assigns.product.gtin}/batches/#{assigns.selected_batch.batch_no}/serials/export"

    assigns =
      assign(assigns,
        local?: local?,
        xlsx_url: "#{base}?format=xlsx",
        csv_url: "#{base}?format=csv",
        close:
          JS.hide(to: "#export-menu-pop")
          |> JS.set_attribute({"aria-expanded", "false"}, to: "#export-menu-trigger")
      )

    ~H"""
    <div id="export-menu" class="td-view-menu" phx-click-away={@close}>
      <.td_button
        id="export-menu-trigger"
        glyph="download-simple"
        label="Export serials"
        aria-haspopup="menu"
        aria-expanded="false"
        phx-click={
          JS.toggle(to: "#export-menu-pop")
          |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "#export-menu-trigger")
        }
      >
        <.td_icon name="caret-down" class="size-3.5" />
      </.td_button>

      <div
        id="export-menu-pop"
        class="td-popover td-export-menu-pop hidden"
        role="menu"
      >
        <p class="td-popover-label">Serial data</p>
        <%= if @local? do %>
          <.link
            id="export-batch-serials"
            href={@xlsx_url}
            role="menuitem"
            class="td-menu-item"
            phx-click={@close}
          >
            <.td_icon name="file-xls" /> <span class="flex-1">XLSX</span>
          </.link>
          <.link
            id="export-batch-serials-csv"
            href={@csv_url}
            role="menuitem"
            class="td-menu-item"
            phx-click={@close}
          >
            <.td_icon name="file-csv" /> <span class="flex-1">CSV</span>
          </.link>
        <% else %>
          <button
            :for={{fmt, icon} <- [{"XLSX", "file-xls"}, {"CSV", "file-csv"}]}
            id={"export-batch-serials-#{String.downcase(fmt)}-unavailable"}
            type="button"
            role="menuitem"
            class="td-menu-item"
            disabled
          >
            <.td_icon name={icon} /> <span class="flex-1">{fmt}</span>
          </button>
          <p id="export-unavailable-reason" class="td-note td-export-menu-note">
            This batch isn't stored locally yet, so its serial data can't be exported.
          </p>
        <% end %>

        <p class="td-popover-label">Labels</p>
        <button
          id="export-serial-labels-svg"
          type="button"
          role="menuitem"
          class="td-menu-item"
          disabled={is_nil(@label_serial)}
          phx-hook="SerialLabelsSvg"
          phx-click={@close}
          data-url={svg_labels_url(assigns)}
          data-labels={svg_labels_json(assigns)}
          data-expected={@batch_serial_total}
          data-filename={"#{@product.gtin}-#{@selected_batch.batch_no}-labels.svg"}
        >
          <.td_icon name="file-svg" /> <span class="flex-1">SVG sheet</span>
        </button>
        <button
          id="export-serial-labels-zip"
          type="button"
          role="menuitem"
          class="td-menu-item"
          disabled={is_nil(@label_serial)}
          phx-hook="SerialLabelsZip"
          data-url={svg_labels_url(assigns)}
          data-labels={svg_labels_json(assigns)}
          data-expected={@batch_serial_total}
          data-filename={"#{@product.gtin}-#{@selected_batch.batch_no}-labels.zip"}
        >
          <.td_icon name="file-svg" /> <span class="flex-1">ZIP of label SVGs</span>
        </button>
        <button
          id="open-print-labels"
          type="button"
          role="menuitem"
          class="td-menu-item"
          disabled={is_nil(@label_serial)}
          phx-click={@close |> JS.push("open_print")}
        >
          <.td_icon name="printer" /> <span class="flex-1">Print serial labels</span>
        </button>
      </div>
    </div>
    """
  end

  defp svg_labels_url(%{selected_batch: %{local_id: id, batch_no: batch_no}, product: product})
       when is_integer(id) do
    ~p"/manufacturer/products/#{product.gtin}/batches/#{batch_no}/serials/labels"
  end

  defp svg_labels_url(_assigns), do: nil

  # Local batches download labels from the server on click. A batch with no
  # local rows still carries the list fetched for this visit.
  defp svg_labels_json(%{selected_batch: %{local_id: id}}) when is_integer(id), do: nil

  defp svg_labels_json(assigns) do
    %{product: product, selected_batch: batch} = assigns

    assigns.serials_cache
    |> Map.get(batch.batch_no, [])
    |> Enum.map(fn serial ->
      %{
        serial: serial.serial,
        gs1: ThamaniDawaWeb.SerialLabelComponents.gs1_text(product, batch, serial),
        lines: [
          product.name,
          "GTIN #{product.gtin}",
          "BATCH #{batch.batch_no}",
          "MFD #{svg_date(batch.production_date)}",
          "EXP #{svg_date(batch.expiry_date)}",
          "SN #{serial.serial}"
        ]
      }
    end)
    |> Jason.encode!()
  end

  defp svg_date(nil), do: ""
  defp svg_date(date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp new_batch?(batch) do
    case created_at(batch.created_at) do
      %DateTime{} = at -> DateTime.diff(DateTime.utc_now(), at, :hour) < 24
      _ -> false
    end
  end

  defp created_at(%DateTime{} = at), do: at
  defp created_at(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")

  defp created_at(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> at
      _ -> nil
    end
  end

  defp created_at(_value), do: nil

  attr :id, :string, required: true
  attr :full, :boolean, default: false

  defp serials_loading_panel(assigns) do
    ~H"""
    <div id={@id} class="td-card" aria-busy="true" aria-live="polite">
      <p class="sr-only">Loading serials from GS1</p>

      <table class="td-rows is-static">
        <thead>
          <tr>
            <th>Code</th>

            <th>Serial</th>

            <th :if={@full}>Batch</th>

            <th :if={@full}>Expires</th>

            <th>State</th>

            <th>Shipper SSCC</th>
          </tr>
        </thead>

        <tbody>
          <tr :for={i <- 1..5} id={"#{@id}-row-#{i}"} class="td-skeleton-row">
            <td><span class="td-skeleton-block td-skeleton-dm" /></td>

            <td><span class="td-skeleton-block td-skeleton-cell is-wide" /></td>

            <td :if={@full}><span class="td-skeleton-block td-skeleton-cell is-mid" /></td>

            <td :if={@full}><span class="td-skeleton-block td-skeleton-cell is-narrow" /></td>

            <td><span class="td-skeleton-block td-skeleton-cell is-narrow" /></td>

            <td><span class="td-skeleton-block td-skeleton-cell is-mid" /></td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :serial, :map, required: true
  attr :product, :map, required: true
  attr :batch, :map, required: true
  attr :return_to, :string, required: true
  attr :full, :boolean, default: false

  defp serial_row(assigns) do
    assigns = assign(assigns, :shipper, Map.get(assigns.serial, :shipper))

    ~H"""
    <tr
      id={"manufacturer-serial-#{dom_key(@serial.serial)}"}
      class="cursor-pointer"
      title="Preview label"
      phx-click="preview_serial"
      phx-value-serial={@serial.serial}
    >
      <td>
        <div class="flex items-center gap-3">
          <canvas
            id={"serial-dm-#{dom_key(@serial.serial)}"}
            phx-hook="DataMatrix"
            phx-update="ignore"
            data-gs1-text={gs1_text(@product, @batch, @serial)}
            class="td-serial-dm"
          ></canvas>
        </div>
      </td>
      <td class="font-mono">
        {@serial.serial}
      </td>

      <td :if={@full} class="font-mono">{@batch.batch_no}</td>

      <td :if={@full}>{long_date(@batch.expiry_date)}</td>

      <td>
        <span :if={is_nil(@shipper)} id={"serial-unpacked-#{dom_key(@serial.serial)}"}>
          <.td_badge tone="neutral" label="Unpacked" />
        </span>
        <.td_badge
          :if={@shipper && @shipper.status == "awaiting_packing"}
          tone="neutral"
          label="Planned"
        />
        <.td_badge
          :if={@shipper && @shipper.status != "awaiting_packing"}
          tone="success"
          label="Packed"
        />
      </td>

      <td>
        <span :if={is_nil(@shipper)} class="td-s12">Not packed</span>
        <.link
          :if={@shipper}
          id={"serial-sscc-#{dom_key(@serial.serial)}"}
          class="td-link font-mono"
          phx-click={
            JS.navigate(~p"/manufacturer/sscc/#{@shipper.id}/serials?#{%{return_to: @return_to}}")
          }
          title={"Packed in SSCC #{@shipper.code}"}
        >
          {@shipper.code}
        </.link>
      </td>
    </tr>
    """
  end

  defp view_serials(assigns) do
    ~H"""
    <.td_back_link
      id="view-serials-back"
      to={batch_path(assigns, @selected_batch.batch_no)}
      label={"Back to batch #{@selected_batch.batch_no}"}
    />
    <div class="td-idh">
      <div class="td-idh-text">
        <h1 class="td-idh-title">Serials in {@selected_batch.batch_no}</h1>

        <p class="td-idh-sub">
          {@product.name} · GTIN <span class="font-mono">{@product.gtin}</span>
        </p>
      </div>

      <div class="td-idh-actions">
        <.export_menu {assigns} />
        <.td_button
          :if={!@batch_fully_packed}
          id="prepare-batch-shippers"
          variant="primary"
          label="Create shippers"
          navigate={prepare_shippers_path(assigns)}
          tip="Prepare this batch for physical aggregation in the mobile app."
          tip_align="end"
        />
      </div>
    </div>

    <div class="td-toolbar">
      <.td_table_search
        id="manufacturer-serial-search"
        value={@search}
        placeholder="Search serials"
        debounce="300"
      />
      <.td_filter_menu
        id="serials"
        field="state"
        label="State"
        value={@state_filter}
        options={[{"", "All"}, {"unpacked", "Unpacked"}, {"packed", "Packed"}]}
      />
      <span class="td-toolbar-count" id="view-serials-count">
        <b>{number(@batch_serial_total)}</b> serials · <b>{number(@batch_packed)}</b> packed
      </span>
    </div>

    <div :if={@serials_error} id="manufacturer-serials-error" class="td-ban is-danger m-4">
      <span>{error_message(@serials_error)}</span>
      <.td_button id="retry-manufacturer-serials" label="Refresh" phx-click="retry" />
    </div>
    <.serials_loading_panel :if={@serials_loading} id="view-serials-loading" full />
    <div
      :if={@serial_page && @serial_page.total_entries == 0}
      id="view-serials-empty"
      class="td-pad td-empty-wrap"
    >
      <div class="td-card td-empty-card">
        <p class="td-empty-title">No matching serials</p>

        <p class="td-note">Try another serial, or clear the search and filters.</p>
        <.td_button id="view-serials-clear" label="Clear search" phx-click="reset" />
      </div>
    </div>

    <div :if={@serial_page && @serial_page.total_entries > 0} class="td-list-table">
      <table class="td-rows" id="manufacturer-serials">
        <thead>
          <tr>
            <th>Code</th><th>Serial</th><th>Batch</th><th>Expires</th><th>State</th><th>
              Shipper SSCC
            </th>
          </tr>
        </thead>

        <tbody>
          <.serial_row
            :for={serial <- @serial_page.entries}
            serial={serial}
            product={@product}
            batch={@selected_batch}
            return_to={current_page(assigns)}
            full
          />
        </tbody>
      </table>
    </div>

    <.pagination
      :if={@serial_page && @serial_page.total_entries > 0}
      page={@serial_page}
      path={view_serials_path(assigns)}
    />
    """
  end
end
