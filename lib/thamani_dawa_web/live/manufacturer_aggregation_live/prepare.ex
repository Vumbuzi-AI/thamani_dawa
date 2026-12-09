defmodule ThamaniDawaWeb.ManufacturerAggregationLive.Prepare do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Destination
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Repo
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.DestinationAddress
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

  def handle_event("show_section", %{"section" => section}, socket)
      when section in ["serials", "shippers"],
      do: {:noreply, assign(socket, :section, section)}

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
         {:ok, socket} <- resolve_setup_destination(socket, setup_params),
         {quantity, ""} <- Integer.parse(value),
         :ok <-
           validate_shipper_quantity(
             quantity,
             socket.assigns.batch,
             socket.assigns.local_batch?
           ),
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
           "Enter a positive quantity no greater than the serials in this batch."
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
    site = current_site(socket)
    organization = Organizations.get_organization!(organization_id)
    party = batch_fields(batch, site, organization)

    socket
    |> assign(:page_title, "Create shippers")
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
    |> load_page_data(organization_id)
  end

  defp current_site(socket) do
    scope = socket.assigns.current_scope

    case scope.current_site_id do
      nil -> nil
      site_id -> Sites.get_site!(scope.organization_id, site_id)
    end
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
        if(counts.unpacked > 0 and not socket.assigns.completed?, do: "serials", else: "shippers")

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
    |> assign(:label_shipper, label_shipper)
    |> assign(:section, section)
    |> assign_serial_page(socket.assigns[:serial_page] || 1)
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
    |> assign(:label_shipper, label_shipper)
    |> assign(:section, section)
    |> assign_serial_page(socket.assigns[:serial_page] || 1)
  end

  defp shipper_sort_key(shipper),
    do: {Map.get(shipper, :inserted_at) |> sort_time(), Map.get(shipper, :id) || 0}

  defp sort_time(%DateTime{} = at), do: DateTime.to_unix(at)
  defp sort_time(%NaiveDateTime{} = at), do: at |> DateTime.from_naive!("Etc/UTC") |> sort_time()
  defp sort_time(_other), do: 0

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
    socket.assigns
    |> Map.get(:reserved_serials, MapSet.new())
    |> MapSet.to_list()
  end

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
      |> ThamaniDawa.Manufacturing.Batch.changeset(%{packs_per_shipper: quantity})
      |> Repo.update()
    else
      batch = socket.assigns.batch

      destination =
        batch
        |> Map.take(Destination.fields())
        |> Map.new(fn {key, value} -> {key, value} end)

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

  defp validate_shipper_quantity(quantity, batch, _local_batch?)
       when is_integer(quantity) and quantity > 0 do
    total = Map.get(batch, :pack_quantity) || Map.get(batch, :serial_count)

    cond do
      is_integer(total) and quantity > total -> :error
      true -> :ok
    end
  end

  defp validate_shipper_quantity(_quantity, _batch, _local_batch?), do: :error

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

  def handle_async(:create_shipper, {:ok, {:ok, shipper}}, socket) do
    count = socket.assigns.creating_shipper

    {:noreply,
     socket
     |> assign(:creating_shipper, nil)
     |> assign(:selected_serials, MapSet.new())
     |> assign(:new_shipper_id, shipper.id)
     |> put_flash(:info, "Shipper #{shipper.code} created from #{count} serial(s).")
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

  defp shipper_error(:serial_not_available),
    do: "One or more selected serials are no longer available. Refresh and try again."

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

        <.td_route
          id="prepare-shipment-parties"
          compact={false}
          from_name={@from_company_name}
          from_gln={@from_gln}
          to_name={@to_company_name}
          to_gln={@to_gln}
        />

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
              <span class="td-kv-value">{@serial_total}</span>
            </div>
            <div id="prepare-shipper-quantity" class="td-kv">
              <span class="td-kv-label">Units per shipper</span>
              <span class="td-kv-value">{@packs_per_shipper || "Not set"}</span>
              <button
                :if={not @completed?}
                id="change-registry-shipper-setup"
                type="button"
                class="td-link mt-1 text-left text-xs"
                phx-click="open_registry_setup"
              >
                Change setup
              </button>
            </div>
            <div id="prepare-batch-packed" class="td-kv">
              <span class="td-kv-label">Packed</span>
              <span class="td-kv-value">
                {@packed_serials_count} of {@serial_total}
              </span>
            </div>
            <div id="prepare-batch-shippers-count" class="td-kv">
              <span class="td-kv-label">Shippers</span>
              <span class="td-kv-value">
                {length(@shippers)}
                <span :if={expected_shipper_count(@serial_total, @packs_per_shipper)}>
                  of {expected_shipper_count(@serial_total, @packs_per_shipper)}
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
                  "Last shipper: holds the remaining #{next_shipper_size(assigns)} of #{@packs_per_shipper} units."

                true ->
                  "Pick up to #{@packs_per_shipper} serials, or select the next #{@packs_per_shipper} in batch order."
              end
            }
          >
            <:actions>
              <span aria-live="polite">
                <.td_badge
                  tone="neutral"
                  label={"#{MapSet.size(@selected_serials)} of #{next_shipper_size(assigns)} selected"}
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
                      "Select remaining #{next_shipper_size(assigns)}"

                    true ->
                      "Select next #{@packs_per_shipper}"
                  end
                }
                phx-click="select_next_unpacked"
                disabled={is_nil(@packs_per_shipper)}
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
                    not shipper_creation_possible?(assigns)
                }
              />
            </:actions>
          </.td_card_header>

          <div class="td-table">
            <table id="unpacked-serials-table">
              <thead>
                <tr>
                  <th class="w-12">Pack</th>
                  <th class="w-16">#</th>
                  <th class="w-24">DataMatrix</th>
                  <th>Serial</th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={{serial, index} <- Enum.with_index(@paged_serial_rows, @serial_offset + 1)}
                  id={"serial-row-#{dom_key(serial.serial)}"}
                  class="td-row-clickable"
                  title="Preview label"
                  phx-click="preview_serial"
                  phx-value-serial={serial.serial}
                >
                  <td>
                    <input
                      id={"select-serial-#{dom_key(serial.serial)}"}
                      type="radio"
                      name={"serial-#{dom_key(serial.serial)}"}
                      class="radio radio-sm cursor-pointer"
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
                  </td>
                  <td class="td-mono text-xs">{index}</td>
                  <td>
                    <div class="flex items-center gap-4">
                      <div class="flex size-16 shrink-0 items-center justify-center rounded-lg border border-td-hairline bg-white p-1.5 shadow-sm">
                        <canvas
                          id={"serial-datamatrix-#{dom_key(serial.serial)}"}
                          phx-hook="DataMatrix"
                          phx-update="ignore"
                          data-gs1-text={serial_gs1_text(@product, serial, @batch)}
                          class="block size-full"
                          role="img"
                          aria-label={"GS1 DataMatrix for serial #{serial.serial}"}
                        ></canvas>
                      </div>
                      <.gs1_hri
                        text={serial_gs1_text(@product, serial, @batch)}
                        class="is-compact"
                      />
                    </div>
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
                data-print-target=".printable-sscc-label"
                data-label-size="100mm auto"
                tip="Print a label for every shipper created for this batch."
              />
              <span aria-live="polite">
                <.td_badge tone="neutral" label={"#{length(@shippers)} created"} />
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
                  <th class="w-24">DataMatrix</th>
                  <th class="td-num">Units</th>
                  <th>Status</th>
                  <th class="td-num"><span class="sr-only">Actions</span></th>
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
                  <td>
                    <div class="flex size-16 items-center justify-center rounded-lg border border-td-hairline bg-white p-1.5 shadow-sm">
                      <canvas
                        id={"shipper-datamatrix-#{shipper.id}"}
                        phx-hook="DataMatrix"
                        phx-update="ignore"
                        data-barcode={
                          ThamaniDawaWeb.ManufacturerSsccLive.Label.barcode_payload(shipper)
                        }
                        class="block size-full"
                        role="img"
                        aria-label={"GS1 DataMatrix for shipper SSCC #{shipper.code}"}
                      ></canvas>
                    </div>
                  </td>
                  <td class="td-num">{shipper.count_of_trade_items || 0}</td>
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
                              subtitle={"#{length(@open_serials)} serials · batch #{shipper.batch}"}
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

        <.td_modal
          :if={@setup_open? and not @completed?}
          id="registry-shipper-setup-modal"
          show
          title="Set up shipper packing"
          subtitle="Choose where these shippers are going and how many serials each shipper contains."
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
                · {@unpacked_count} unpacked serials
              </p>

              <div :if={not @address_mode?}>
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
              <DestinationAddress.address_toggle
                :if={@local_batch?}
                id="prepare-address-toggle"
                address_mode={@address_mode?}
              />

              <.form
                for={@shipper_quantity_form}
                id="registry-shipper-setup-form"
                phx-submit="configure_registry_setup"
              >
                <DestinationAddress.address_fields
                  :if={@address_mode?}
                  id="prepare-destination-address"
                  form={@shipper_quantity_form}
                />
                <.input
                  field={@shipper_quantity_form[:packs_per_shipper]}
                  id="registry-setup-shipper-quantity"
                  type="number"
                  min="1"
                  max={@serial_total}
                  label="Units per shipper"
                />
                <p class="td-note mt-1">Maximum {@serial_total} serials per shipper.</p>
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
              label="Save and start packing"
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

  attr :id, :string, required: true
  attr :product, :map, required: true
  attr :serial, :map, required: true
  attr :class, :string, default: nil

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

  defp serial_gs1_text(product, serial) do
    "(01)#{gtin14(product)}(10)#{serial.batch}(11)#{date_ai(serial.production_date)}(17)#{date_ai(serial.expiry_date)}(21)#{serial.serial}"
  end

  defp serial_gs1_text(product, serial, batch) do
    "(01)#{gtin14(product)}(10)#{batch.batch_no}(11)#{date_ai(batch.production_date)}(17)#{date_ai(batch.expiry_date)}(21)#{serial.serial}"
  end

  defp gtin14(product), do: String.pad_leading(product.gtin, 14, "0")
  defp date_ai(nil), do: ""
  defp date_ai(date), do: Calendar.strftime(date, "%y%m%d")

  defp dom_key(value), do: String.replace(value, ~r/[^A-Za-z0-9_-]/, "_")
end
