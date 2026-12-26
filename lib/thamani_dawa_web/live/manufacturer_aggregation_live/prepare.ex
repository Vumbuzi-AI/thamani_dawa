defmodule ThamaniDawaWeb.ManufacturerAggregationLive.Prepare do
  use ThamaniDawaWeb, :live_view

  on_mount ThamaniDawaWeb.QzPrint

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.BulkPack
  alias ThamaniDawa.Manufacturing.BulkPackRun
  alias ThamaniDawa.Manufacturing.Destination
  alias ThamaniDawa.Manufacturing.Mobile
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.GlnField
  alias ThamaniDawaWeb.LiveAuthorization

  @refresh_ms 2_000
  @serials_per_page 50
  @destination_field_id "prepare-destination-gln"

  def mount(%{"id" => id} = params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    batch = Manufacturing.get_batch!(organization_id, id)

    if batch.shipper_labels_requested do
      {:ok,
       socket
       |> put_flash(
         :info,
         "This batch's shippers were created with its serials. Check packing instead."
       )
       |> push_navigate(to: ~p"/manufacturer/batches/#{batch.id}/pack")}
    else
      mount_local_batch(params, batch, socket)
    end
  end

  def mount(%{"gtin" => gtin, "batch" => batch_no} = params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    product = Manufacturing.get_product_by_gtin!(organization_id, gtin)
    return_to = ThamaniDawaWeb.ReturnTo.path(params, ~p"/manufacturer/aggregations")

    case find_gs1_batch(organization_id, product, batch_no) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "That batch is no longer available in GS1.")
         |> push_navigate(to: return_to)}

      batch ->
        {:ok,
         socket
         |> prepare_socket(params, product, batch, false)
         |> assign(:return_to, return_to)}
    end
  end

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> put_flash(:error, "Choose a batch to create shippers for.")
     |> push_navigate(to: ~p"/manufacturer/aggregations")}
  end

  defp mount_local_batch(params, batch, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    product = Manufacturing.get_product!(organization_id, batch.manufacturer_product_id)
    id = batch.id

    socket =
      socket
      |> prepare_socket(params, product, batch, true)
      |> assign(:return_to, ThamaniDawaWeb.ReturnTo.path(params, ~p"/manufacturer/batches/#{id}"))

    socket =
      if connected?(socket) and not socket.assigns.completed? do
        socket
        |> auto_prepare_batch()
        |> ensure_scan_box()
        |> schedule_refresh()
      else
        socket
      end

    {:ok, socket}
  end

  def handle_event("toggle_serial", %{"serial" => serial}, socket) do
    selected = socket.assigns.selected_serials
    on_page? = Enum.any?(socket.assigns.paged_serial_rows, &(&1.serial == serial))

    selected =
      cond do
        MapSet.member?(selected, serial) -> MapSet.delete(selected, serial)
        on_page? -> MapSet.put(selected, serial)
        true -> selected
      end

    {:noreply,
     assign(socket, :selected_serials, cap_selected(selected, socket.assigns.packs_per_shipper))}
  end

  def handle_event("preview_serial", %{"serial" => serial}, socket) do
    row = Enum.find(socket.assigns.paged_serial_rows, &(&1.serial == serial))
    {:noreply, assign(socket, :preview_serial, row)}
  end

  def handle_event("close_preview_serial", _params, socket) do
    {:noreply, assign(socket, :preview_serial, nil)}
  end

  def handle_event("show_section", %{"section" => "scan"}, socket) do
    if scan_available?(socket.assigns),
      do: {:noreply, socket |> assign(:section, "scan") |> ensure_scan_box()},
      else: {:noreply, socket}
  end

  def handle_event("show_section", %{"section" => section}, socket)
      when section in ["serials", "shippers", "pallets"],
      do: {:noreply, assign(socket, :section, section)}

  def handle_event("scan_pack", %{"raw_gs1" => raw}, %{assigns: %{scan_label: %{}}} = socket)
      when is_binary(raw) do
    {:noreply, confirm_scan_label(socket, raw)}
  end

  def handle_event("scan_pack", %{"raw_gs1" => raw}, socket) when is_binary(raw) do
    {:noreply, scan_pack(socket, raw)}
  end

  def handle_event("scan_label_print_result", params, %{assigns: %{scan_label: %{}}} = socket) do
    {:noreply, apply_label_print_result(socket, params)}
  end

  def handle_event("scan_label_print_result", _params, socket), do: {:noreply, socket}

  def handle_event("scan_label_job_status", params, %{assigns: %{scan_label: %{}}} = socket) do
    {:noreply, apply_label_job_status(socket, params)}
  end

  def handle_event("scan_label_job_status", _params, socket), do: {:noreply, socket}

  def handle_event(
        "continue_scan_label",
        _params,
        %{assigns: %{scan_label: %{status: status}}} = socket
      )
      when status in [:sent, :completed, :unconfirmed] do
    {:noreply, socket |> continue_after_label() |> push_event("scan_feedback", %{ok: true})}
  end

  def handle_event("retry_scan_label", _params, %{assigns: %{scan_label: %{}}} = socket) do
    {:noreply, print_scan_label(socket, socket.assigns.scan_label.shipper)}
  end

  def handle_event(
        "skip_scan_label",
        _params,
        %{assigns: %{scan_label: %{shipper: shipper}}} = socket
      ) do
    {:noreply,
     socket
     |> assign(:scan_label, nil)
     |> scan_feedback(
       :error,
       "Label not confirmed for #{shipper.code}",
       "Reprint it from Last closed shipper or the Shippers tab before dispatch."
     )}
  end

  def handle_event(event, _params, socket)
      when event in ~w(continue_scan_label retry_scan_label skip_scan_label),
      do: {:noreply, socket}

  def handle_event("manual_add", %{"serial" => serial}, socket) when is_binary(serial) do
    {:noreply, add_manual_serial(socket, serial)}
  end

  def handle_event("release_scan", %{"serial" => serial}, socket) when is_binary(serial) do
    {:noreply, release_scanned_serial(socket, serial)}
  end

  def handle_event("toggle_manual", _params, socket) do
    socket = update(socket, :scan_manual_open?, &(!&1))
    {:noreply, load_manual_rows(socket)}
  end

  def handle_event("take_over_box", _params, %{assigns: %{scan_box: %{id: id}}} = socket) do
    announce_box_owner(id, socket.assigns.scan_tab_token)

    {:noreply,
     socket
     |> assign(:scan_readonly?, false)
     |> reload_scan_box()
     |> scan_feedback(:ok, "This tab is now filling the shipper", nil)}
  end

  def handle_event("close_scan_shipper", _params, socket) do
    {:noreply, close_scan_shipper(socket)}
  end

  def handle_event(event, _params, socket)
      when event in ~w(scan_pack manual_add release_scan take_over_box),
      do: {:noreply, socket}

  def handle_event("serial_page", %{"to" => to}, socket) do
    case Integer.parse(to) do
      {page, ""} -> {:noreply, assign_serial_page(socket, page)}
      _other -> {:noreply, socket}
    end
  end

  def handle_event("select_next_unpacked", _params, socket) do
    next_group =
      if socket.assigns.local_batch? do
        socket.assigns.current_scope.organization_id
        |> Manufacturing.next_unpacked_serials(
          socket.assigns.batch.id,
          socket.assigns.packs_per_shipper || 0,
          unlinked_reserved(socket)
        )
      else
        Enum.take(socket.assigns.unpacked_serials, socket.assigns.packs_per_shipper || 0)
      end

    {:noreply, assign(socket, :selected_serials, MapSet.new(next_group))}
  end

  def handle_event("clear_selected_serials", _params, socket),
    do: {:noreply, assign(socket, :selected_serials, MapSet.new())}

  def handle_event("open_bulk_pack", _params, %{assigns: %{local_batch?: true}} = socket) do
    {:noreply,
     socket
     |> assign(:bulk_pack_open?, true)
     |> assign(:bulk_pack_error, nil)
     |> assign(:bulk_pack_total, bulk_packable_count(socket))
     |> assign(:bulk_pack_size, socket.assigns.packs_per_shipper)
     |> assign(:bulk_pack_form, bulk_pack_form(socket.assigns.packs_per_shipper))}
  end

  def handle_event("open_bulk_pack", _params, socket), do: {:noreply, socket}

  def handle_event("close_bulk_pack", _params, socket),
    do: {:noreply, assign(socket, bulk_pack_open?: false, bulk_pack_error: nil)}

  def handle_event("validate_bulk_pack", %{"bulk_pack" => %{"group_size" => value}}, socket) do
    {:noreply,
     socket
     |> assign(:bulk_pack_size, parse_group_size(value))
     |> assign(:bulk_pack_form, to_form(%{"group_size" => value}, as: :bulk_pack))}
  end

  def handle_event("start_bulk_pack", %{"bulk_pack" => %{"group_size" => value}}, socket) do
    size = parse_group_size(value)

    cond do
      is_nil(size) ->
        {:noreply,
         assign(
           socket,
           :bulk_pack_form,
           bulk_pack_form(value, group_size: {"Enter a whole number above 0", []})
         )}

      not shipper_creation_possible?(socket.assigns) ->
        {:noreply,
         assign(
           socket,
           :bulk_pack_error,
           "Set a ship-from GLN and a destination before packing."
         )}

      true ->
        start_bulk_pack(socket, size)
    end
  end

  def handle_event("cancel_bulk_pack", _params, socket) do
    case socket.assigns.bulk_pack_run do
      %BulkPackRun{status: "running", id: id} ->
        case BulkPack.cancel(socket.assigns.current_scope, id) do
          {:error, :forbidden} ->
            LiveAuthorization.deny(socket)

          _result ->
            {:noreply,
             socket
             |> put_flash(
               :info,
               "Packing stopped. Shippers already created stay; the rest are still unpacked."
             )
             |> load_page_data()}
        end

      _other ->
        {:noreply, socket}
    end
  end

  def handle_event("create_shipper", _params, socket) do
    selected = selected_serials_in_order(socket.assigns)

    cond do
      socket.assigns.completed? ->
        {:noreply, put_flash(socket, :error, "This batch is complete.")}

      selected == [] ->
        {:noreply, put_flash(socket, :error, "Select at least one serial to create a shipper.")}

      not shipper_creation_possible?(socket.assigns) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Set a ship-from GLN, a destination and units per shipper before creating a shipper."
         )}

      socket.assigns.creating_shipper ->
        {:noreply, socket}

      true ->
        create_shipper(socket, selected)
    end
  end

  def handle_event("open_registry_setup", _params, socket) do
    {:noreply, assign(socket, setup_open?: true, setup_error: nil)}
  end

  def handle_event("close_registry_setup", _params, socket) do
    {:noreply, assign(socket, setup_open?: false, setup_error: nil)}
  end

  def handle_event("toggle_address_destination", _params, socket) do
    address_mode? = not socket.assigns.address_mode?

    {:noreply,
     socket
     |> assign(:address_mode?, address_mode?)
     |> assign(:setup_error, nil)
     |> assign(
       :shipper_quantity_form,
       shipper_quantity_form(
         socket.assigns.packs_per_shipper,
         address_params(socket, address_mode?)
       )
     )}
  end

  def handle_event(
        "configure_registry_setup",
        %{"shipper_quantity" => %{"packs_per_shipper" => value} = setup_params},
        socket
      ) do
    with :ok <- LiveAuthorization.authorize(socket, :mfg_shippers_generate),
         {:ok, socket} <- apply_origin(socket, setup_params),
         {:ok, socket} <- resolve_setup_destination(socket, setup_params),
         {quantity, ""} <- Integer.parse(value),
         :ok <- validate_shipper_quantity(quantity),
         {:ok, batch} <- persist_shipper_quantity(socket, quantity) do
      {:noreply,
       socket
       |> assign(:batch, batch)
       |> assign(:packs_per_shipper, quantity)
       |> assign(:shipper_quantity_form, shipper_quantity_form(quantity))
       |> assign(:setup_open?, false)
       |> assign(:setup_error, nil)}
    else
      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, :destination_required} ->
        {:noreply, assign(socket, :setup_error, "Choose a destination GLN to continue.")}

      {:error, :origin_not_allowed} ->
        {:noreply,
         assign(socket, :setup_error, "Choose one of your manufacturing sites to ship from.")}

      {:error, :destination_unverified} ->
        {:noreply,
         assign(socket, :setup_error, "We couldn't verify this GLN. Choose another party.")}

      {:error, {:address, errors}} ->
        {:noreply,
         socket
         |> assign(:shipper_quantity_form, shipper_quantity_form(value, setup_params, errors))
         |> assign(:setup_error, "Check the destination address.")}

      _ ->
        {:noreply,
         socket
         |> assign(:shipper_quantity_form, shipper_quantity_form(value))
         |> assign(
           :setup_error,
           "Enter a positive whole number of units per shipper."
         )}
    end
  end

  def handle_event("toggle_shipper", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {shipper_id, ""} ->
        if socket.assigns.open_shipper_id == shipper_id do
          {:noreply, open_shipper(socket, nil)}
        else
          {:noreply, open_shipper(socket, shipper_id)}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("open_label", %{"id" => id}, socket) do
    case Integer.parse(id) do
      {shipper_id, ""} ->
        case Enum.find(socket.assigns.shippers, &(&1.id == shipper_id)) do
          nil -> {:noreply, socket}
          shipper -> {:noreply, assign(socket, :label_shipper, shipper)}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("close_label", _params, socket),
    do: {:noreply, assign(socket, :label_shipper, nil)}

  def handle_info({:gln_selected, @destination_field_id, party}, socket) do
    if LiveAuthorization.can?(socket, :mfg_batch_parties_edit) do
      socket =
        socket
        |> assign(:to_party, party)
        |> set_destination(party)
        |> persist_destination(party)
        |> assign(:setup_error, nil)

      {:noreply, socket}
    else
      LiveAuthorization.deny(socket)
    end
  end

  def handle_info({:pack_box_owner, box_id, token}, socket) do
    case socket.assigns.scan_box do
      %{id: ^box_id} when token != socket.assigns.scan_tab_token ->
        {:noreply,
         socket
         |> assign(:scan_readonly?, true)
         |> scan_feedback(:error, "Opened in another tab", "Take over to keep scanning here.")}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_info(:refresh_shippers, %{assigns: %{completed?: true}} = socket) do
    {:noreply, socket}
  end

  def handle_info(:refresh_shippers, socket) do
    {:noreply, socket |> load_page_data() |> schedule_refresh()}
  end

  defp open_shipper(socket, nil),
    do: socket |> assign(:open_shipper_id, nil) |> assign(:open_serials, [])

  defp open_shipper(socket, shipper_id) do
    case Enum.find(socket.assigns.shippers, &(&1.id == shipper_id)) do
      nil ->
        open_shipper(socket, nil)

      shipper ->
        socket
        |> assign(:open_shipper_id, shipper.id)
        |> assign(:open_serials, shipper_print_serials(shipper))
    end
  end

  defp prepare_socket(socket, params, product, batch, local_batch?) do
    organization_id = socket.assigns.current_scope.organization_id
    origin_sites = origin_sites(socket.assigns.current_scope)
    site = origin_site(batch, origin_sites) || current_site(socket)
    organization = Organizations.get_organization!(organization_id)
    party = batch_fields(batch, site, organization)

    socket
    |> assign(:page_title, "Create shippers")
    |> assign(:origin_sites, origin_sites)
    |> assign(:product, product)
    |> assign(:batch, batch)
    |> assign(:local_batch?, local_batch?)
    |> assign(:completed?, batch_completed?(batch))
    |> assign(:return_to, ThamaniDawaWeb.ReturnTo.path(params, ~p"/manufacturer/aggregations"))
    |> assign(:open_shipper_id, nil)
    |> assign(:open_serials, [])
    |> assign(:label_shipper, nil)
    |> assign(:print_serials_shipper, nil)
    |> assign(:print_serials, [])
    |> assign(:selected_serials, preselected_serials(params))
    |> assign(:preview_serial, nil)
    |> assign(:section, if(params["serials"] in [nil, ""], do: nil, else: "serials"))
    |> assign(:serial_page, 1)
    |> assign(:creating_shipper, nil)
    |> assign(:new_shipper_id, nil)
    |> assign(:bulk_pack_open?, false)
    |> assign(:bulk_pack_error, nil)
    |> assign(:bulk_pack_form, bulk_pack_form(Map.get(batch, :packs_per_shipper)))
    |> assign(:bulk_pack_run, nil)
    |> assign(:bulk_pack_total, 0)
    |> assign(:bulk_pack_size, nil)
    |> assign(:packs_per_shipper, Map.get(batch, :packs_per_shipper))
    |> assign(:address_mode?, local_batch? and Destination.address?(batch))
    |> assign(
      :shipper_quantity_form,
      shipper_quantity_form(
        Map.get(batch, :packs_per_shipper),
        address_params_from(batch, local_batch? and Destination.address?(batch))
      )
    )
    |> assign(
      :setup_open?,
      params["mode"] == "edit_shipment" or
        is_nil(Map.get(batch, :packs_per_shipper)) or
        not (valid_gln?(party.to_gln) or (local_batch? and Destination.address?(batch)))
    )
    |> assign(:setup_error, nil)
    |> assign(:from_gln, party.from_gln)
    |> assign(:from_company_name, party.from_company_name)
    |> assign(:from_address, party.from_address)
    |> assign(:to_gln, party.to_gln)
    |> assign(:to_company_name, party.to_company_name)
    |> assign(:to_address, party.to_address)
    |> assign(:to_party, destination_party(party))
    |> assign(:destination_field_id, @destination_field_id)
    |> assign(:scan_box, nil)
    |> assign(:scan_box_error, nil)
    |> assign(:scan_feedback, nil)
    |> assign(:scan_saving?, false)
    |> assign(:scan_readonly?, false)
    |> assign(:scan_manual_open?, false)
    |> assign(:scan_manual_rows, [])
    |> assign(:scan_last_shipper, nil)
    |> assign(:scan_label, nil)
    |> assign(:scan_tab_token, System.unique_integer([:positive]))
    |> load_page_data(organization_id)
  end

  defp scan_available?(assigns) do
    assigns.local_batch? and not assigns.completed? and shipper_creation_possible?(assigns)
  end

  defp ensure_scan_box(%{assigns: %{scan_box: %{}}} = socket), do: socket

  defp ensure_scan_box(socket) do
    if connected?(socket) and socket.assigns.section == "scan" and scan_available?(socket.assigns) do
      open_scan_box(socket)
    else
      socket
    end
  end

  defp open_scan_box(socket) do
    %{current_scope: scope, batch: batch} = socket.assigns
    from_party = {socket.assigns.from_gln, socket.assigns.from_company_name}

    case Mobile.open_web_box(scope, batch.id, from_party) do
      {:ok, _state, box} ->
        Phoenix.PubSub.subscribe(ThamaniDawa.PubSub, box_topic(box.id))
        announce_box_owner(box.id, socket.assigns.scan_tab_token)

        socket
        |> assign(:scan_box, box)
        |> assign(:scan_box_error, nil)
        |> assign(:scan_readonly?, false)

      {:error, reason} ->
        socket
        |> assign(:scan_box, nil)
        |> assign(:scan_box_error, open_box_error(reason))
    end
  end

  defp box_topic(box_id), do: "manufacturer_pack_box:#{box_id}"

  defp announce_box_owner(box_id, token) do
    Phoenix.PubSub.broadcast(
      ThamaniDawa.PubSub,
      box_topic(box_id),
      {:pack_box_owner, box_id, token}
    )
  end

  defp reload_scan_box(%{assigns: %{scan_box: %{id: id}}} = socket) do
    case Mobile.get_web_box(socket.assigns.current_scope, id) do
      {:ok, %{status: "draft"} = box} -> assign(socket, :scan_box, box)
      _ -> socket |> assign(:scan_box, nil) |> ensure_scan_box()
    end
  end

  defp reload_scan_box(socket), do: ensure_scan_box(socket)

  defp scan_count(%{scan_box: %{serials: serials}}), do: length(serials)
  defp scan_count(_assigns), do: 0

  defp scan_target(assigns) do
    case assigns.packs_per_shipper do
      packs when is_integer(packs) and packs > 0 ->
        min(packs, assigns.unpacked_count + scan_count(assigns))

      _ ->
        0
    end
  end

  defp scan_full?(assigns) do
    target = scan_target(assigns)
    target > 0 and scan_count(assigns) >= target
  end

  defp scan_pack(socket, raw) do
    case ThamaniDawa.GS1Decoder.split(raw) do
      [] -> socket
      [code] -> scan_one_pack(socket, code)
      codes -> scan_many_packs(socket, codes)
    end
  end

  defp scan_one_pack(socket, raw) do
    case scan_blocker(socket.assigns, raw) do
      nil -> claim_scanned(socket, raw)
      {title, detail} -> reject_scan(socket, title, detail)
    end
  end

  defp scan_many_packs(socket, codes) do
    codes = Enum.uniq_by(codes, &code_serial/1)

    {socket, failures} =
      Enum.reduce(codes, {socket, []}, fn code, {socket, failures} ->
        socket = scan_one_pack(socket, code)

        case socket.assigns.scan_feedback do
          %{tone: :error} = feedback -> {socket, [{code, feedback} | failures]}
          _ -> {socket, failures}
        end
      end)

    added = length(codes) - length(failures)

    cond do
      failures == [] ->
        scan_feedback(
          socket,
          :ok,
          "Added #{number(added)} packs",
          socket.assigns.scan_feedback.detail
        )

      true ->
        detail =
          failures
          |> Enum.reverse()
          |> Enum.group_by(fn {_code, feedback} -> failure_reason(feedback) end, fn {code, _} ->
            code_serial(code)
          end)
          |> Enum.map_join(" · ", fn {reason, serials} ->
            "#{reason}: #{Enum.join(serials, ", ")}"
          end)

        title =
          if added == 0,
            do: "No packs added",
            else: "Added #{number(added)} of #{number(length(codes))} packs"

        scan_feedback(socket, :error, title, detail)
    end
  end

  defp failure_reason(%{title: "Not added", detail: detail}) when is_binary(detail),
    do: short_reason(detail)

  defp failure_reason(%{title: title}) do
    if title =~ ~r/ is already in this shipper$/,
      do: "Already in this shipper",
      else: short_reason(title)
  end

  defp short_reason(text) do
    text
    |> String.replace(~r/^That (pack|serial) (is |isn't )?/, fn m ->
      if m =~ "isn't", do: "Not ", else: ""
    end)
    |> String.trim_trailing(".")
    |> upcase_first()
  end

  defp upcase_first(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest
  defp upcase_first(text), do: text

  defp code_serial(code) do
    case ThamaniDawa.GS1Decoder.parse(code) do
      {:ok, %{serial: serial}} when is_binary(serial) -> serial
      _ -> code
    end
  end

  defp scan_blocker(assigns, raw) do
    cond do
      is_nil(assigns.scan_box) ->
        {"No open shipper", assigns.scan_box_error || "Open the Scan tab again."}

      assigns.scan_readonly? ->
        {"Opened in another tab", "Take over to keep scanning here."}

      assigns.scan_saving? ->
        {"Closing shipper", "Wait for the label, then keep scanning."}

      scan_full?(assigns) ->
        {"Shipper is full", "Close this shipper before scanning more packs."}

      sscc_only?(raw) ->
        {"That's a shipper label", "Scan the DataMatrix on each pack."}

      true ->
        nil
    end
  end

  defp sscc_only?(raw) do
    case ThamaniDawa.GS1Decoder.parse(raw) do
      {:ok, %{sscc: sscc, serial: nil}} when is_binary(sscc) -> true
      _ -> false
    end
  end

  defp claim_scanned(socket, raw) do
    result = Mobile.claim_web_scan(socket.assigns.current_scope, socket.assigns.scan_box.id, raw)
    apply_claim(socket, result)
  end

  defp add_manual_serial(socket, serial) do
    case scan_blocker(socket.assigns, serial) do
      nil ->
        result =
          Mobile.add_web_serial(socket.assigns.current_scope, socket.assigns.scan_box.id, serial)

        socket |> apply_claim(result) |> load_manual_rows()

      {title, detail} ->
        reject_scan(socket, title, detail)
    end
  end

  defp apply_claim(socket, {:ok, :created, %{serial: serial}}) do
    socket =
      socket
      |> reload_scan_box()
      |> load_page_data()

    {title, detail} =
      if scan_full?(socket.assigns),
        do: {"Shipper full · #{serial}", "Closing the shipper and printing its label…"},
        else: {"Added #{serial}", nil}

    socket =
      socket
      |> scan_feedback(:ok, title, detail)
      |> push_event("scan_feedback", %{ok: true})

    if scan_full?(socket.assigns), do: close_scan_shipper(socket), else: socket
  end

  defp apply_claim(socket, {:ok, :repeat, %{serial: serial}}) do
    reject_scan(socket, "#{serial} is already in this shipper", nil)
  end

  defp apply_claim(socket, {:error, reason}) do
    reject_scan(socket, "Not added", scan_error(reason))
  end

  defp scan_label_selector(shipper), do: "#scan-print-label-content-#{shipper.id}"

  defp print_scan_label(socket, shipper) do
    socket
    |> assign(:scan_label, %{shipper: shipper, status: :printing, printer: nil, error: nil})
    |> push_event("print_scan_label", %{
      selector: scan_label_selector(shipper),
      shipper_id: shipper.id
    })
  end

  defp apply_label_print_result(socket, %{"ok" => true} = params) do
    %{shipper: shipper} = label = socket.assigns.scan_label
    organization_id = socket.assigns.current_scope.organization_id
    _ = Manufacturing.mark_shipper_label_printed(organization_id, shipper.id)

    socket
    |> assign(:scan_label, %{label | status: :sent, printer: params["printer"], error: nil})
  end

  defp apply_label_print_result(socket, params) do
    label = socket.assigns.scan_label

    error =
      case params["reason"] do
        "qz_unavailable" -> :qz_unavailable
        "printer_offline" -> {:printer_offline, printer_status(params["status"])}
        _ -> :printer
      end

    socket
    |> assign(:scan_label, %{label | status: :failed, printer: params["printer"], error: error})
    |> push_event("scan_feedback", %{ok: false})
  end

  defp apply_label_job_status(socket, %{"shipper_id" => shipper_id, "state" => state} = params) do
    label = socket.assigns.scan_label

    cond do
      to_string(shipper_id) != to_string(label.shipper.id) or label.status != :sent ->
        socket

      state == "completed" ->
        socket
        |> assign(:scan_label, %{label | status: :completed})
        |> push_event("scan_feedback", %{ok: true})

      state == "stuck" ->
        socket
        |> assign(:scan_label, %{
          label
          | status: :failed,
            error: {:printer_offline, printer_status(params["status"])}
        })
        |> push_event("scan_feedback", %{ok: false})

      true ->
        assign(socket, :scan_label, %{label | status: :unconfirmed})
    end
  end

  defp apply_label_job_status(socket, _params), do: socket

  defp printer_status(status) when is_binary(status) and status != "",
    do: status |> String.slice(0, 60) |> String.replace("_", " ") |> String.downcase()

  defp printer_status(_status), do: "offline"

  defp confirm_scan_label(socket, raw) do
    %{shipper: shipper} = label = socket.assigns.scan_label

    cond do
      label_scan_matches?(raw, shipper.code) ->
        socket |> continue_after_label() |> push_event("scan_feedback", %{ok: true})

      label.status in [:sent, :completed, :unconfirmed] ->
        socket |> continue_after_label() |> scan_pack(raw)

      true ->
        socket
        |> assign(:scan_label, Map.put(label, :wrong_scan, String.slice(raw, 0, 80)))
        |> push_event("scan_feedback", %{ok: false})
    end
  end

  defp continue_after_label(socket) do
    %{shipper: shipper} = socket.assigns.scan_label
    organization_id = socket.assigns.current_scope.organization_id
    _ = Manufacturing.confirm_shipper_label(organization_id, shipper.id)

    socket
    |> assign(:scan_label, nil)
    |> scan_feedback(
      :ok,
      "Label printed for #{shipper.code}",
      if(socket.assigns.scan_box,
        do: "Scan the first pack for the next shipper.",
        else: "Every pack in this batch is now packed."
      )
    )
  end

  defp label_scan_matches?(raw, code) do
    decoded =
      raw
      |> ThamaniDawa.GS1Decoder.split()
      |> Enum.find_value(fn chunk ->
        case ThamaniDawa.GS1Decoder.parse(chunk) do
          {:ok, %{sscc: sscc}} when is_binary(sscc) -> sscc
          _ -> nil
        end
      end)

    decoded == code or String.contains?(String.replace(raw, ~r/\D/, ""), "00" <> code)
  end

  defp reject_scan(socket, title, detail) do
    socket
    |> scan_feedback(:error, title, detail)
    |> push_event("scan_feedback", %{ok: false})
  end

  defp release_scanned_serial(%{assigns: %{scan_box: %{id: id}}} = socket, serial) do
    if socket.assigns.scan_readonly? or socket.assigns.scan_saving? do
      socket
    else
      case Mobile.release_web_scan(socket.assigns.current_scope, id, serial) do
        :ok ->
          socket
          |> reload_scan_box()
          |> load_page_data()
          |> load_manual_rows()
          |> scan_feedback(:ok, "Removed #{serial}", nil)

        {:error, reason} ->
          scan_feedback(socket, :error, "Not removed", scan_error(reason))
      end
    end
  end

  defp release_scanned_serial(socket, _serial), do: socket

  defp close_scan_shipper(%{assigns: %{scan_box: %{id: id, serials: [_ | _]}}} = socket) do
    if socket.assigns.scan_readonly? or socket.assigns.scan_saving? do
      socket
    else
      scope = socket.assigns.current_scope
      attrs = shipper_attrs(socket.assigns)
      site_gln = socket.assigns.from_gln

      socket
      |> assign(:scan_saving?, true)
      |> start_async(:close_scan_shipper, fn ->
        Mobile.save_web_box(scope, id, "web-#{id}", attrs, site_gln: site_gln)
      end)
    end
  end

  defp close_scan_shipper(socket), do: socket

  defp load_manual_rows(%{assigns: %{scan_manual_open?: true}} = socket) do
    rows =
      Manufacturing.next_unpacked_serials(
        socket.assigns.current_scope.organization_id,
        socket.assigns.batch.id,
        20,
        unlinked_reserved(socket)
      )

    assign(socket, :scan_manual_rows, rows)
  end

  defp load_manual_rows(socket), do: assign(socket, :scan_manual_rows, [])

  defp scan_feedback(socket, tone, title, detail) do
    assign(socket, :scan_feedback, %{
      tone: tone,
      title: title,
      detail: detail,
      at: System.unique_integer([:positive])
    })
  end

  defp scan_error(:unreadable), do: "Couldn't read that code. Scan the pack's DataMatrix."
  defp scan_error(:wrong_batch), do: "That pack is from a different product or batch."
  defp scan_error(:not_unpacked), do: "That pack is already in a shipper."
  defp scan_error(:serial_not_available), do: "That pack is marked damaged or unused."
  defp scan_error(:already_claimed), do: "That pack is already in another open shipper."
  defp scan_error(:unknown_serial), do: "That serial isn't part of this batch."
  defp scan_error(:shipper_full), do: "This shipper is full. Close it first."
  defp scan_error(:batch_completed), do: "This batch is complete."
  defp scan_error(:not_editable), do: "This shipper is already closed."
  defp scan_error(:not_found), do: "This shipper is no longer open. Refresh the page."
  defp scan_error(:forbidden), do: "You don't have permission to pack shippers."
  defp scan_error(:unavailable), do: "Couldn't check GS1 right now. Try again."
  defp scan_error(_reason), do: "Something went wrong. Try again."

  defp open_box_error(:no_unpacked),
    do: "Nothing to scan. Every serial in this batch is already in a shipper."

  defp open_box_error(reason), do: scan_error(reason)

  defp close_error(:empty_box), do: "Scan at least one pack first."
  defp close_error(:shipper_full), do: "This shipper holds more packs than allowed."
  defp close_error({:gs1_rejected, message}) when is_binary(message), do: message
  defp close_error(reason), do: shipper_error(reason)

  defp current_site(socket) do
    scope = socket.assigns.current_scope

    case scope.current_site_id do
      nil -> nil
      site_id -> Sites.get_site!(scope.organization_id, site_id)
    end
  end

  # Manufacturing sites this user may ship from: every active one for an
  # admin, otherwise the ones they are assigned to. A batch shows the picker
  # only when there is more than one.
  defp origin_sites(scope) do
    sites =
      scope.organization_id
      |> Sites.list_sites()
      |> Enum.filter(
        &(&1.is_active and :manufacturing in (&1.activities || []) and &1.gln not in [nil, ""])
      )
      |> Enum.sort_by(&{not is_nil(&1.contract_manufacturer_id), &1.name})

    if ThamaniDawa.Accounts.Scope.admin?(scope) do
      sites
    else
      allowed = assigned_site_ids(scope)
      Enum.filter(sites, &(&1.id in allowed))
    end
  end

  defp assigned_site_ids(%{user: %{sites: sites}} = scope) when is_list(sites),
    do: Enum.map(sites, & &1.id) ++ List.wrap(scope.current_site_id)

  defp assigned_site_ids(scope), do: List.wrap(scope.current_site_id)

  # The site a batch was set to ship from, when it is still one of the
  # user's choices. Otherwise the current site decides, as before.
  defp origin_site(batch, origin_sites) do
    case batch_value(batch, :from_gln) do
      gln when is_binary(gln) and gln != "" -> Enum.find(origin_sites, &(&1.gln == gln))
      _ -> nil
    end
  end

  defp origin_options(origin_sites) do
    Enum.map(origin_sites, fn site ->
      label =
        if site.contract_manufacturer,
          do: "#{site.name} · contract · GLN #{site.gln}",
          else: "#{site.name} · GLN #{site.gln}"

      {label, site.gln}
    end)
  end

  defp apply_origin(socket, %{"from_gln" => gln}) when is_binary(gln) and gln != "" do
    case Enum.find(socket.assigns.origin_sites, &(&1.gln == gln)) do
      nil ->
        {:error, :origin_not_allowed}

      site ->
        {:ok,
         socket
         |> assign(:from_gln, site.gln)
         |> assign(:from_company_name, site.name)
         |> assign(:from_address, site.address)}
    end
  end

  defp apply_origin(socket, _params), do: {:ok, socket}

  defp origin_attrs(assigns) do
    %{
      from_gln: assigns.from_gln,
      from_company_name: assigns.from_company_name,
      from_address: assigns.from_address
    }
  end

  defp batch_fields(batch, site, organization) do
    %{
      from_gln: first_present([site_value(site, :gln), batch_value(batch, :from_gln)]),
      from_company_name:
        first_present([
          site_value(site, :name),
          batch_value(batch, :from_company_name),
          organization.name
        ]),
      from_address:
        first_present([site_value(site, :address), batch_value(batch, :from_address)]),
      to_gln: first_present([batch_value(batch, :to_gln)]),
      to_company_name: first_present([batch_value(batch, :to_company_name)]),
      to_address: first_present([batch_value(batch, :to_address)])
    }
  end

  defp first_present(values, default \\ "")

  defp first_present([value | _rest], _default) when is_binary(value) and value != "", do: value

  defp first_present([_value | rest], default), do: first_present(rest, default)
  defp first_present([], default), do: default

  defp batch_value(batch, key), do: Map.get(batch, key)

  defp batch_completed?(batch) do
    value =
      case batch do
        %{manufacturing_completed_at: completed_at} -> completed_at
        %{"manufacturing_completed_at" => completed_at} -> completed_at
        _ -> nil
      end

    not is_nil(value)
  end

  defp site_value(nil, _key), do: nil
  defp site_value(site, key), do: Map.get(site, key)

  defp destination_party(%{to_gln: gln, to_company_name: company, to_address: address})
       when is_binary(gln) and gln != "" do
    %{
      gln: gln,
      company: present_string(company),
      address: present_string(address),
      source: :gs1,
      gs1_verified: true
    }
  end

  defp destination_party(_party), do: nil

  defp present_string(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present_string(_value), do: nil

  defp find_gs1_batch(organization_id, product, batch_no) do
    batches =
      case Manufacturing.fetch_product_batches(organization_id, product.gtin) do
        {:ok, rows} -> rows
        {:error, _reason} -> Manufacturing.local_product_batches(organization_id, product.gtin)
      end

    Enum.find(batches, &(&1.batch_no == batch_no))
  end

  defp schedule_refresh(socket) do
    Process.send_after(self(), :refresh_shippers, @refresh_ms)
    socket
  end

  defp load_page_data(socket, organization_id \\ nil)

  defp load_page_data(%{assigns: %{local_batch?: true}} = socket, organization_id) do
    organization_id = organization_id || socket.assigns.current_scope.organization_id
    product = socket.assigns.product
    batch = socket.assigns.batch
    counts = Manufacturing.batch_packing_counts(organization_id, batch.id)

    {shippers, _by_serial} =
      Manufacturing.list_batch_shippers(organization_id, product.gtin, batch.batch_no)

    shippers = Enum.sort_by(shippers, &shipper_sort_key/1, :desc)

    label_shipper =
      case socket.assigns[:label_shipper] do
        %{id: shipper_id} -> Enum.find(shippers, &(&1.id == shipper_id))
        _ -> nil
      end

    section =
      socket.assigns[:section] ||
        cond do
          counts.unpacked == 0 or socket.assigns.completed? -> "shippers"
          scan_available?(socket.assigns) -> "scan"
          true -> "serials"
        end

    selected =
      socket.assigns
      |> Map.get(:selected_serials, MapSet.new())
      |> MapSet.to_list()
      |> then(&Manufacturing.declarable_among(organization_id, batch.id, &1))
      |> MapSet.new()
      |> cap_selected(socket.assigns[:packs_per_shipper])

    socket
    |> assign(:serials, [])
    |> assign(:serials_error, nil)
    |> assign(:serial_total, counts.total)
    |> assign(:unpacked_count, counts.unpacked)
    |> assign(:unpacked_serials, [])
    |> assign(:unpacked_serial_rows, [])
    |> assign(:selected_serials, selected)
    |> assign(:packed_serials_count, counts.packed)
    |> assign(:reserved_serials, MapSet.new(Enum.flat_map(shippers, &(&1.packed_serials || []))))
    |> assign(:shippers, shippers)
    |> assign_pallets(shippers)
    |> assign(:label_shipper, label_shipper)
    |> assign(:section, section)
    |> assign_serial_page(socket.assigns[:serial_page] || 1)
    |> assign_bulk_pack_run(BulkPack.latest_run(organization_id, batch.id))
  end

  defp load_page_data(socket, organization_id) do
    organization_id = organization_id || socket.assigns.current_scope.organization_id
    product = socket.assigns.product
    batch = socket.assigns.batch

    {serials, serials_error} =
      load_serial_rows(organization_id, socket.assigns.local_batch?, batch, product)

    {shippers, by_serial} =
      Manufacturing.list_batch_shippers(organization_id, product.gtin, batch.batch_no)

    serials = merge_reserved_serials(serials, by_serial, socket.assigns.local_batch?)
    unpacked_rows = Enum.reject(serials, & &1.manufacturer_shipper_sscc_id)
    unpacked = Enum.map(unpacked_rows, & &1.serial)

    selected =
      (socket.assigns[:selected_serials] || MapSet.new())
      |> Enum.filter(&(&1 in unpacked))
      |> MapSet.new()
      |> cap_selected(socket.assigns[:packs_per_shipper])

    label_shipper =
      case socket.assigns[:label_shipper] do
        %{id: shipper_id} -> Enum.find(shippers, &(&1.id == shipper_id))
        _ -> nil
      end

    shippers = Enum.sort_by(shippers, &shipper_sort_key/1, :desc)

    section =
      socket.assigns[:section] ||
        if(unpacked_rows != [] and not socket.assigns.completed?,
          do: "serials",
          else: "shippers"
        )

    socket
    |> assign(:serials, serials)
    |> assign(:serials_error, serials_error)
    |> assign(:serial_total, length(serials))
    |> assign(:unpacked_count, length(unpacked))
    |> assign(:unpacked_serials, unpacked)
    |> assign(:unpacked_serial_rows, unpacked_rows)
    |> assign(:selected_serials, selected)
    |> assign(:packed_serials_count, length(serials) - length(unpacked))
    |> assign(:shippers, shippers)
    |> assign_pallets(shippers)
    |> assign(:label_shipper, label_shipper)
    |> assign(:section, section)
    |> assign_serial_page(socket.assigns[:serial_page] || 1)
  end

  # The shipment form opens with this unit already selected and returns here on "back".
  defp ship_path(assigns, unit),
    do: ~p"/manufacturer/shipments/new?#{unit ++ [return_to: prepare_path(assigns)]}"

  defp prepare_path(%{local_batch?: true} = assigns),
    do:
      ~p"/manufacturer/aggregations/batches/#{assigns.batch.id}/prepare?#{[return_to: assigns.return_to]}"

  defp prepare_path(assigns),
    do:
      ~p"/manufacturer/aggregations/prepare?#{[gtin: assigns.product.gtin, batch: assigns.batch.batch_no, return_to: assigns.return_to]}"

  defp shipper_sort_key(shipper),
    do: {shipper |> Map.get(:inserted_at) |> sort_time(), Map.get(shipper, :id) || 0}

  defp sort_time(%DateTime{} = at), do: DateTime.to_unix(at)
  defp sort_time(%NaiveDateTime{} = at), do: at |> DateTime.from_naive!("Etc/UTC") |> sort_time()
  defp sort_time(_other), do: 0

  defp assign_pallets(socket, shippers) do
    pallet_ids =
      shippers
      |> Enum.map(& &1.manufacturer_pallet_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    pallets =
      Manufacturing.list_pallets_by_ids(
        socket.assigns.current_scope.organization_id,
        pallet_ids
      )

    eligible =
      Enum.filter(shippers, fn shipper ->
        shipper.status == "completed" and is_nil(shipper.manufacturer_pallet_id) and
          (shipper.count_of_trade_items || 0) > 0
      end)

    socket
    |> assign(:pallets, pallets)
    |> assign(:pallet_eligible_shippers, eligible)
    |> assign(
      :shippable_ids,
      Manufacturing.available_sscc_ids(
        socket.assigns.current_scope.organization_id,
        Enum.map(eligible, & &1.id)
      )
    )
  end

  defp assign_serial_page(%{assigns: %{local_batch?: true}} = socket, page) do
    result =
      Manufacturing.page_unpacked_serials(
        socket.assigns.current_scope.organization_id,
        socket.assigns.batch.id,
        page,
        @serials_per_page,
        unlinked_reserved(socket)
      )

    offset = (result.page_number - 1) * @serials_per_page
    entries = result.entries

    socket
    |> assign(:serial_page, result.page_number)
    |> assign(:serial_pages, result.total_pages)
    |> assign(:serial_offset, offset)
    |> assign(:unpacked_count, result.total_entries)
    |> assign(:paged_serial_rows, entries)
  end

  defp assign_serial_page(socket, page) do
    rows = socket.assigns.unpacked_serial_rows
    total = length(rows)
    pages = max(div(total + @serials_per_page - 1, @serials_per_page), 1)
    page = page |> max(1) |> min(pages)
    offset = (page - 1) * @serials_per_page

    socket
    |> assign(:serial_page, page)
    |> assign(:serial_pages, pages)
    |> assign(:serial_offset, offset)
    |> assign(:paged_serial_rows, Enum.slice(rows, offset, @serials_per_page))
  end

  defp unlinked_reserved(socket) do
    reserved =
      socket.assigns
      |> Map.get(:reserved_serials, MapSet.new())
      |> MapSet.to_list()

    reserved ++ draft_claimed_serials(socket)
  end

  # A run that finishes while the page is open sends the user to the shippers.
  defp assign_bulk_pack_run(socket, run) do
    case {socket.assigns[:bulk_pack_run], run} do
      {%BulkPackRun{id: id, status: "running"}, %BulkPackRun{id: id, status: "completed"}} ->
        socket
        |> assign(:bulk_pack_run, run)
        |> assign(:section, "shippers")
        |> put_flash(
          :info,
          "Packed #{number(run.serials_packed)} serials into #{number(run.shippers_created)} shippers."
        )

      _other ->
        assign(socket, :bulk_pack_run, run)
    end
  end

  defp bulk_pack_running?(%{bulk_pack_run: %BulkPackRun{status: "running"}}), do: true
  defp bulk_pack_running?(_assigns), do: false

  defp bulk_pack_form(size, errors \\ []) do
    to_form(%{"group_size" => size && to_string(size)},
      as: :bulk_pack,
      errors: errors,
      action: if(errors != [], do: :validate)
    )
  end

  # {full shippers, units in the last one (0 when it divides evenly)}
  defp bulk_pack_plan(total, size) when is_integer(size) and size > 0 and total > 0,
    do: {div(total, size), rem(total, size)}

  defp bulk_pack_plan(_total, _size), do: nil

  defp parse_group_size(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {size, ""} when size > 0 -> size
      _other -> nil
    end
  end

  defp parse_group_size(_value), do: nil

  defp bulk_packable_count(socket) do
    Manufacturing.count_unpacked_serials(
      socket.assigns.current_scope.organization_id,
      socket.assigns.batch.id,
      draft_claimed_serials(socket)
    )
  end

  defp draft_claimed_serials(%{assigns: %{local_batch?: true} = assigns}) do
    Mobile.claimed_serials(
      assigns.current_scope.organization_id,
      assigns.product.gtin,
      assigns.batch.batch_no
    )
  end

  defp draft_claimed_serials(_socket), do: []

  defp load_serial_rows(organization_id, false, batch, product) do
    case Manufacturing.fetch_batch_serials(organization_id, product.gtin, batch.batch_no) do
      {:ok, rows} -> {rows, nil}
      {:error, reason} -> {[], reason}
    end
  end

  defp merge_reserved_serials(serials, by_serial, local_batch?) do
    serials
    |> Enum.with_index(1)
    |> Enum.map(fn {row, index} ->
      row = if local_batch?, do: row, else: %{id: "gs1-#{index}", serial: row.serial}
      reserved = Map.get(by_serial, row.serial)
      linked = Map.get(row, :manufacturer_shipper_sscc_id)
      reserved_id = reserved && reserved.id

      Map.put(row, :manufacturer_shipper_sscc_id, linked || reserved_id)
    end)
  end

  defp auto_prepare_batch(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    batch = socket.assigns.batch

    if batch.shipper_preparation_method == "during_packing" do
      socket
    else
      case Operations.prepare_shippers(organization_id, batch.id, "during_packing") do
        {:ok, %{batch: prepared}} ->
          socket
          |> assign(:batch, prepared)
          |> load_page_data()

        {:error, :serialization_not_completed} ->
          put_flash(
            socket,
            :error,
            "Generate product serials before creating shippers for this batch."
          )

        {:error, :preparation_method_locked} ->
          put_flash(
            socket,
            :error,
            "This batch has already started packing. Open the active aggregation instead."
          )

        {:error, _reason} ->
          socket
      end
    end
  end

  defp set_destination(socket, party) do
    {gln, company, address} =
      case party do
        %{gln: gln} -> {gln, party.company || "", party.address || ""}
        _other -> {"", "", ""}
      end

    socket
    |> assign(:to_gln, gln)
    |> assign(:to_company_name, company)
    |> assign(:to_address, address)
  end

  defp resolve_setup_destination(%{assigns: %{address_mode?: true}} = socket, params) do
    case Destination.errors(params) do
      [] -> {:ok, persist_address_destination(socket, params)}
      errors -> {:error, {:address, errors}}
    end
  end

  defp resolve_setup_destination(socket, _params) do
    gln = socket.assigns.to_gln

    if valid_gln?(gln) do
      api_token = Organizations.gs1_api_key(socket.assigns.current_scope.organization_id)

      case GlnField.resolve_party(socket.assigns.current_scope.organization_id, api_token, gln) do
        {:ok, party} ->
          {:ok,
           socket
           |> assign(:to_party, party)
           |> set_destination(party)
           |> persist_destination(party)}

        {:error, _reason} ->
          {:error, :destination_unverified}
      end
    else
      {:error, :destination_required}
    end
  end

  defp persist_destination(socket, party) do
    if socket.assigns.local_batch? and not socket.assigns.completed? do
      {gln, company, address} =
        case party do
          %{gln: gln} -> {gln, party.company || "", party.address || ""}
          _other -> {"", "", ""}
        end

      batch =
        socket.assigns.batch
        |> Ecto.Changeset.change(
          to_gln: gln,
          to_company_name: company,
          to_address: address,
          to_city: nil,
          to_country: nil,
          to_contact_name: nil,
          to_contact_phone: nil
        )
        |> Repo.update!()

      assign(socket, :batch, batch)
    else
      assign(socket, :batch, Map.merge(socket.assigns.batch, destination_attrs(party)))
    end
  end

  defp destination_attrs(%{gln: gln} = party) do
    %{to_gln: gln, to_company_name: party.company || "", to_address: party.address || ""}
  end

  defp destination_attrs(_party), do: %{to_gln: "", to_company_name: "", to_address: ""}

  defp persist_address_destination(socket, params) do
    attrs =
      Destination.address_fields()
      |> Map.new(&{&1, blank_to_nil(Map.get(params, Atom.to_string(&1)))})
      |> Map.put(:to_country, blank_to_nil(params["to_country"]) || "KE")
      |> Map.merge(%{to_gln: nil, to_name: nil})

    batch =
      if socket.assigns.local_batch? do
        socket.assigns.batch |> Ecto.Changeset.change(attrs) |> Repo.update!()
      else
        Map.merge(socket.assigns.batch, attrs)
      end

    socket
    |> assign(:batch, batch)
    |> assign(:to_party, nil)
    |> assign(:to_gln, "")
    |> assign(:to_company_name, attrs.to_company_name)
    |> assign(:to_address, attrs.to_address)
  end

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_value), do: nil

  defp address_params(socket, true), do: address_params_from(socket.assigns.batch, true)
  defp address_params(_socket, false), do: %{}

  defp address_params_from(batch, true) do
    params =
      Map.new(Destination.address_fields(), fn field ->
        {Atom.to_string(field), Map.get(batch, field) || ""}
      end)

    Map.update(params, "to_country", "KE", &if(&1 == "", do: "KE", else: &1))
  end

  defp address_params_from(_batch, false), do: %{}

  defp persist_shipper_quantity(socket, quantity) do
    if socket.assigns.local_batch? do
      socket.assigns.batch
      |> ThamaniDawa.Manufacturing.Batch.changeset(
        Map.put(origin_attrs(socket.assigns), :packs_per_shipper, quantity)
      )
      |> Repo.update()
    else
      batch = socket.assigns.batch

      destination =
        batch
        |> Map.take(Destination.fields())
        |> Map.new(fn {key, value} -> {key, value} end)
        |> Map.merge(origin_attrs(socket.assigns))

      with {:ok, _saved} <-
             Manufacturing.save_listed_batch_setup(
               socket.assigns.current_scope.organization_id,
               socket.assigns.product,
               batch,
               quantity,
               destination
             ) do
        {:ok, Map.put(batch, :packs_per_shipper, quantity)}
      end
    end
  end

  defp validate_shipper_quantity(quantity) when is_integer(quantity) and quantity > 0, do: :ok
  defp validate_shipper_quantity(_quantity), do: :error

  defp shipper_quantity_form(value, address \\ %{}, errors \\ []) do
    address
    |> Map.take(Enum.map(Destination.address_fields(), &Atom.to_string/1))
    |> Map.put("packs_per_shipper", value && to_string(value))
    |> to_form(as: :shipper_quantity, errors: errors, action: if(errors != [], do: :validate))
  end

  defp shipper_contents(shipper) do
    case shipper.packed_serials do
      [_ | _] = packed ->
        packed

      _empty ->
        shipper.organization_id
        |> Manufacturing.shipper_label_serials(shipper)
        |> Enum.map(& &1.serial)
    end
  end

  defp shipper_print_serials(shipper) do
    shipper
    |> shipper_contents()
    |> Enum.map(fn serial ->
      %{
        serial: serial,
        batch: shipper.batch,
        expiry_date: shipper.expiry_date,
        production_date: shipper.production_date
      }
    end)
  end

  defp valid_gln?(gln) when is_binary(gln), do: Regex.match?(~r/^\d{13}$/, gln)
  defp valid_gln?(_), do: false

  defp destination_missing?(assigns) do
    not valid_gln?(Map.get(assigns, :to_gln)) and not Destination.address?(assigns.batch)
  end

  defp gln_issue(%{assigns: assigns}), do: gln_issue(assigns)

  defp gln_issue(assigns) do
    cond do
      not valid_gln?(Map.get(assigns, :from_gln)) ->
        "This batch has no valid ship-from GLN. Add a GLN to the current manufacturing site."

      destination_missing?(assigns) ->
        "This batch has no destination GLN or address. Set it in shipper setup, then try again."

      true ->
        nil
    end
  end

  defp start_bulk_pack(socket, size) do
    %{current_scope: scope, batch: batch} = socket.assigns

    case BulkPack.start(scope, batch, size, shipper_attrs(socket.assigns),
           site_gln: socket.assigns.from_gln
         ) do
      {:ok, run} ->
        {:noreply,
         socket
         |> assign(:bulk_pack_open?, false)
         |> assign(:selected_serials, MapSet.new())
         |> put_flash(
           :info,
           "Packing #{number(run.total_serials)} serials in groups of #{number(size)}. You can leave this page; it keeps going."
         )
         |> load_page_data()}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply, assign(socket, :bulk_pack_error, bulk_pack_start_error(reason))}
    end
  end

  defp bulk_pack_start_error(:bulk_pack_running),
    do: "This batch is already being packed in groups."

  defp bulk_pack_start_error(:nothing_to_pack),
    do: "There are no unpacked serials to pack. Serials in an open shipper are left alone."

  defp bulk_pack_start_error(:batch_completed), do: "This batch is complete."
  defp bulk_pack_start_error(_reason), do: "Packing could not start. Try again."

  defp create_shipper(socket, selected) do
    %{current_scope: scope, product: product, batch: batch} = socket.assigns
    attrs = shipper_attrs(socket.assigns)
    site_gln = socket.assigns.from_gln

    {:noreply,
     socket
     |> assign(:creating_shipper, length(selected))
     |> start_async(:create_shipper, fn ->
       Manufacturing.pack_serials_into_shipper(
         scope,
         scope.organization_id,
         product,
         batch,
         selected,
         attrs,
         site_gln: site_gln
       )
     end)}
  end

  def handle_async(:close_scan_shipper, {:ok, {:ok, %{sscc: sscc}}}, socket) do
    socket =
      socket
      |> assign(:scan_saving?, false)
      |> assign(:scan_box, nil)
      |> load_page_data()
      |> ensure_scan_box()
      |> load_manual_rows()

    shipper = Enum.find(socket.assigns.shippers, &(&1.code == sscc))

    socket =
      socket
      |> assign(:scan_last_shipper, shipper)
      |> scan_feedback(:ok, "Shipper #{sscc} closed", "Printing its label…")
      |> push_event("scan_feedback", %{ok: true})

    socket = if shipper, do: print_scan_label(socket, shipper), else: socket

    {:noreply, socket}
  end

  def handle_async(:close_scan_shipper, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:scan_saving?, false)
     |> reload_scan_box()
     |> scan_feedback(:error, "Shipper not closed", close_error(reason))
     |> push_event("scan_feedback", %{ok: false})}
  end

  def handle_async(:close_scan_shipper, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:scan_saving?, false)
     |> reload_scan_box()
     |> scan_feedback(
       :error,
       "Shipper not closed",
       "Check the Shippers tab before trying again."
     )}
  end

  def handle_async(:create_shipper, {:ok, {:ok, shipper}}, socket) do
    count = socket.assigns.creating_shipper

    {:noreply,
     socket
     |> assign(:creating_shipper, nil)
     |> assign(:selected_serials, MapSet.new())
     |> assign(:new_shipper_id, shipper.id)
     |> put_flash(:info, "Shipper #{shipper.code} created from #{number(count)} serial(s).")
     |> load_page_data()
     |> open_shipper(shipper.id)
     |> assign(:section, "shippers")}
  end

  def handle_async(:create_shipper, {:ok, {:error, :forbidden}}, socket),
    do: socket |> assign(:creating_shipper, nil) |> LiveAuthorization.deny()

  def handle_async(:create_shipper, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:creating_shipper, nil)
     |> put_flash(:error, shipper_error(reason))
     |> load_page_data()}
  end

  def handle_async(:create_shipper, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:creating_shipper, nil)
     |> put_flash(
       :error,
       "The shipper could not be created. Check the shippers list and try again."
     )
     |> load_page_data()}
  end

  defp shipper_attrs(assigns) do
    batch = assigns.batch

    address =
      Map.new(
        [:to_city, :to_country, :to_contact_name, :to_contact_phone],
        &{Atom.to_string(&1), Map.get(batch, &1) || ""}
      )

    Map.merge(address, %{
      "from_gln" => assigns.from_gln || "",
      "from_company_name" => assigns.from_company_name || "",
      "from_address" => assigns.from_address || "",
      "to_gln" => assigns.to_gln || "",
      "to_company_name" => assigns.to_company_name || "",
      "to_address" => assigns.to_address || "",
      "order_number" => Map.get(batch, :order_number) || ""
    })
  end

  defp selected_serials_in_order(%{local_batch?: true, selected_serials: selected} = assigns) do
    Manufacturing.ordered_batch_serials(
      assigns.current_scope.organization_id,
      assigns.batch.id,
      MapSet.to_list(selected)
    )
  end

  defp selected_serials_in_order(assigns),
    do: Enum.filter(assigns.unpacked_serials, &MapSet.member?(assigns.selected_serials, &1))

  defp cap_selected(_selected, nil), do: MapSet.new()
  defp cap_selected(selected, limit), do: selected |> Enum.take(limit) |> MapSet.new()

  # Serials ticked on the batch page arrive as a comma list; load_page_data
  # drops any that are not unpacked any more.
  defp preselected_serials(%{"serials" => serials}) when is_binary(serials) do
    serials
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> MapSet.new()
  end

  defp preselected_serials(_params), do: MapSet.new()

  defp shipper_creation_possible?(assigns) do
    is_nil(gln_issue(assigns)) and is_integer(assigns.packs_per_shipper) and
      assigns.packs_per_shipper > 0
  end

  defp shipper_error(:batch_completed), do: "This batch is complete."

  defp shipper_error(:bulk_pack_running),
    do: "This batch is being packed in groups. Wait for it to finish, or stop it."

  defp shipper_error(:serial_not_available),
    do: "One or more selected serials are no longer available. Refresh and try again."

  defp shipper_error(:serial_claimed),
    do: "One or more selected serials were just scanned into a shipper. Refresh and try again."

  defp shipper_error({:invalid, message}) when is_binary(message), do: message

  defp shipper_error(reason) when reason in [:unauthorized],
    do: "GS1 rejected your API key. Check it in organization settings, then try again."

  defp shipper_error(:unconfigured),
    do: "GS1 isn't set up for your organization. Add your GS1 key in organization settings."

  defp shipper_error(reason) when reason in [:sscc_unavailable, :unavailable],
    do:
      "GS1 couldn't create the shipper label right now. Your serials are still selected; try again."

  defp shipper_error(:reconciliation_required),
    do:
      "We couldn't confirm whether GS1 created the shipper label. Check your GS1 account before trying again."

  defp shipper_error(_reason), do: "We couldn't create the shipper label. Try again in a moment."

  defp status_label("completed"), do: "Packed"
  defp status_label(status), do: humanize_status(status)

  defp label_tone("completed"), do: "success"
  defp label_tone("available"), do: "info"
  defp label_tone("awaiting_verification"), do: "warning"
  defp label_tone("blocked"), do: "danger"
  defp label_tone(_status), do: "info"

  defp humanize_status(status) when is_binary(status),
    do: status |> String.replace("_", " ") |> String.capitalize()

  defp humanize_status(_status), do: "—"

  defp long_date(nil), do: "—"
  defp long_date(date), do: ThamaniDawaWeb.TimeFormat.date(date)

  defp expected_shipper_count(serial_total, packs_per_shipper)
       when is_integer(serial_total) and is_integer(packs_per_shipper) and packs_per_shipper > 0,
       do: div(serial_total + packs_per_shipper - 1, packs_per_shipper)

  defp expected_shipper_count(_serial_total, _packs_per_shipper), do: nil

  defp next_shipper_size(%{packs_per_shipper: packs, unpacked_count: unpacked})
       when is_integer(packs) and packs > 0 and is_integer(unpacked),
       do: min(packs, unpacked)

  defp next_shipper_size(_assigns), do: 0

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/aggregations"}
      crumb="Create shippers"
      crumb_parent="Aggregation"
    >
      <.td_back_link
        id="prepare-shippers-back"
        to={@return_to}
        label={ThamaniDawaWeb.ReturnTo.label(@return_to, "Back")}
      />
      <div class="create-shippers-page">
        <p :if={@completed?} id="prepare-completed-note" class="td-bnr is-warning">
          <.td_icon name="warning-circle" />
          This batch is complete. Existing shippers and labels are view-only.
        </p>
        <.td_page_header
          title="Create shippers"
          subtitle={"#{@product.name} · Batch #{@batch.batch_no} · select serials or scan to create shippers."}
        />

        <div class="flex flex-col gap-3 sm:flex-row sm:items-center">
          <.td_route
            id="prepare-shipment-parties"
            class="min-w-0 flex-1"
            compact={false}
            from_name={@from_company_name}
            from_gln={@from_gln}
            to_name={@to_company_name}
            to_gln={@to_gln}
          />
          <button
            :if={not @completed? and not destination_missing?(assigns)}
            id="change-registry-shipper-setup"
            type="button"
            class="td-btn is-secondary shrink-0 self-start sm:mr-4 sm:self-center"
            phx-click="open_registry_setup"
          >
            <.td_icon name="pencil-simple" class="size-4" /> Edit shipment details
          </button>
        </div>

        <div
          :if={@local_batch? and not @completed? and destination_missing?(assigns)}
          id="gs1-create-sscc-warning"
          class="mx-4 my-5 flex flex-col gap-5 rounded-xl border border-td-danger/25 bg-td-danger/5 p-5 sm:flex-row sm:items-center sm:justify-between"
          role="alert"
        >
          <div class="flex min-w-0 items-start gap-4">
            <span class="flex size-10 shrink-0 items-center justify-center rounded-full bg-td-danger/10 text-td-danger">
              <.td_icon name="warning-circle" class="size-5" />
            </span>
            <div class="space-y-1.5">
              <h2 class="text-sm font-semibold text-td-ink">Add a destination to continue</h2>
              <p class="max-w-2xl text-sm leading-6 text-td-ink-2">
                Choose a destination GLN or enter a delivery address before creating shippers for this batch.
              </p>
            </div>
          </div>
          <button
            id="edit-missing-destination"
            type="button"
            class="td-btn is-secondary w-full shrink-0 sm:w-auto"
            phx-click="open_registry_setup"
          >
            <.td_icon name="pencil-simple" class="size-4" /> Edit destination
          </button>
        </div>

        <div
          :if={
            @local_batch? and not @completed? and not is_nil(gln_issue(assigns)) and
              not destination_missing?(assigns)
          }
          id="gs1-create-sscc-warning"
          class="td-bnr is-danger mx-4 my-5"
        >
          <.td_icon name="warning-circle" class="size-4" />
          <p>{gln_issue(assigns)}</p>
        </div>

        <div
          :if={@local_batch? and not @completed? and is_nil(@packs_per_shipper)}
          id="shipper-quantity-warning"
          class="td-bnr is-warning"
        >
          <.td_icon name="info" class="size-4" />
          <p>Set the units per shipper before selecting serials.</p>
        </div>

        <div :if={@serials_error} id="create-shippers-serials-error" class="td-bnr is-danger">
          <.td_icon name="warning-circle" class="size-4" />
          <p>GS1 serials could not be loaded for this batch. Try opening the batch again.</p>
        </div>

        <section id="prepare-shippers" class="td-card">
          <div id="prepare-batch-details" class="td-kv-grid is-pad is-6">
            <div id="prepare-batch-number" class="td-kv">
              <span class="td-kv-label">Batch</span>
              <span class="td-kv-value is-mono">{@batch.batch_no}</span>
            </div>
            <div id="prepare-batch-gtin" class="td-kv">
              <span class="td-kv-label">GTIN</span>
              <span class="td-kv-value is-mono">{@product.gtin}</span>
            </div>
            <div id="prepare-batch-produced" class="td-kv">
              <span class="td-kv-label">Produced</span>
              <span class="td-kv-value">{long_date(@batch.production_date)}</span>
            </div>
            <div id="prepare-batch-expires" class="td-kv">
              <span class="td-kv-label">Expires</span>
              <span class="td-kv-value">{long_date(@batch.expiry_date)}</span>
            </div>
            <div id="prepare-batch-serials" class="td-kv">
              <span class="td-kv-label">Serials</span>
              <span class="td-kv-value">{number(@serial_total)}</span>
            </div>
            <div id="prepare-shipper-quantity" class="td-kv">
              <span class="td-kv-label">Units per shipper</span>
              <span class="td-kv-value">{number(@packs_per_shipper || "Not set")}</span>
            </div>
            <div id="prepare-batch-packed" class="td-kv">
              <span class="td-kv-label">Packed</span>
              <span class="td-kv-value">
                {number(@packed_serials_count)} of {number(@serial_total)}
              </span>
            </div>
            <div id="prepare-batch-shippers-count" class="td-kv">
              <span class="td-kv-label">Shippers</span>
              <span class="td-kv-value">
                {number(length(@shippers))}
                <span :if={expected_shipper_count(@serial_total, @packs_per_shipper)}>
                  of {number(expected_shipper_count(@serial_total, @packs_per_shipper))}
                </span>
                created
              </span>
              <button
                :if={@shippers != []}
                id="view-created-shippers"
                type="button"
                phx-click="show_section"
                phx-value-section="shippers"
                class="td-link mt-1 text-left text-xs"
              >
                View shippers
              </button>
            </div>
          </div>
        </section>

        <nav id="prepare-sections" class="td-tabs" aria-label="Create shippers">
          <.td_tab
            :if={scan_available?(assigns)}
            id="prepare-tab-scan"
            label="Scan"
            active={@section == "scan"}
            phx-click="show_section"
            phx-value-section="scan"
          />
          <.td_tab
            :if={not @completed?}
            id="prepare-tab-serials"
            label="Unpacked serials"
            count={@unpacked_count}
            active={@section == "serials"}
            phx-click="show_section"
            phx-value-section="serials"
          />
          <.td_tab
            id="prepare-tab-shippers"
            label="Shippers"
            count={length(@shippers)}
            active={@section == "shippers"}
            phx-click="show_section"
            phx-value-section="shippers"
          />
          <.td_tab
            id="prepare-tab-pallets"
            label="Pallets"
            count={length(@pallets)}
            active={@section == "pallets"}
            phx-click="show_section"
            phx-value-section="pallets"
          />
        </nav>

        <div
          :if={@creating_shipper}
          id="creating-shipper-status"
          class="mx-4 my-5 flex items-start gap-4 rounded-xl border border-td-info/25 bg-td-info/5 p-5 shadow-sm"
          role="status"
          aria-live="polite"
          aria-busy="true"
        >
          <span class="flex size-10 shrink-0 items-center justify-center rounded-full bg-td-info/10 text-td-info">
            <.icon name="hero-arrow-path" class="size-5 motion-safe:animate-spin" />
          </span>
          <div class="min-w-0 space-y-1.5">
            <h2 class="text-sm font-semibold text-td-ink">Creating your shipper</h2>
            <p class="max-w-2xl text-sm leading-6 text-td-ink-2">
              Packing {@creating_shipper} serial(s) and requesting an SSCC from GS1. This may take a moment.
            </p>
          </div>
        </div>

        <.bulk_pack_status
          :if={bulk_pack_running?(assigns)}
          run={@bulk_pack_run}
        />

        <div
          :if={
            match?(%BulkPackRun{status: "failed"}, @bulk_pack_run) and @unpacked_count > 0 and
              not @completed?
          }
          id="bulk-pack-failed"
          class="td-bnr is-danger"
          role="alert"
        >
          <.td_icon name="warning-circle" class="size-4" />
          <p class="flex-1">
            <span class="font-medium">
              Packing in groups stopped after {number(@bulk_pack_run.shippers_created)} shippers
            </span>
            <span :if={@bulk_pack_run.last_error}> · {@bulk_pack_run.last_error}</span>
          </p>
          <.td_button
            id="resume-bulk-pack"
            variant="secondary"
            label="Pack the rest"
            phx-click="open_bulk_pack"
          />
        </div>

        <.scan_station :if={@section == "scan" and scan_available?(assigns)} {assigns} />

        <div
          :if={@section == "serials" and not @completed? and @unpacked_count == 0}
          id="prepare-serials-all-packed"
          class="td-empty-card"
        >
          <p class="td-empty-title">Every serial is packed</p>
          <p class="td-note">Open the Shippers tab to print or review the labels.</p>
        </div>

        <section
          :if={@unpacked_count > 0 and not @completed?}
          id="serial-shipper-selection"
          class={["td-card", @section != "serials" && "hidden"]}
        >
          <.td_card_header
            title="Unpacked serials"
            subtitle={
              cond do
                is_nil(@packs_per_shipper) ->
                  "Set units per shipper before selecting serials."

                next_shipper_size(assigns) < @packs_per_shipper ->
                  "Last shipper: holds the remaining #{number(next_shipper_size(assigns))} of #{number(@packs_per_shipper)} units."

                true ->
                  "Pick up to #{number(@packs_per_shipper)} serials, or select the next #{number(@packs_per_shipper)} in batch order."
              end
            }
          >
            <:actions>
              <span aria-live="polite">
                <.td_badge
                  tone="neutral"
                  label={"#{number(MapSet.size(@selected_serials))} of #{number(next_shipper_size(assigns))} selected"}
                />
              </span>
              <.td_button
                id="select-next-unpacked"
                variant="secondary"
                label={
                  cond do
                    is_nil(@packs_per_shipper) ->
                      "Set quantity"

                    next_shipper_size(assigns) < @packs_per_shipper ->
                      "Select remaining #{number(next_shipper_size(assigns))}"

                    true ->
                      "Select next #{number(@packs_per_shipper)}"
                  end
                }
                phx-click="select_next_unpacked"
                disabled={is_nil(@packs_per_shipper)}
              />
              <.td_button
                :if={@local_batch?}
                id="open-bulk-pack"
                variant="secondary"
                glyph="package"
                label="Pack in groups"
                phx-click="open_bulk_pack"
                disabled={bulk_pack_running?(assigns) or not shipper_creation_possible?(assigns)}
              />
              <.td_button
                id="clear-selected-serials"
                variant="secondary"
                label="Clear"
                phx-click="clear_selected_serials"
                disabled={MapSet.size(@selected_serials) == 0}
              />
              <.td_button
                id="create-shipper-from-serials"
                variant="primary"
                phx-click="create_shipper"
                label={if @creating_shipper, do: "Creating…", else: "Create shipper"}
                disabled={
                  not is_nil(@creating_shipper) or MapSet.size(@selected_serials) == 0 or
                    not shipper_creation_possible?(assigns) or bulk_pack_running?(assigns)
                }
              />
            </:actions>
          </.td_card_header>

          <div class="td-list-table">
            <table id="unpacked-serials-table" class="td-rows">
              <thead>
                <tr>
                  <th class="w-12"><span class="sr-only">Select</span></th>
                  <th class="w-16 is-num">#</th>
                  <th class="w-32">DataMatrix</th>
                  <th>Serial</th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={{serial, index} <- Enum.with_index(@paged_serial_rows, @serial_offset + 1)}
                  id={"serial-row-#{dom_key(serial.serial)}"}
                  class={[
                    "td-row-clickable",
                    MapSet.member?(@selected_serials, serial.serial) && "is-selected"
                  ]}
                  title="Preview label"
                  phx-click="preview_serial"
                  phx-value-serial={serial.serial}
                >
                  <td>
                    <span class="td-cb">
                      <input
                        id={"select-serial-#{dom_key(serial.serial)}"}
                        type="checkbox"
                        aria-label={"Select serial #{serial.serial}"}
                        phx-click="toggle_serial"
                        phx-value-serial={serial.serial}
                        checked={MapSet.member?(@selected_serials, serial.serial)}
                        disabled={
                          is_nil(@packs_per_shipper) or
                            (not MapSet.member?(@selected_serials, serial.serial) and
                               MapSet.size(@selected_serials) >= @packs_per_shipper)
                        }
                      />
                    </span>
                  </td>
                  <td class="is-num td-sub">{index}</td>
                  <td>
                    <canvas
                      id={"serial-datamatrix-#{dom_key(serial.serial)}"}
                      phx-hook="DataMatrix"
                      phx-update="ignore"
                      data-gs1-text={serial_gs1_text(@product, serial, @batch)}
                      class="td-serial-dm"
                      role="img"
                      aria-label={"GS1 DataMatrix for serial #{serial.serial}"}
                    ></canvas>
                  </td>
                  <td class="td-mono">
                    <button
                      id={"preview-serial-#{dom_key(serial.serial)}"}
                      type="button"
                      class="td-table-link td-mono"
                      phx-click="preview_serial"
                      phx-value-serial={serial.serial}
                    >
                      {serial.serial}
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <.td_pagination
            id="unpacked-serials-pagination"
            from={@serial_offset + 1}
            to={@serial_offset + length(@paged_serial_rows)}
            total={@unpacked_count}
            current={@serial_page}
            pages={@serial_pages}
            noun="serials"
            event="serial_page"
          />
        </section>

        <section
          id="prepare-shipper-labels"
          class={["td-card td-anchor-target", @section != "shippers" && "hidden"]}
        >
          <.td_card_header
            title="Shipper labels"
            subtitle="Created as each carton is filled. This list refreshes automatically."
          >
            <:actions>
              <.td_button
                :if={@shippers != []}
                id="print-all-shipper-labels"
                type="button"
                glyph="printer"
                label="Print all shipper labels"
                phx-hook="PrintAllLabels"
                data-print-container="#prepare-printable-shipper-labels"
                data-print-title={"#{@product.gtin}-#{@batch.batch_no}-shipper-labels"}
                data-print-target=".printable-sscc-label"
                data-label-size="100mm auto"
                tip="Print a label for every shipper created for this batch."
              />
              <span aria-live="polite">
                <.td_badge tone="neutral" label={"#{number(length(@shippers))} created"} />
              </span>
            </:actions>
          </.td_card_header>
          <div :if={@shippers == []} id="prepare-shippers-empty" class="td-empty-card">
            <p class="td-empty-title">No shipper labels yet</p>
            <p class="td-note">
              Shippers created with this batch's serials appear here as soon as they are packed.
            </p>
          </div>
          <div :if={@shippers != []} class="td-table">
            <table id="prepared-shippers-table">
              <thead>
                <tr>
                  <th>SSCC</th>
                  <th class="is-num">Units</th>
                  <th>Status</th>
                  <th class="td-row-actions"><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody :for={shipper <- @shippers} id={"prepared-shipper-group-#{shipper.id}"}>
                <tr
                  id={"prepared-shipper-#{shipper.id}"}
                  class={shipper.id == @new_shipper_id && "is-new-shipper"}
                >
                  <td class="td-mono">
                    {shipper.code}
                    <span :if={shipper.id == @new_shipper_id} id={"new-shipper-badge-#{shipper.id}"}>
                      <.td_badge tone="success" label="Just created" />
                    </span>
                  </td>
                  <td class="is-num">{number(shipper.count_of_trade_items || 0)}</td>
                  <td>
                    <.td_badge
                      tone={label_tone(shipper.status)}
                      label={status_label(shipper.status)}
                    />
                    <p
                      :if={shipper.status == "blocked" and not is_nil(shipper.blocked_reason)}
                      id={"shipper-blocked-reason-#{shipper.id}"}
                      class="td-note mt-1 text-danger-700"
                    >
                      {shipper.blocked_reason}
                    </p>
                  </td>
                  <td class="td-row-actions whitespace-nowrap">
                    <span
                      id={"shipper-view-wrap-#{shipper.id}"}
                      class={["td-expand-toggle", @open_shipper_id == shipper.id && "is-open"]}
                    >
                      <.td_button
                        id={"contents-shipper-#{shipper.id}"}
                        variant="secondary"
                        aria-controls={"shipper-detail-panel-#{shipper.id}"}
                        aria-expanded={to_string(@open_shipper_id == shipper.id)}
                        phx-click="toggle_shipper"
                        phx-value-id={shipper.id}
                      >
                        <span class="td-expand-view">View</span>
                        <span class="td-expand-hide">Hide</span>
                      </.td_button>
                    </span>
                    <.td_button
                      :if={MapSet.member?(@shippable_ids, shipper.id)}
                      id={"ship-shipper-#{shipper.id}"}
                      variant="primary"
                      glyph="truck"
                      label="Ship"
                      navigate={ship_path(assigns, shipper_id: shipper.id)}
                    />
                    <.td_button
                      id={"print-shipper-#{shipper.id}"}
                      glyph="printer"
                      label="Print shipper label"
                      phx-click="open_label"
                      phx-value-id={shipper.id}
                      tip="Print the 100 × 150 mm shipper label with the GS1 DataMatrix for this SSCC."
                    />
                  </td>
                </tr>
                <tr id={"shipper-detail-#{shipper.id}"} class="td-expand-row">
                  <td colspan="4">
                    <div
                      id={"shipper-detail-panel-#{shipper.id}"}
                      class={["td-expand", @open_shipper_id == shipper.id && "is-open"]}
                    >
                      <div>
                        <div
                          :if={@open_shipper_id == shipper.id}
                          class="grid items-start gap-4 bg-td-wash p-4 min-[1101px]:grid-cols-[minmax(0,1fr)_420px]"
                        >
                          <div class="td-card">
                            <.td_card_header
                              title="Serials in this shipper"
                              subtitle={"#{number(length(@open_serials))} serials · batch #{shipper.batch}"}
                            >
                              <:actions>
                                <.td_button
                                  id={"export-shipper-serials-#{shipper.id}"}
                                  glyph="download-simple"
                                  label="Export XLSX"
                                  href={~p"/manufacturer/sscc/#{shipper.id}/export"}
                                />
                                <.td_button
                                  id={"print-shipper-serials-#{shipper.id}"}
                                  glyph="printer"
                                  label="Print serial labels"
                                  phx-hook="PrintAllLabels"
                                  data-print-title={"Shipper-SSCC-#{shipper.code}-serials"}
                                  data-print-target=".printable-serial-label"
                                  data-label-size="50mm 25mm"
                                  data-print-mode="clone"
                                  disabled={@open_serials == []}
                                />
                              </:actions>
                            </.td_card_header>
                            <div class="td-kv-grid is-pad is-3">
                              <div class="td-kv">
                                <span class="td-kv-label">Product</span>
                                <span class="td-kv-value">{@product.name}</span>
                              </div>
                              <div class="td-kv">
                                <span class="td-kv-label">GTIN</span>
                                <span class="td-kv-value is-mono">{@product.gtin}</span>
                              </div>
                              <div class="td-kv">
                                <span class="td-kv-label">Batch</span>
                                <span class="td-kv-value is-mono">{shipper.batch}</span>
                              </div>
                            </div>
                            <div
                              id={"prepare-shipper-contents-list-#{shipper.id}"}
                              class="flex flex-wrap gap-2 px-4 pb-4"
                            >
                              <span
                                :for={serial <- @open_serials}
                                id={"prepare-shipper-content-#{shipper.id}-#{dom_key(serial.serial)}"}
                                class="td-mono rounded-md border border-td-hairline bg-td-surface px-2 py-1 text-xs"
                              >
                                {serial.serial}
                              </span>
                            </div>
                            <div class="td-print-sheet" aria-hidden="true">
                              <.shipper_serial_label
                                :for={serial <- @open_serials}
                                id={"shipper-serial-label-#{shipper.id}-#{dom_key(serial.serial)}"}
                                class="printable-serial-label"
                                product={@product}
                                serial={serial}
                              />
                            </div>
                          </div>
                          <ThamaniDawaWeb.ManufacturerSsccLive.Label.sheet
                            sscc={shipper}
                            product_name={@product.name}
                            id_prefix="shipper-preview"
                          />
                        </div>
                      </div>
                    </div>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <div
            :if={@shippers != []}
            id="prepare-printable-shipper-labels"
            class="td-print-sheet"
            aria-hidden="true"
          >
            <ThamaniDawaWeb.ManufacturerSsccLive.Label.sheet
              :for={shipper <- @shippers}
              sscc={shipper}
              product_name={@product.name}
              id_prefix="batch-shipper-label"
            />
          </div>
        </section>

        <section
          id="prepare-pallets"
          class={["td-card td-anchor-target", @section != "pallets" && "hidden"]}
        >
          <.td_card_header
            title="Pallets"
            subtitle="Group the completed shippers from this batch onto one pallet."
          >
            <:actions>
              <.td_button
                :if={@pallet_eligible_shippers != []}
                id="aggregate-all-shippers-into-pallet"
                variant="primary"
                glyph="package"
                label={"Aggregate all #{number(length(@pallet_eligible_shippers))} shippers into a pallet"}
                navigate={
                  ~p"/manufacturer/aggregations/pallets/new?#{[sscc: hd(@pallet_eligible_shippers).id, q: @batch.batch_no, tab: "ready", all: "1", return_to: ~p"/manufacturer/aggregations/batches/#{@batch.id}/prepare?#{[return_to: @return_to]}"]}"
                }
              />
            </:actions>
          </.td_card_header>

          <div :if={@pallets == []} id="prepare-pallets-empty" class="td-empty-card">
            <p class="td-empty-title">No pallets for this batch yet</p>
            <p class="td-note">
              Completed loose shippers can be aggregated into a pallet using the button above.
            </p>
          </div>

          <div :if={@pallets != []} class="td-table">
            <table id="prepared-pallets-table">
              <thead>
                <tr>
                  <th>Pallet SSCC</th>
                  <th class="is-num">Shippers</th>
                  <th>Status</th>
                  <th><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={pallet <- @pallets} id={"prepared-pallet-#{pallet.id}"}>
                  <td class="td-mono">{pallet.code}</td>
                  <td class="is-num">
                    {number(Enum.count(@shippers, &(&1.manufacturer_pallet_id == pallet.id)))}
                  </td>
                  <td><.td_badge tone="success" label={humanize_status(pallet.status)} /></td>
                  <td class="td-row-actions">
                    <.td_button
                      :if={pallet.status == "completed"}
                      id={"ship-pallet-#{pallet.id}"}
                      variant="primary"
                      glyph="truck"
                      label="Ship"
                      navigate={ship_path(assigns, pallet_id: pallet.id)}
                    />
                    <.td_button
                      id={"open-prepared-pallet-#{pallet.id}"}
                      variant="secondary"
                      label="Open pallet"
                      navigate={~p"/manufacturer/aggregations/pallets/#{pallet.id}"}
                    />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <.td_modal
          :if={@setup_open? and not @completed?}
          id="registry-shipper-setup-modal"
          show
          title={if(@packs_per_shipper, do: "Edit shipment details", else: "Set up shipper packing")}
          subtitle="Destination (ship-to GLN or address) and how many serials go in each shipper."
          on_cancel={JS.push("close_registry_setup")}
        >
          <:body>
            <div class="space-y-5 p-5">
              <.td_route
                id="registry-setup-route"
                from_name={@from_company_name}
                from_gln={@from_gln}
                to_name={@to_company_name}
                to_gln={@to_gln}
                to_fallback="Choose a destination below"
              />

              <p class="td-note">
                Batch <span class="td-mono">{@batch.batch_no}</span>
                · {number(@unpacked_count)} unpacked serials
              </p>

              <div>
                <.live_component
                  module={GlnField}
                  id={@destination_field_id}
                  name="destination[display]"
                  label="Destination"
                  organization_id={@current_scope.organization_id}
                  api_token={Organizations.gs1_api_key(@current_scope.organization_id)}
                  selected={@to_party}
                  readonly_selected
                  required
                />
              </div>
              <.form
                for={@shipper_quantity_form}
                id="registry-shipper-setup-form"
                phx-submit="configure_registry_setup"
              >
                <.input
                  :if={length(@origin_sites) > 1}
                  type="select"
                  id="registry-setup-from-gln"
                  name="shipper_quantity[from_gln]"
                  value={@from_gln}
                  label="Ship from"
                  options={origin_options(@origin_sites)}
                />
                <.input
                  field={@shipper_quantity_form[:packs_per_shipper]}
                  id="registry-setup-shipper-quantity"
                  type="number"
                  min="1"
                  label="Units per shipper"
                />
                <p :if={@setup_error} id="registry-setup-error" class="mt-2 text-xs text-td-danger">
                  {@setup_error}
                </p>
              </.form>
            </div>
          </:body>
          <:footer>
            <.td_button label="Back to batches" navigate={@return_to} />
            <.td_button
              id="save-registry-shipper-setup"
              type="submit"
              form="registry-shipper-setup-form"
              variant="primary"
              label={if(@packs_per_shipper, do: "Save changes", else: "Save and start packing")}
            />
          </:footer>
        </.td_modal>

        <.td_modal
          :if={@bulk_pack_open? and not @completed?}
          id="bulk-pack-modal"
          show
          title="Pack in groups"
          subtitle="Packs the unpacked serials in serial order into shippers of the size you choose. The last shipper holds the balance."
          on_cancel={JS.push("close_bulk_pack")}
        >
          <:body>
            <div class="space-y-5 p-5">
              <.td_route
                id="bulk-pack-route"
                from_name={@from_company_name}
                from_gln={@from_gln}
                to_name={@to_company_name}
                to_gln={@to_gln}
              />
              <.form
                for={@bulk_pack_form}
                id="bulk-pack-form"
                phx-change="validate_bulk_pack"
                phx-submit="start_bulk_pack"
              >
                <.input
                  field={@bulk_pack_form[:group_size]}
                  id="bulk-pack-group-size"
                  type="number"
                  min="1"
                  label="Serials per shipper"
                />
              </.form>
              <div id="bulk-pack-plan" class="td-kv-grid is-3">
                <div class="td-kv">
                  <span class="td-kv-label">Unpacked serials</span>
                  <span id="bulk-pack-total" class="td-kv-value">{number(@bulk_pack_total)}</span>
                </div>
                <%= case bulk_pack_plan(@bulk_pack_total, @bulk_pack_size) do %>
                  <% {full, balance} -> %>
                    <div class="td-kv">
                      <span class="td-kv-label">Shippers</span>
                      <span id="bulk-pack-shipper-count" class="td-kv-value">
                        {number(full + if(balance > 0, do: 1, else: 0))}
                      </span>
                    </div>
                    <div class="td-kv">
                      <span class="td-kv-label">Split</span>
                      <span id="bulk-pack-split" class="td-kv-value">
                        <span :if={full > 0}>{number(full)} × {number(@bulk_pack_size)}</span>
                        <span :if={full > 0 and balance > 0}> + </span>
                        <span :if={balance > 0}>1 × {number(balance)}</span>
                      </span>
                    </div>
                  <% nil -> %>
                <% end %>
              </div>
              <p class="td-note">
                Each shipper gets its own SSCC from GS1 and appears on the Shippers tab as it is created.
                Packing carries on if you leave this page. Serials in an open scan or mobile shipper are left alone.
              </p>
              <p :if={@bulk_pack_error} id="bulk-pack-error" class="text-xs text-td-danger">
                {@bulk_pack_error}
              </p>
            </div>
          </:body>
          <:footer>
            <.td_button id="cancel-bulk-pack-modal" label="Cancel" phx-click="close_bulk_pack" />
            <.td_button
              id="start-bulk-pack"
              type="submit"
              form="bulk-pack-form"
              variant="primary"
              label="Start packing"
              disabled={is_nil(bulk_pack_plan(@bulk_pack_total, @bulk_pack_size))}
            />
          </:footer>
        </.td_modal>

        <.td_modal
          :if={@preview_serial}
          id="serial-preview-modal"
          show
          title="Serial label"
          subtitle={"Serial #{@preview_serial.serial} · 50 × 25 mm"}
          on_cancel={JS.push("close_preview_serial")}
        >
          <:body>
            <div id="serial-preview" class="td-serial-preview">
              <ThamaniDawaWeb.SerialLabelComponents.serial_label
                id="serial-preview-label"
                product={@product}
                batch={@batch}
                serial={@preview_serial}
              />
            </div>
          </:body>
          <:footer>
            <.td_button id="close-serial-preview" label="Close" phx-click="close_preview_serial" />
          </:footer>
        </.td_modal>

        <ThamaniDawaWeb.ManufacturerSsccLive.Label.modal
          :if={@label_shipper}
          sscc={@label_shipper}
          product_name={@product.name}
          on_cancel={JS.push("close_label")}
        />
      </div>
    </Layouts.manufacturer_shell>
    """
  end

  defp label_error_text(%{error: :qz_unavailable}),
    do: " QZ Tray isn't running on this computer. Start it and retry, or print with the browser."

  defp label_error_text(%{error: {:printer_offline, status}, printer: printer}),
    do:
      " #{printer || "The printer"} reports \"#{status}\". Connect it or load labels, then retry."

  defp label_error_text(_label), do: " Check the printer is on and has labels, then reprint."

  attr :run, BulkPackRun, required: true

  defp bulk_pack_status(assigns) do
    assigns = assign(assigns, :expected, BulkPackRun.expected_shippers(assigns.run))

    ~H"""
    <div
      id="bulk-pack-status"
      class="td-bnr is-info"
      role="status"
      aria-live="polite"
      aria-busy="true"
    >
      <.icon name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
      <div class="flex min-w-0 flex-1 flex-col gap-td-2">
        <p>
          <span class="font-medium">Packing in groups of {number(@run.group_size)}</span>
          ·
          <span id="bulk-pack-progress">{number(@run.shippers_created)} of {number(@expected)} shippers</span>
          ({number(@run.serials_packed)} of {number(@run.total_serials)} serials)
        </p>
        <p :if={@run.last_error} id="bulk-pack-last-error" class="td-note">{@run.last_error}</p>
        <div
          class="h-2 w-full overflow-hidden rounded-full bg-td-hover"
          role="progressbar"
          aria-valuemin="0"
          aria-valuemax={@run.total_serials}
          aria-valuenow={@run.serials_packed}
        >
          <div
            class="h-full rounded-full bg-td-accent transition-all duration-300"
            style={"width: #{if @run.total_serials > 0, do: round(@run.serials_packed / @run.total_serials * 100), else: 0}%"}
          />
        </div>
      </div>
      <.td_button
        id="cancel-bulk-pack"
        variant="secondary"
        label="Stop"
        phx-click="cancel_bulk_pack"
        data-confirm="Stop packing? Shippers already created stay."
      />
    </div>
    """
  end

  attr :label, :map, required: true
  attr :product, :map, required: true

  defp scan_label_modal(assigns) do
    ~H"""
    <.td_modal
      id="scan-label-modal"
      show
      dismissible={false}
      width={820}
      title={"Shipper #{@label.shipper.code} closed"}
      subtitle={"#{@label.shipper.count_of_trade_items} packs"}
    >
      <:body>
        <div class="grid gap-td-4 md:grid-cols-[400px_minmax(0,1fr)]">
          <div class="overflow-x-auto">
            <ThamaniDawaWeb.ManufacturerSsccLive.Label.sheet
              sscc={@label.shipper}
              product_name={@product.name}
              id_prefix="scan-modal-label"
            />
          </div>
          <div class="flex flex-col gap-td-3">
            <div
              :if={@label.status == :printing}
              id="scan-label-printing"
              class="td-bnr is-info"
              role="status"
              aria-live="polite"
            >
              <.icon name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
              <p>Printing the label…</p>
            </div>
            <div
              :if={@label.status == :sent}
              id="scan-label-sent"
              class="td-bnr is-info"
              role="status"
              aria-live="polite"
            >
              <.icon name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
              <p>
                <span class="font-medium">Sent to {@label.printer || "the printer"}</span>
                <span class="block td-note">Waiting for the printer to report the label printed…</span>
              </p>
            </div>
            <div
              :if={@label.status == :completed}
              id="scan-label-printed"
              class="td-bnr is-success"
              role="status"
              aria-live="polite"
            >
              <.td_icon name="check-circle" class="size-4" />
              <p>
                <span class="font-medium">{@label.printer || "The printer"} printed the label</span>
              </p>
            </div>
            <div
              :if={@label.status == :unconfirmed}
              id="scan-label-unconfirmed"
              class="td-bnr is-warning"
              role="status"
              aria-live="polite"
            >
              <.td_icon name="warning-circle" class="size-4" />
              <p>
                <span class="font-medium">
                  {@label.printer || "The printer"} hasn't reported printing this label
                </span>
                <span class="block">
                  If no label came out, check the printer is connected and has labels, then reprint.
                </span>
              </p>
            </div>
            <div
              :if={@label.status == :failed}
              id="scan-label-failed"
              class="td-bnr is-danger"
              role="alert"
            >
              <.td_icon name="warning-circle" class="size-4" />
              <p>
                <span class="font-medium">The label didn't print.</span>
                {label_error_text(@label)}
              </p>
            </div>
            <div
              :if={@label.status in [:sent, :completed, :unconfirmed]}
              id="scan-label-confirm"
              class="flex flex-col gap-td-2 rounded-td-card border border-td-accent px-td-4 py-td-3"
            >
              <span class="font-medium">Stick the label on the shipper, then continue</span>
              <span class="td-note">
                Press Continue scanning or scan the next pack to open the next shipper.
              </span>
            </div>
            <div
              :if={Map.get(@label, :wrong_scan)}
              id="scan-label-wrong"
              class="td-bnr is-danger"
              role="alert"
            >
              <.td_icon name="warning-circle" class="size-4" />
              <p>
                Wait for the label to print, or reprint it, before scanning the next pack.
                <span class="block font-mono text-td-12 opacity-80">Scanned: {@label.wrong_scan}</span>
              </p>
            </div>
          </div>
        </div>
      </:body>
      <:footer>
        <.td_button
          :if={@label.status in [:printing, :failed]}
          id="scan-label-skip"
          label="Skip for now"
          phx-click="skip_scan_label"
        />
        <.td_button
          :if={@label.status == :failed and @label.error == :qz_unavailable}
          id="scan-label-browser-print"
          type="button"
          glyph="printer"
          label="Print with browser"
          phx-hook="LabelPrint"
          data-print-target={"#scan-print-label-content-#{@label.shipper.id}"}
          data-print-title={"Shipper-SSCC-#{@label.shipper.code}"}
          data-label-size="100mm auto"
        />
        <.td_button
          id="scan-label-retry"
          variant={if(@label.status == :failed, do: "primary", else: "secondary")}
          glyph="printer"
          label={if(@label.status == :failed, do: "Retry print", else: "Reprint")}
          phx-click="retry_scan_label"
          disabled={@label.status == :printing}
        />
        <.td_button
          :if={@label.status in [:sent, :completed, :unconfirmed]}
          id="scan-label-continue"
          variant="primary"
          label="Continue scanning"
          phx-click="continue_scan_label"
        />
      </:footer>
    </.td_modal>
    """
  end

  attr :id, :string, required: true
  attr :product, :map, required: true
  attr :serial, :map, required: true
  attr :class, :string, default: nil

  defp scan_station(assigns) do
    assigns =
      assigns
      |> assign(:count, scan_count(assigns))
      |> assign(:target, scan_target(assigns))
      |> assign(:full?, scan_full?(assigns))
      |> assign(
        :rows,
        case assigns.scan_box do
          %{serials: serials} -> Enum.reverse(serials)
          _ -> []
        end
      )

    ~H"""
    <section id="scan-station" class="td-card">
      <div id="scan-print-listener" class="hidden" phx-hook="ScanLabelPrint"></div>
      <.scan_label_modal :if={@scan_label} label={@scan_label} product={@product} />
      <.td_card_header
        title="Scan packs into a shipper"
        subtitle={
          if @scan_box,
            do: "Scan each pack's DataMatrix. The shipper closes into a labelled SSCC.",
            else: "Scanning is paused for this batch."
        }
      >
        <:actions>
          <span aria-live="polite">
            <.td_badge
              tone={if(@full?, do: "success", else: "neutral")}
              label={"#{number(@count)} of #{number(@target)} packed"}
            />
          </span>
          <.td_button
            id="scan-toggle-manual"
            variant="secondary"
            label={if(@scan_manual_open?, do: "Hide manual add", else: "Add without scanning")}
            phx-click="toggle_manual"
            disabled={is_nil(@scan_box)}
          />
          <.td_button
            id="scan-close-shipper"
            variant="primary"
            label={
              cond do
                @scan_saving? -> "Closing…"
                @full? -> "Close shipper"
                true -> "Close now"
              end
            }
            phx-click="close_scan_shipper"
            disabled={@count == 0 or @scan_saving? or @scan_readonly?}
          />
        </:actions>
      </.td_card_header>

      <div class="flex flex-col gap-td-4 p-td-4">
        <div :if={@scan_readonly?} id="scan-readonly" class="td-bnr is-warning">
          <.td_icon name="warning-circle" class="size-4" />
          <p class="flex-1">This shipper is open in another tab. Scans here are paused.</p>
          <.td_button
            id="scan-take-over"
            variant="secondary"
            label="Take over"
            phx-click="take_over_box"
          />
        </div>

        <label class="td-field" for="scan-pack-input">
          <span class="td-field-label">Scanner</span>
          <input
            id="scan-pack-input"
            type="text"
            class="td-field-control font-mono"
            placeholder={
              if(@scan_box, do: "Ready to scan…", else: @scan_box_error || "Opening a shipper…")
            }
            autocomplete="off"
            autofocus
            phx-hook="ScanCapture"
            data-scan-event="scan_pack"
            data-scan-global
            data-scan-guard="#scan-label-modal"
            disabled={is_nil(@scan_box)}
          />
        </label>

        <div
          :if={@scan_feedback}
          id="scan-feedback"
          role="status"
          aria-live="polite"
          class={[
            "td-bnr",
            if(@scan_feedback.tone == :ok, do: "is-success", else: "is-danger")
          ]}
        >
          <.td_icon
            name={if(@scan_feedback.tone == :ok, do: "check-circle", else: "warning-circle")}
            class="size-4"
          />
          <p>
            <span class="font-medium">{@scan_feedback.title}</span>
            <span :if={@scan_feedback.detail}> · {@scan_feedback.detail}</span>
          </p>
        </div>

        <div
          :if={@target > 0}
          id="scan-progress"
          class="h-2 w-full overflow-hidden rounded-full bg-td-hover"
          role="progressbar"
          aria-valuemin="0"
          aria-valuemax={@target}
          aria-valuenow={@count}
        >
          <div
            class={[
              "h-full rounded-full transition-all duration-300",
              if(@full?, do: "bg-td-success", else: "bg-td-accent")
            ]}
            style={"width: #{round(@count / @target * 100)}%"}
          />
        </div>

        <div :if={@full? and not @scan_saving?} id="scan-full-prompt" class="td-bnr is-success">
          <.td_icon name="package" class="size-4" />
          <p class="flex-1">Shipper is full. Close it to create and print its label.</p>
        </div>

        <div :if={@scan_saving?} id="scan-closing" class="td-bnr is-info" aria-busy="true">
          <.icon name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
          <p>Requesting the SSCC from GS1 and packing {number(@count)} serial(s)…</p>
        </div>

        <div
          :if={@scan_last_shipper}
          id="scan-last-shipper"
          class="flex items-center justify-between gap-td-3 rounded-td-card border border-td-border px-td-4 py-td-3"
        >
          <div class="flex flex-col gap-td-1">
            <span class="text-td-12 text-td-ink-3">Last closed shipper</span>
            <span class="font-mono text-td-14">
              {@scan_last_shipper.code} · {number(@scan_last_shipper.count_of_trade_items)} packs
            </span>
          </div>
          <div class="flex items-center gap-td-2">
            <.td_button
              id="scan-reprint-label"
              type="button"
              glyph="printer"
              label="Reprint label"
              phx-hook="LabelPrint"
              data-print-target={scan_label_selector(@scan_last_shipper)}
              data-print-title={"Shipper-SSCC-#{@scan_last_shipper.code}"}
              data-label-size="100mm auto"
            />
            <.td_button
              :if={MapSet.member?(@shippable_ids, @scan_last_shipper.id)}
              id="scan-ship-last"
              glyph="truck"
              label="Ship"
              navigate={ship_path(assigns, shipper_id: @scan_last_shipper.id)}
            />
          </div>
        </div>

        <div
          :if={@scan_last_shipper}
          id="scan-print-sheet"
          class="td-print-sheet"
          aria-hidden="true"
        >
          <ThamaniDawaWeb.ManufacturerSsccLive.Label.sheet
            sscc={@scan_last_shipper}
            product_name={@product.name}
            id_prefix="scan-print-label"
          />
        </div>

        <div :if={@scan_manual_open?} id="scan-manual-panel" class="td-card">
          <.td_card_header
            title="Add without scanning"
            subtitle="For packs whose label won't scan. Manual adds are marked on the shipper."
          />
          <p :if={@scan_manual_rows == []} class="td-note p-td-4">No unpacked serials left.</p>
          <ul id="scan-manual-rows" class="flex flex-col">
            <li
              :for={serial <- @scan_manual_rows}
              id={"scan-manual-#{dom_key(serial)}"}
              class="flex items-center justify-between gap-td-3 border-t border-td-hairline px-td-4 py-td-2"
            >
              <span class="font-mono text-td-14">{serial}</span>
              <.td_button
                id={"scan-manual-add-#{dom_key(serial)}"}
                variant="secondary"
                label="Add"
                phx-click="manual_add"
                phx-value-serial={serial}
                disabled={@full? or @scan_readonly? or @scan_saving?}
              />
            </li>
          </ul>
        </div>

        <p :if={@scan_box && @rows == []} id="scan-empty" class="td-note">
          No packs in this shipper yet.
        </p>

        <ul :if={@rows != []} id="scan-box-serials" class="td-card flex flex-col">
          <li
            :for={row <- @rows}
            id={"scan-row-#{dom_key(row.serial)}"}
            class="flex items-center gap-td-3 border-t border-td-hairline px-td-4 py-td-2 first:border-t-0"
          >
            <span class="flex-1 font-mono text-td-14">{row.serial}</span>
            <.td_badge
              tone={if(row.source == "manual", do: "warning", else: "neutral")}
              label={if(row.source == "manual", do: "Manual", else: "Scanned")}
            />
            <button
              id={"scan-remove-#{dom_key(row.serial)}"}
              type="button"
              class="td-icon-btn"
              aria-label={"Remove #{row.serial}"}
              phx-click="release_scan"
              phx-value-serial={row.serial}
              disabled={@scan_readonly? or @scan_saving?}
            >
              <.td_icon name="x" />
            </button>
          </li>
        </ul>
      </div>
    </section>
    """
  end

  defp shipper_serial_label(assigns) do
    ~H"""
    <div id={@id} class={["td-serial-label", @class]}>
      <canvas
        id={"#{@id}-datamatrix"}
        phx-hook="DataMatrix"
        phx-update="ignore"
        data-gs1-text={serial_gs1_text(@product, @serial)}
        class="td-serial-label-dm"
      ></canvas>
      <div class="td-serial-label-tx">
        <b>{@product.name}</b>
        <.gs1_hri text={serial_gs1_text(@product, @serial)} />
      </div>
    </div>
    """
  end

  defp serial_gs1_text(product, serial),
    do: serial_text(product, serial.batch, serial.production_date, serial.expiry_date, serial)

  defp serial_gs1_text(product, serial, batch),
    do: serial_text(product, batch.batch_no, batch.production_date, batch.expiry_date, serial)

  # An AI with no value makes the encoder reject the whole code, so a missing
  # date is left out.
  defp serial_text(product, batch_no, production_date, expiry_date, serial) do
    [
      {"01", gtin14(product)},
      {"10", batch_no},
      {"11", date_ai(production_date)},
      {"17", date_ai(expiry_date)},
      {"21", serial.serial}
    ]
    |> Enum.reject(fn {_ai, value} -> value in [nil, ""] end)
    |> Enum.map_join(fn {ai, value} -> "(#{ai})#{value}" end)
  end

  defp gtin14(product), do: String.pad_leading(product.gtin, 14, "0")
  defp date_ai(nil), do: ""
  defp date_ai(date), do: Calendar.strftime(date, "%y%m%d")

  defp dom_key(value), do: String.replace(value, ~r/[^A-Za-z0-9_-]/, "_")
end
