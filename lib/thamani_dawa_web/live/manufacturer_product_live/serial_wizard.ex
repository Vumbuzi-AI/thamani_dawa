defmodule ThamaniDawaWeb.ManufacturerProductLive.SerialWizard do
  use ThamaniDawaWeb, :live_component

  alias ThamaniDawa.Customers
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Destination
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.DestinationAddress
  alias ThamaniDawaWeb.GlnField

  @batch_number_max_length 20
  @batch_number_characters ~r/\A[A-Za-z0-9!"%&'()*+,\-.\/:;<=>?_]+\z/
  @idle_batch_check %{number: "", status: :idle, existing: nil, batch_id: nil}

  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:step, fn -> 0 end)
     |> assign_new(:submitting, fn -> false end)
     |> assign_new(:batch_check, fn -> @idle_batch_check end)
     |> assign_new(:next_pending, fn -> false end)
     |> assign_new(:wants_shippers_now, fn -> false end)
     |> assign_new(:destination, fn -> nil end)
     |> assign_new(:customers, fn -> customers_with_gln(assigns.organization_id, assigns.site) end)
     |> assign_new(:stock_serialization_enabled, fn ->
       Organizations.stock_serialization_enabled?(
         Organizations.get_organization!(assigns.organization_id)
       )
     end)
     |> assign_new(:form_params, fn -> default_params(assigns.site) end)
     |> assign_new(:form, fn -> to_form(default_params(assigns.site), as: :serial_generation) end)}
  end

  defp default_params(site) do
    %{
      "batch_no" => "",
      "production_date" => "",
      "expiry_date" => "",
      "primary_quantity" => "",
      "shipper_quantity" => "",
      "create_shippers" => false,
      "from_gln" => site.gln || "",
      "from_company_name" => site.name || "",
      "from_address" => site.address || "",
      "to_gln" => "",
      "to_company_name" => "",
      "to_address" => "",
      "to_city" => "",
      "to_country" => "",
      "to_contact_name" => "",
      "to_contact_phone" => "",
      "to_mode" => "gln",
      "order_number" => "",
      "order_intent" => "order"
    }
  end

  @address_keys ~w(to_company_name to_address to_city to_country to_contact_name to_contact_phone)

  defp address_mode?(params), do: Map.get(params, "to_mode") == "address"

  defp address_destination_errors(params) do
    if address_mode?(params) do
      params
      |> Destination.errors()
      |> Enum.map(fn {field, {message, opts}} ->
        {field, {"#{Destination.field_label(field)} #{message}", opts}}
      end)
    else
      []
    end
  end

  def handle_event("next_step", %{"serial_generation" => params}, socket) do
    raw_params = params
    {socket, params} = accept_params(socket, raw_params)

    socket =
      socket
      |> check_batch_number(params)
      |> refresh_local_batch_check()
      |> assign_form(params, current_errors(socket, params, raw_params))

    if batch_number_errors(socket, params) != [] do
      {:noreply, assign(socket, :step, 0)}
    else
      {:noreply, advance_or_wait(socket)}
    end
  end

  def handle_event("prev_step", _params, socket) do
    {:noreply, assign(socket, :step, max(socket.assigns.step - 1, 0))}
  end

  def handle_event("go_to_step", %{"step" => step}, socket) when step in ["0", "1"] do
    {:noreply, assign(socket, :step, min(String.to_integer(step), socket.assigns.step))}
  end

  def handle_event("toggle_address_destination", _params, socket) do
    params = socket.assigns.form_params

    params =
      if address_mode?(params) do
        params
        |> Map.put("to_mode", "gln")
        |> Map.merge(Map.new(@address_keys, &{&1, ""}))
        |> Map.put("create_shippers", false)
      else
        params
        |> clear_destination()
        |> Map.put("to_mode", "address")
        |> Map.put("to_country", "KE")
      end

    {:noreply,
     socket
     |> assign(:destination, nil)
     |> assign_form(params, [])}
  end

  # Customers are added in another tab, so the list is reloaded on return.
  def handle_event("refresh_customers", _params, socket) do
    %{organization_id: organization_id, site: site} = socket.assigns
    {:noreply, assign(socket, :customers, customers_with_gln(organization_id, site))}
  end

  def handle_event("add_destination_for_shippers", _params, socket) do
    {:noreply, socket |> assign(:wants_shippers_now, true) |> assign(:step, 1)}
  end

  def handle_event("select_shipper_labels", %{"mode" => mode}, socket) do
    if mode == "now" and blank?(selected_destination(socket)) do
      {:noreply, socket}
    else
      params =
        socket.assigns.form_params
        |> Map.put("create_shippers", mode == "now")
        |> ensure_shipper_order_intent()

      {:noreply,
       socket
       |> assign(:wants_shippers_now, mode == "now")
       |> assign_form(params, current_errors(socket, params))}
    end
  end

  def handle_event("validate", %{"serial_generation" => params}, socket) do
    raw_params = params
    {socket, params} = accept_params(socket, raw_params)
    socket = check_batch_number(socket, params)

    {:noreply, assign_form(socket, params, current_errors(socket, params, raw_params))}
  end

  def handle_event("save", %{"serial_generation" => params}, socket) do
    raw_params = params
    {socket, params} = accept_params(socket, raw_params)

    socket = socket |> check_batch_number(params) |> refresh_local_batch_check()

    case resolve_order_destination(params, socket) do
      {:ok, params} ->
        errors = save_errors(params, raw_params, socket)

        cond do
          batch_number_errors(socket, params) != [] ->
            {:noreply, socket |> assign(:step, 0) |> assign_form(params, errors)}

          errors != [] ->
            {:noreply, assign_form(socket, params, errors)}

          true ->
            generate(socket, params)
        end

      {:error, params} ->
        errors =
          [
            {:to_gln, {destination_error(params), []}}
            | validation_errors(params, :labels)
          ]
          |> disallowed_stock_error(raw_params, socket)
          |> destination_error_for_shipper_labels(params)

        {:noreply, assign_form(socket, params, errors)}
    end
  end

  def handle_async(:batch_number_check, {:ok, {number, result}}, socket) do
    {:noreply, finish_batch_check(socket, number, result)}
  end

  def handle_async(:batch_number_check, {:exit, _reason}, socket) do
    {:noreply, finish_batch_check(socket, socket.assigns.batch_check.number, :unavailable)}
  end

  defp finish_batch_check(socket, number, result) do
    check = socket.assigns.batch_check

    if check.status == :checking and check.number == number do
      check =
        case result do
          {:duplicate, existing} -> %{check | status: :duplicate, existing: existing}
          status -> %{check | status: status}
        end

      socket = assign(socket, :batch_check, check)
      params = socket.assigns.form_params
      socket = assign_form(socket, params, current_errors(socket, params))

      if socket.assigns.next_pending do
        socket
        |> assign(:next_pending, false)
        |> assign_form(params, validation_errors(params, :batch))
        |> advance_or_wait()
      else
        socket
      end
    else
      socket
    end
  end

  defp advance_or_wait(socket) do
    cond do
      socket.assigns.form.errors != [] ->
        assign(socket, :next_pending, false)

      socket.assigns.batch_check.status == :checking ->
        assign(socket, :next_pending, true)

      true ->
        socket
        |> assign(:next_pending, false)
        |> assign(:step, min(socket.assigns.step + 1, 2))
    end
  end

  defp check_batch_number(socket, params) do
    number = batch_number(params)

    if number == socket.assigns.batch_check.number do
      socket
    else
      socket
      |> assign(:next_pending, false)
      |> start_batch_check(number)
    end
  end

  defp start_batch_check(socket, number) do
    check = %{@idle_batch_check | number: number}

    cond do
      number == "" or batch_number_format_error(number) ->
        assign(socket, :batch_check, check)

      batch = find_local_batch(socket, number) ->
        assign(socket, :batch_check, local_duplicate(check, batch))

      true ->
        organization_id = socket.assigns.organization_id
        gtin = socket.assigns.product.gtin

        socket
        |> assign(:batch_check, %{check | status: :checking})
        |> start_async(:batch_number_check, fn ->
          {number, Manufacturing.gs1_batch_number_status(organization_id, gtin, number)}
        end)
    end
  end

  defp refresh_local_batch_check(%{assigns: %{batch_check: check}} = socket) do
    case find_local_batch(socket, check.number) do
      nil -> socket
      batch -> assign(socket, :batch_check, local_duplicate(check, batch))
    end
  end

  defp find_local_batch(_socket, ""), do: nil

  defp find_local_batch(socket, number) do
    Manufacturing.find_batch_by_number(
      socket.assigns.organization_id,
      socket.assigns.product.id,
      number
    )
  end

  defp local_duplicate(check, batch),
    do: %{check | status: :duplicate, existing: batch.batch_no, batch_id: batch.id}

  defp batch_number(params), do: String.trim(params["batch_no"] || "")

  defp batch_number_format_error(number) do
    cond do
      String.length(number) > @batch_number_max_length ->
        "Batch number must be #{@batch_number_max_length} characters or fewer"

      not Regex.match?(@batch_number_characters, number) ->
        "Batch number can't contain spaces or unsupported characters"

      true ->
        nil
    end
  end

  defp batch_number_errors(socket, params) do
    number = batch_number(params)
    check = socket.assigns.batch_check

    message =
      cond do
        number == "" ->
          if blank?(params["batch_no"]), do: nil, else: "Batch number is required"

        error = batch_number_format_error(number) ->
          error

        check.status == :duplicate and check.number == number ->
          duplicate_message(number, check.existing)

        true ->
          nil
      end

    if message, do: [{:batch_no, {message, []}}], else: []
  end

  defp duplicate_message(number, number), do: "Batch #{number} already exists for this product"

  defp duplicate_message(_number, existing),
    do:
      "Batch #{existing} already exists for this product. Batch numbers can't differ only by letter case."

  # The submitted GLN only counts when it belongs to one of the saved customers.
  defp accept_params(socket, raw_params) do
    previous = socket.assigns.destination
    destination = chosen_destination(socket, raw_params)
    socket = assign(socket, :destination, destination)
    params = trusted_params(raw_params, socket)

    params =
      if destination == previous do
        params
      else
        params
        |> clear_label_selection_when_destination_removed(destination)
        |> restore_shipper_intent(socket.assigns.wants_shippers_now, destination)
      end

    {socket, params}
  end

  defp chosen_destination(%{assigns: %{destination: %{gln: gln} = current}}, %{"to_gln" => gln}),
    do: current

  defp chosen_destination(socket, %{"to_gln" => gln}) do
    case Enum.find(socket.assigns.customers, &(&1.gln == gln)) do
      nil -> nil
      customer -> %{gln: customer.gln, company: customer.name, address: customer.address}
    end
  end

  defp chosen_destination(socket, _params), do: socket.assigns.destination

  # The site the batch ships from can't also be its customer.
  defp customers_with_gln(organization_id, site) do
    organization_id
    |> Customers.list_customers(site.id)
    |> Enum.reject(&(blank?(&1.gln) or &1.gln == site.gln))
  end

  defp customer_options(customers) do
    Enum.map(customers, fn customer ->
      {customer.name, customer.gln, gln_and_address(customer)}
    end)
  end

  defp gln_and_address(%{gln: gln, address: address}) do
    if blank?(address), do: "GLN #{gln}", else: "GLN #{gln} · #{address}"
  end

  defp customer_hint(%{gln: _gln} = destination, _create_shippers?),
    do: gln_and_address(destination)

  defp customer_hint(nil, true), do: nil
  defp customer_hint(nil, false), do: "Required if you want to print shipper labels now."

  defp trusted_params(params, socket) do
    if address_mode?(params) or address_mode?(socket.assigns.form_params) do
      trusted_address_params(params, socket)
    else
      trusted_gln_params(params, socket)
    end
  end

  defp trusted_address_params(params, socket) do
    address = Map.new(@address_keys, &{&1, String.trim(Map.get(params, &1) || "")})

    params
    |> Map.put("to_mode", "address")
    |> Map.put("to_gln", "")
    |> Map.put("create_shippers", truthy?(params["create_shippers"]))
    |> sync_from_facility(socket.assigns.facilities, socket.assigns.site)
    |> enforce_stock_setting(socket.assigns.stock_serialization_enabled)
    |> ensure_shipper_order_intent()
    |> Map.merge(address)
    |> clear_order_fields_when_stock()
  end

  defp trusted_gln_params(params, socket) do
    params
    |> Map.drop(@address_keys)
    |> Map.put("to_mode", "gln")
    |> Map.put("to_gln", trusted_gln(params, socket))
    |> Map.put("create_shippers", truthy?(params["create_shippers"]))
    |> sync_from_facility(socket.assigns.facilities, socket.assigns.site)
    |> enforce_stock_setting(socket.assigns.stock_serialization_enabled)
    |> ensure_shipper_order_intent()
    |> apply_destination(socket.assigns.destination)
    |> clear_order_fields_when_stock()
  end

  defp truthy?(value) when value in [true, "true", "1", 1], do: true
  defp truthy?(_value), do: false

  defp ensure_shipper_order_intent(params) do
    if create_shippers?(params), do: Map.put(params, "order_intent", "order"), else: params
  end

  defp enforce_stock_setting(params, false), do: Map.put(params, "order_intent", "order")
  defp enforce_stock_setting(params, true), do: params

  defp disallowed_stock_error(errors, %{"order_intent" => "stock"}, %{assigns: assigns}) do
    if assigns.stock_serialization_enabled do
      errors
    else
      [{:order_intent, {"Stock serialization is not enabled for this organization", []}} | errors]
    end
  end

  defp disallowed_stock_error(errors, _params, _socket), do: errors

  defp save_errors(params, raw_params, socket) do
    params
    |> validation_errors(:labels)
    |> disallowed_stock_error(raw_params, socket)
    |> shipper_destination_errors(params, :labels)
    |> Kernel.++(address_destination_errors(params))
  end

  defp create_shippers?(params), do: truthy?(params["create_shippers"])

  defp current_errors(socket, params), do: current_errors(socket, params, params)

  defp current_errors(socket, params, raw_params) do
    stage = validation_stage(socket.assigns.step)

    errors =
      params
      |> validation_errors(stage)
      |> disallowed_stock_error(raw_params, socket)
      |> shipper_destination_errors(params, stage)

    if stage == :batch, do: errors, else: errors ++ address_destination_errors(params)
  end

  defp validation_stage(0), do: :batch
  defp validation_stage(1), do: :order_details
  defp validation_stage(_step), do: :labels

  defp shipper_destination_errors(errors, params, :labels) do
    if create_shippers?(params) and blank?(selected_gln(params)) and not address_mode?(params) do
      [{:to_gln, {shipper_destination_error(), []}} | errors]
    else
      errors
    end
  end

  defp shipper_destination_errors(errors, _params, _stage), do: errors

  defp selected_gln(params), do: params["to_gln"]

  defp selected_destination(socket) do
    case socket.assigns.destination do
      %{gln: gln} when is_binary(gln) -> gln
      _other -> ""
    end
  end

  defp restore_shipper_intent(params, true, %{gln: gln}) when is_binary(gln) and gln != "",
    do: params |> Map.put("create_shippers", true) |> ensure_shipper_order_intent()

  defp restore_shipper_intent(params, _wants, _party), do: params

  defp destination_blank?(%{destination: destination}) when is_map(destination),
    do: blank?(Map.get(destination, :gln))

  defp destination_blank?(_assigns), do: true

  defp trusted_gln(params, socket) do
    case socket.assigns.destination do
      %{gln: gln} when is_binary(gln) -> if params["to_gln"] == gln, do: gln, else: ""
      _other -> ""
    end
  end

  defp blank?(value), do: is_nil(value) or value == ""

  defp destination_error(params) do
    if create_shippers?(params),
      do: shipper_destination_error(),
      else: "This customer's GLN could not be verified with GS1."
  end

  defp destination_error_for_shipper_labels(errors, params) do
    if create_shippers?(params),
      do: Enum.uniq([{:to_gln, {shipper_destination_error(), []}} | errors]),
      else: errors
  end

  defp shipper_destination_error, do: "Choose a customer to create shipper labels."

  defp clear_order_fields_when_stock(%{"order_intent" => "stock"} = params),
    do: clear_order_fields(params)

  defp clear_order_fields_when_stock(params), do: params

  defp resolve_order_destination(%{"order_intent" => "stock"} = params, _socket),
    do: {:ok, clear_order_fields(params)}

  defp resolve_order_destination(params, socket) do
    if params["to_gln"] in [nil, ""] or address_mode?(params) do
      {:ok, params}
    else
      case GlnField.resolve_party(
             socket.assigns.organization_id,
             gs1_api_key(socket),
             params["to_gln"]
           ) do
        {:ok, party} -> {:ok, put_to_party(params, party)}
        {:error, _reason} -> {:error, params}
      end
    end
  end

  defp apply_destination(params, party) do
    if party do
      params
      |> put_to_party(party)
      |> Map.put("to_gln", party.gln)
    else
      clear_destination(params)
    end
  end

  defp put_to_party(params, party) do
    params
    |> Map.put("to_company_name", party.company || "")
    |> Map.put("to_address", party.address || "")
  end

  defp assign_form(socket, params, errors) do
    errors = Keyword.delete(errors, :batch_no) ++ batch_errors(socket, params, errors)

    socket
    |> assign(:form_params, params)
    |> assign(:form, generation_form(params, errors))
  end

  defp generate(socket, params) do
    attrs = %{
      "batch_no" => params["batch_no"],
      "production_date" => params["production_date"],
      "expiry_date" => params["expiry_date"],
      "pack_quantity" => params["primary_quantity"],
      "packs_per_shipper" => params["shipper_quantity"],
      "create_shippers" => create_shippers?(params),
      "from_gln" => params["from_gln"],
      "from_company_name" => params["from_company_name"],
      "from_address" => params["from_address"],
      "to_gln" => params["to_gln"],
      "to_company_name" => params["to_company_name"],
      "to_address" => params["to_address"],
      "to_city" => params["to_city"],
      "to_country" => params["to_country"],
      "to_contact_name" => params["to_contact_name"],
      "to_contact_phone" => params["to_contact_phone"],
      "order_number" => params["order_number"]
    }

    with {:ok, %{batch: batch, operation: operation}} <-
           Operations.prepare_generation(
             socket.assigns.scope,
             socket.assigns.organization_id,
             socket.assigns.product.id,
             attrs
           ),
         {:ok, _job} <- Operations.enqueue_generation(operation) do
      {:noreply,
       socket
       |> assign(:submitting, true)
       |> put_flash(:info, "Generating serials for batch #{batch.batch_no}…")
       |> push_navigate(
         to:
           ~p"/manufacturer/products/#{socket.assigns.product.gtin}/serials?batch=#{batch.batch_no}"
       )}
    else
      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:submitting, false)
         |> handle_start_error(params, reason)}
    end
  end

  defp sync_from_facility(params, facilities, site) do
    facility = Enum.find(facilities, &(&1.gln == site.gln)) || site

    params
    |> Map.put("from_gln", facility.gln || "")
    |> Map.put("from_company_name", facility.name || "")
    |> Map.put("from_address", facility.address || "")
  end

  defp clear_destination(params) do
    if address_mode?(params) do
      params
    else
      params
      |> Map.put("to_gln", "")
      |> Map.put("to_company_name", "")
      |> Map.put("to_address", "")
    end
  end

  defp clear_label_selection_when_destination_removed(params, nil),
    do: Map.put(params, "create_shippers", false)

  defp clear_label_selection_when_destination_removed(params, _party), do: params

  defp clear_order_fields(params) do
    params
    |> Map.put("to_mode", "gln")
    |> Map.merge(Map.new(@address_keys, &{&1, ""}))
    |> clear_destination()
    |> Map.put("order_number", "")
  end

  defp gs1_api_key(socket), do: Organizations.gs1_api_key(socket.assigns.organization_id)

  defp batch_errors(socket, params, errors) do
    case batch_number_errors(socket, params) do
      [] -> Enum.filter(errors, &match?({:batch_no, _}, &1))
      batch_errors -> batch_errors
    end
  end

  defp generation_form(params, errors) do
    to_form(params, as: :serial_generation, errors: errors)
  end

  defp field_errors(field) do
    Enum.map(field.errors, fn
      {message, _opts} -> message
      message -> message
    end)
  end

  defp order_intent(params), do: Map.get(params, "order_intent", "order")

  defp validation_errors(params, stage) do
    base =
      []
      |> required_error(params, :batch_no, "Batch number")
      |> required_error(params, :production_date, "Production date")
      |> required_error(params, :expiry_date, "Expiry date")
      |> required_error(params, :primary_quantity, "Primary quantity")
      |> quantity_error(params, :shipper_quantity, "Packs per shipper")
      |> shipper_not_over_primary_error(params)
      |> date_order_error(params)

    base
    |> order_details_errors(params, stage)
  end

  defp order_details_errors(errors, _params, :batch), do: errors

  defp order_details_errors(errors, _params, :order_details), do: errors

  defp order_details_errors(errors, _params, :labels), do: errors

  defp required_error(errors, params, field, label) do
    if Map.get(params, Atom.to_string(field)) in [nil, ""],
      do: [{field, {"#{label} is required", []}} | errors],
      else: errors
  end

  defp quantity_error(errors, params, field, label, max \\ nil) do
    case Integer.parse(Map.get(params, Atom.to_string(field), "")) do
      {quantity, ""} when quantity > 0 ->
        if is_integer(max) and quantity > max,
          do: [{field, {"#{label} cannot exceed #{max}", []}} | errors],
          else: errors

      _other ->
        [{field, {"#{label} must be a positive integer", []}} | errors]
    end
  end

  defp shipper_not_over_primary_error(errors, params) do
    with {primary, ""} <- Integer.parse(Map.get(params, "primary_quantity", "")),
         {shipper, ""} <- Integer.parse(Map.get(params, "shipper_quantity", "")),
         true <- shipper > primary do
      [{:shipper_quantity, {"cannot exceed the primary quantity", []}} | errors]
    else
      _other -> errors
    end
  end

  defp shipper_summary(params) do
    with {primary, ""} <- Integer.parse(params["primary_quantity"] || ""),
         {shipper, ""} <- Integer.parse(params["shipper_quantity"] || ""),
         true <- shipper > 0 do
      full = div(primary, shipper)
      remainder = rem(primary, shipper)

      cond do
        remainder == 0 ->
          "#{format_count(full)} shippers of #{format_count(shipper)} units"

        full == 0 ->
          "1 shipper of #{format_count(remainder)} units"

        true ->
          "#{format_count(full)} shippers of #{format_count(shipper)} + 1 of #{format_count(remainder)} units"
      end
    else
      _ -> nil
    end
  end

  defp summary_line(params, destination) do
    serials = format_count(Map.get(params, "primary_quantity", "") || "0")

    if create_shippers?(params) do
      "#{serials} serials · #{shipper_summary(params) || "shipper count unavailable"} · to #{destination_name(destination, params)}"
    else
      "#{serials} serials"
    end
  end

  defp destination_name(_destination, %{"to_mode" => "address"} = params),
    do: Destination.label(params) || "the destination"

  defp destination_name(%{company: company}, _params)
       when is_binary(company) and company != "",
       do: company

  defp destination_name(%{gln: gln}, _params) when is_binary(gln) and gln != "", do: gln

  defp destination_name(_destination, params),
    do: Map.get(params, "to_company_name") || Map.get(params, "to_gln") || "the destination"

  defp expected_shippers(params) do
    with {primary, ""} <- Integer.parse(params["primary_quantity"] || ""),
         {shipper, ""} <- Integer.parse(params["shipper_quantity"] || ""),
         true <- shipper > 0 do
      div(primary + shipper - 1, shipper)
    else
      _ -> "—"
    end
  end

  defp format_count(value) when is_integer(value) do
    value
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  defp format_count(value) when is_binary(value) do
    case Integer.parse(value) do
      {quantity, ""} -> format_count(quantity)
      _other -> value
    end
  end

  defp format_count(value), do: value

  defp date_order_error(errors, params) do
    with {:ok, production} <- Date.from_iso8601(Map.get(params, "production_date", "")),
         {:ok, expiry} <- Date.from_iso8601(Map.get(params, "expiry_date", "")),
         false <- Date.after?(expiry, production) do
      [{:expiry_date, {"must be after the production date", []}} | errors]
    else
      _other -> errors
    end
  end

  defp handle_start_error(socket, params, %Ecto.Changeset{} = changeset) do
    socket = refresh_local_batch_check(socket)

    if Keyword.has_key?(changeset.errors, :batch_no) and
         batch_number_errors(socket, params) != [] do
      socket |> assign(:step, 0) |> assign_form(params, [])
    else
      put_flash(socket, :error, start_error(changeset))
    end
  end

  defp handle_start_error(socket, _params, reason),
    do: put_flash(socket, :error, start_error(reason))

  defp start_error(%Ecto.Changeset{}),
    do: "Check the batch details and try again."

  defp start_error(:inactive_product),
    do: "This GTIN is inactive in GS1. Ask GS1 Kenya to reactivate it, then sync and try again."

  defp start_error(:unavailable),
    do: "We couldn't reach GS1. Your batch is saved; try again in a moment."

  defp start_error(_reason),
    do: "We couldn't start generating serials. Try again in a moment."

  defp wizard_subtitle(0), do: "Batch details"
  defp wizard_subtitle(1), do: "Order details"
  defp wizard_subtitle(_step), do: "Labels"

  defp step_state(current_step, step) when current_step < step, do: "upcoming"
  defp step_state(current_step, step) when current_step == step, do: "current"
  defp step_state(_current_step, _step), do: "done"

  def render(assigns) do
    ~H"""
    <div id="manufacturer-serial-wizard" class="td-stack">
      <div id="serial-wizard-product" class="td-kv-grid">
        <.td_key_value label="Selected product" value={@product.name} />
        <.td_key_value label="GTIN" value={@product.gtin} mono />
      </div>

      <p id="serial-wizard-subtitle" class="sr-only">{wizard_subtitle(@step)}</p>

      <div class="td-steps" aria-label="Serial generation progress">
        <.td_step
          id="serial-wizard-step-batch"
          number={1}
          label="Batch details"
          state={step_state(@step, 0)}
          event={if(@step > 0, do: "go_to_step")}
          value="0"
          target={@myself}
        />
        <.td_step
          id="serial-wizard-step-order"
          number={2}
          label="Order details"
          state={step_state(@step, 1)}
          event={if(@step > 1, do: "go_to_step")}
          value="1"
          target={@myself}
        />
        <.td_step
          id="serial-wizard-step-labels"
          number={3}
          label="Labels"
          state={step_state(@step, 2)}
        />
      </div>

      <%= cond do %>
        <% @step == 0 -> %>
          {render_batch_details(assigns)}
        <% @step == 1 -> %>
          {render_order_details(assigns)}
        <% true -> %>
          {render_labels(assigns)}
      <% end %>

      <p :if={@batch_check.status == :unavailable} id="serial-wizard-gs1-unchecked" class="td-note">
        We couldn't check this batch number with GS1. You can still continue.
      </p>
    </div>
    """
  end

  defp render_batch_details(assigns) do
    assigns =
      assign(
        assigns,
        :facility,
        Enum.find(assigns.facilities, &(&1.gln == assigns.site.gln)) || assigns.site
      )

    ~H"""
    <div id="serial-wizard-step-batch-panel">
      <.form
        for={@form}
        id="manufacturer-serial-generation-form"
        phx-change="validate"
        phx-submit="next_step"
        phx-target={@myself}
        class="td-auth-form"
      >
        <input type="hidden" name="serial_generation[to_gln]" value={@form[:to_gln].value} />
        <input type="hidden" name="serial_generation[to_mode]" value={@form[:to_mode].value} />
        <DestinationAddress.address_hidden form={@form} name="serial_generation" />
        <input
          type="hidden"
          name="serial_generation[order_number]"
          value={@form[:order_number].value}
        />
        <input
          type="hidden"
          name="serial_generation[create_shippers]"
          value={if(create_shippers?(@form.params), do: "true", else: "false")}
        />
        <input
          type="hidden"
          name="serial_generation[order_intent]"
          value={order_intent(@form.params)}
        />

        <div
          id="serial-generation-facility-summary"
          class="rounded-lg border border-td-hairline bg-td-wash p-3 text-sm"
        >
          <span class="font-medium text-[var(--color-td-ink)]">Manufacturing facility</span>
          <span class="ml-2 text-[var(--color-td-ink-2)]">
            {@facility.name} · {@facility.gln} · {@facility.address}
          </span>
        </div>

        <.td_input
          field={@form[:batch_no]}
          label="Batch number"
          autocomplete="off"
          phx-debounce="400"
          required
        />
        <div :if={@batch_check.status == :duplicate and @batch_check.batch_id}>
          <.td_button
            id="serial-wizard-existing-batch"
            variant="secondary"
            label="View existing batch"
            navigate={~p"/manufacturer/batches/#{@batch_check.batch_id}"}
          />
        </div>
        <.date_picker field={@form[:production_date]} label="Production date" required />
        <.date_picker field={@form[:expiry_date]} label="Expiry date" required />
        <.td_input
          field={@form[:primary_quantity]}
          type="number"
          min="1"
          label="Batch size (primary packs)"
          required
        />
        <.td_input
          field={@form[:shipper_quantity]}
          type="number"
          min="1"
          label="Packs per shipper"
          required
        />
        <p class="td-note" id="serial-generation-expected-ships">
          Expected shippers: {expected_shippers(@form.params)}.
        </p>

        <div class="td-header-actions">
          <.td_button
            id="serial-wizard-next"
            type="submit"
            variant="primary"
            label={if(@next_pending, do: "Checking batch number…", else: "Next")}
            disabled={@next_pending}
          />
        </div>
      </.form>
    </div>
    """
  end

  defp render_order_details(assigns) do
    ~H"""
    <div
      id="serial-wizard-step-order-panel"
      phx-hook=".RefreshCustomers"
    >
      <script :type={Phoenix.LiveView.ColocatedHook} name=".RefreshCustomers">
        export default {
          mounted() {
            this.onFocus = () => this.pushEventTo(this.el, "refresh_customers", {})
            window.addEventListener("focus", this.onFocus)
          },
          destroyed() {
            window.removeEventListener("focus", this.onFocus)
          }
        }
      </script>
      <.form
        for={@form}
        id="manufacturer-serial-generation-form"
        phx-change="validate"
        phx-submit="next_step"
        phx-target={@myself}
        class="td-auth-form"
      >
        <input type="hidden" name="serial_generation[batch_no]" value={@form[:batch_no].value} />
        <input
          type="hidden"
          name="serial_generation[production_date]"
          value={@form[:production_date].value}
        />
        <input
          type="hidden"
          name="serial_generation[expiry_date]"
          value={@form[:expiry_date].value}
        />
        <input
          type="hidden"
          name="serial_generation[primary_quantity]"
          value={@form[:primary_quantity].value}
        />
        <input
          type="hidden"
          name="serial_generation[shipper_quantity]"
          value={@form[:shipper_quantity].value}
        />
        <input
          type="hidden"
          name="serial_generation[create_shippers]"
          value={if(create_shippers?(@form.params), do: "true", else: "false")}
        />
        <input
          type="hidden"
          name="serial_generation[order_intent]"
          value={order_intent(@form.params)}
        />

        <div id="serial-generation-order-details" class="td-stack">
          <.td_input
            field={@form[:order_number]}
            id="serial-generation-order-number"
            label="Order number"
            optional
            placeholder="e.g. PO-2026-0142"
            autocomplete="off"
          />

          <input type="hidden" name="serial_generation[to_mode]" value={@form[:to_mode].value} />
          <div :if={@form[:to_mode].value != "address"} id="serial-generation-destination">
            <.td_select
              :if={@customers != []}
              id="serial-generation-customer"
              name="serial_generation[to_gln]"
              label="Customer"
              prompt="Choose a customer"
              value={@form[:to_gln].value}
              options={customer_options(@customers)}
              optional={not create_shippers?(@form.params)}
              hint={customer_hint(@destination, create_shippers?(@form.params))}
            />
            <div :if={@customers == []} id="serial-generation-no-customers" class="td-field">
              <input type="hidden" name="serial_generation[to_gln]" value="" />
              <span class="td-field-label">Customer</span>
              <span class="td-field-hint">You have no customers with a GLN yet.</span>
            </div>
            <.link
              id="serial-generation-add-customer"
              href={~p"/manufacturer/customers/new"}
              target="_blank"
              class="td-link mt-2 inline-block text-sm"
            >
              Add a customer
            </.link>
            <span
              :for={error <- field_errors(@form[:to_gln])}
              id="serial-generation-to-gln-error"
              class="td-field-error"
            >
              {error}
            </span>
          </div>
        </div>

        <div class="td-header-actions">
          <.td_button
            id="serial-wizard-prev-order"
            type="button"
            variant="secondary"
            label="Back"
            phx-click="prev_step"
            phx-target={@myself}
          />
          <.td_button
            id="serial-wizard-next-order"
            type="submit"
            variant="primary"
            label="Next"
          />
        </div>
      </.form>
    </div>
    """
  end

  defp render_labels(assigns) do
    assigns =
      assign(
        assigns,
        :destination_missing?,
        destination_blank?(assigns)
      )

    ~H"""
    <div id="serial-wizard-step-labels-panel">
      <.form
        for={@form}
        id="manufacturer-serial-generation-form"
        phx-change="validate"
        phx-submit="save"
        phx-target={@myself}
        class="td-auth-form"
      >
        <input type="hidden" name="serial_generation[batch_no]" value={@form[:batch_no].value} />
        <input
          type="hidden"
          name="serial_generation[production_date]"
          value={@form[:production_date].value}
        />
        <input
          type="hidden"
          name="serial_generation[expiry_date]"
          value={@form[:expiry_date].value}
        />
        <input
          type="hidden"
          name="serial_generation[primary_quantity]"
          value={@form[:primary_quantity].value}
        />
        <input
          type="hidden"
          name="serial_generation[shipper_quantity]"
          value={@form[:shipper_quantity].value}
        />
        <input type="hidden" name="serial_generation[to_gln]" value={@form[:to_gln].value} />
        <input type="hidden" name="serial_generation[to_mode]" value={@form[:to_mode].value} />
        <DestinationAddress.address_hidden form={@form} name="serial_generation" />
        <input
          type="hidden"
          name="serial_generation[order_number]"
          value={@form[:order_number].value}
        />
        <input
          type="hidden"
          name="serial_generation[create_shippers]"
          value={if(create_shippers?(@form.params), do: "true", else: "false")}
        />
        <input
          type="hidden"
          name="serial_generation[order_intent]"
          value={order_intent(@form.params)}
        />

        <span
          :for={error <- field_errors(@form[:to_gln])}
          id="serial-generation-to-gln-error"
          class="td-field-error"
        >
          {error}
        </span>

        <fieldset id="serial-generation-label-options" class="td-oc-set">
          <legend class="thamani-label">Shipper labels</legend>
          <div class="grid gap-3 md:grid-cols-2">
            <.td_option_card
              id="serial-generation-shipper-later"
              title="Print shipper labels later"
              body="Pack and scan each shipper first. Its label prints when the shipper is full."
              selected={not create_shippers?(@form.params)}
              phx-click="select_shipper_labels"
              phx-value-mode="later"
              phx-target={@myself}
            />
            <.td_option_card
              :if={not @destination_missing?}
              id="serial-generation-shipper-now"
              title="Print shipper labels now"
              body="Print each shipper's label with its product labels, then pack to match."
              selected={create_shippers?(@form.params)}
              phx-click="select_shipper_labels"
              phx-value-mode="now"
              phx-target={@myself}
            />
            <div
              :if={@destination_missing?}
              id="serial-generation-shipper-now-locked"
              class="td-option is-locked"
              aria-disabled="true"
            >
              <span class="td-option-title">Print shipper labels now</span>
              <span class="td-note">
                Needs a customer. GS1 requires their GLN to create shipper labels.
              </span>
              <button
                type="button"
                id="serial-generation-add-destination"
                class="td-link text-sm"
                phx-click="add_destination_for_shippers"
                phx-target={@myself}
              >
                Choose customer
              </button>
            </div>
          </div>
          <span
            :for={error <- field_errors(@form[:shipper_quantity])}
            id="serial-generation-divisibility-error"
            class="td-field-error"
          >
            {error}
          </span>
        </fieldset>

        <p
          id="serial-generation-summary"
          class="rounded-lg border border-td-hairline bg-td-wash p-4 text-sm text-[var(--color-td-ink-2)]"
        >
          {summary_line(@form.params, @destination)}
        </p>

        <div
          id="serial-generation-starting"
          class="hidden items-start gap-3 rounded-lg border border-td-hairline bg-td-accent-tint p-3 phx-submit-loading:flex"
          role="status"
          aria-live="polite"
        >
          <.icon
            name="hero-arrow-path"
            class="mt-0.5 size-4 shrink-0 text-thamani-forest motion-safe:animate-spin"
          />
          <div class="min-w-0">
            <p class="text-sm font-medium text-thamani-forest">Starting serial generation…</p>
            <p class="mt-1 text-xs leading-5 text-thamani-pewter">
              You can keep working after this starts. We’ll generate the batch in the background.
            </p>
          </div>
        </div>

        <div class="td-header-actions">
          <.td_button
            id="serial-wizard-prev-labels"
            type="button"
            variant="secondary"
            label="Back"
            phx-click="prev_step"
            phx-target={@myself}
          />
          <.td_button
            id="serial-wizard-submit"
            type="submit"
            variant="primary"
            label="Generate serials"
            phx-disable-with="Starting generation…"
          />
        </div>
      </.form>
    </div>
    """
  end
end
