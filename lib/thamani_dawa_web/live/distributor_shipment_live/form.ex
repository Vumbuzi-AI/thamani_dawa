defmodule ThamaniDawaWeb.DistributorShipmentLive.Form do
  @moduledoc """
  Creates or edits a draft shipment: order number, origin GLN (the current
  site when one is selected, otherwise one of the organization's own sites)
  and destination GLN (resolved live — another of this organization's sites,
  another organization's site on this platform, or any GS1-registered
  company). Editing is blocked once the shipment has left draft.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.{GlnLookup, Shipment}
  alias ThamaniDawaWeb.GlnField
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.SiteScoping

  @address_fields %{
    company: :destination_company,
    address: :destination_address,
    city: :destination_city,
    country: :destination_country,
    contact_name: :destination_contact_name,
    contact_phone: :destination_contact_phone
  }

  def mount(params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    origins = GlnLookup.search_origin(organization_id, "", 500)
    origin_gln = default_origin_gln(origins, socket.assigns.current_scope)

    socket =
      socket
      |> assign(:origins, origins)
      |> assign(:customers, customers_with_gln(socket.assigns.current_scope))
      |> assign(:origin_locked?, origin_gln != nil)
      |> assign(:referenceable_shipments, Distributor.list_approved_shipments(organization_id))
      |> assign(:gs1_api_key, ThamaniDawa.Organizations.gs1_api_key(organization_id))
      |> assign(:address_field_map, @address_fields)

    case socket.assigns.live_action do
      :new ->
        shipment = %Shipment{origin_gln: origin_gln}

        {:ok,
         socket
         |> assign(:destination_check, :idle)
         |> assign(:address_mode?, false)
         |> assign_form(shipment, "New shipment")}

      :edit ->
        case Distributor.fetch_editable_shipment(organization_id, params["id"]) do
          {:ok, shipment} ->
            destination_check = destination_check(shipment)

            {:ok,
             socket
             |> assign(:destination_check, destination_check)
             |> assign(:address_mode?, Shipment.address_destination?(shipment))
             |> assign_form(shipment, "Edit #{shipment.order_number}")}

          {:error, :not_editable} ->
            {:ok,
             socket
             |> put_flash(:error, "Only draft shipments can be edited.")
             |> push_navigate(to: ~p"/distributor/shipments/#{params["id"]}")}

          {:error, :not_found} ->
            {:ok,
             socket
             |> put_flash(:error, "Shipment not found.")
             |> push_navigate(to: ~p"/distributor/shipments")}
        end
    end
  end

  defp destination_check(shipment) do
    if shipment.destination_gln,
      do: {:matched, shipment.destination_company, shipment.destination_address},
      else: :idle
  end

  defp assign_form(socket, shipment, title) do
    shipment = %{shipment | split_mode: initial_split(shipment)}

    socket
    |> assign(:shipment, shipment)
    |> assign(:page_title, title)
    |> assign(:has_saved_split?, Enum.any?(shipment.pick_list, & &1.shipper_number))
    |> assign(:manual_batches, MapSet.new())
    |> assign(
      :form,
      to_form(Distributor.change_shipment(shipment), as: :shipment)
    )
    |> assign_pick_stock()
    |> assign_pick_plan()
  end

  defp rebuild_form(socket, params) do
    changeset =
      socket.assigns.shipment
      |> Distributor.change_shipment(put_locked_origin(socket, params))
      |> Map.put(:action, :validate)

    socket
    |> assign(:form, to_form(changeset, as: :shipment))
    |> assign_pick_plan()
  end

  defp initial_split(shipment) do
    if Enum.any?(shipment.pick_list, & &1.shipper_number), do: "keep", else: "none"
  end

  defp assign_pick_plan(socket) do
    changeset = socket.assigns.form.source
    lines = Ecto.Changeset.get_field(changeset, :pick_list) || []

    plan =
      Distributor.plan_pick_list(
        socket.assigns.pick_stock,
        lines,
        Ecto.Changeset.get_field(changeset, :split_mode),
        Ecto.Changeset.get_field(changeset, :split_value)
      )

    assign(socket, :pick_plan, plan)
  end

  defp manual_batch?(manual, line),
    do: MapSet.member?(manual, line.index) or line[:batch].value not in [nil, ""]

  defp split_modes(has_saved_split?) do
    [
      has_saved_split? &&
        {"keep", "Keep current split", "As saved last time.", "hero-bookmark"},
      {"none", "Packer decides", "No plan. Only totals are checked.", "hero-hand-raised"},
      {"per_shipper", "Units per shipper", "Fill each shipper up to a size.", "hero-cube"},
      {"shippers", "Number of shippers", "Spread evenly across N shippers.", "hero-squares-2x2"}
    ]
    |> Enum.filter(& &1)
  end

  defp plan_product_count(plan),
    do:
      plan.lines
      |> Enum.filter(&(&1.allocation != []))
      |> Enum.map(& &1.product_name)
      |> Enum.uniq()
      |> length()

  defp split_summary([only]), do: "1 shipper of #{number(only.units)} units"

  defp split_summary(shippers) do
    last = List.last(shippers)
    first = hd(shippers)
    count = length(shippers)

    if last.units == first.units,
      do: "#{number(count)} shippers of #{number(first.units)} units",
      else: "#{number(count)} shippers, last one has #{number(last.units)} units"
  end

  defp expiry_label(nil), do: "no expiry"
  defp expiry_label(date), do: "exp " <> Calendar.strftime(date, "%d %b %Y")

  # Stock at the chosen origin, reloaded only when the origin changes.
  defp assign_pick_stock(socket) do
    origin = socket.assigns.form[:origin_gln].value

    if Map.get(socket.assigns, :pick_stock_origin) == origin and
         Map.has_key?(socket.assigns, :pick_stock) do
      socket
    else
      stock =
        if is_binary(origin) and origin != "",
          do:
            Distributor.pick_stock(
              socket.assigns.current_scope.organization_id,
              origin,
              socket.assigns.shipment.id
            ),
          else: []

      assign(socket, pick_stock: stock, pick_stock_origin: origin)
    end
  end

  defp product_options(stock, current_gtin) do
    today = Date.utc_today()

    options =
      stock
      |> Enum.group_by(&{&1.gtin, &1.product_name})
      |> Enum.map(fn {{gtin, name}, rows} ->
        in_date =
          rows
          |> Enum.reject(&(&1.expiry_date && Date.compare(&1.expiry_date, today) == :lt))
          |> Enum.map(& &1.packs)
          |> Enum.sum()

        {"#{name} · #{gtin} (#{in_date} available)", gtin}
      end)
      |> Enum.sort()

    if current_gtin in [nil, ""] or Enum.any?(options, &(elem(&1, 1) == current_gtin)),
      do: options,
      else: [{"#{current_gtin} (no stock at this site)", current_gtin} | options]
  end

  defp batch_options(stock, gtin, current_batch) do
    today = Date.utc_today()

    options =
      stock
      |> Enum.filter(&(&1.gtin == gtin))
      |> Enum.reject(&(&1.expiry_date && Date.compare(&1.expiry_date, today) == :lt))
      |> Enum.sort_by(&{Date.to_iso8601(&1.expiry_date || ~D[9999-12-31]), &1.batch_no})
      |> Enum.map(fn row ->
        expiry =
          if row.expiry_date,
            do: "exp " <> Calendar.strftime(row.expiry_date, "%d %b %Y"),
            else: "no expiry"

        {"#{row.batch_no} · #{expiry} · #{row.packs} available", row.batch_no}
      end)

    options =
      if current_batch in [nil, ""] or Enum.any?(options, &(elem(&1, 1) == current_batch)),
        do: options,
        else: [{"#{current_batch} (not available)", current_batch} | options]

    [{"FEFO: earliest expiry first", ""} | options]
  end

  def handle_event("set_split_mode", %{"mode" => mode}, socket) do
    params = socket.assigns.form.params || %{}
    total = socket.assigns.pick_plan.total

    default =
      case mode do
        "per_shipper" -> min(max(total, 1), 20)
        "shippers" -> 2
        _ -> nil
      end

    value = if params["split_mode"] == mode, do: params["split_value"], else: default

    {:noreply,
     rebuild_form(socket, Map.merge(params, %{"split_mode" => mode, "split_value" => value}))}
  end

  def handle_event("step_split_value", %{"delta" => delta}, socket) do
    params = socket.assigns.form.params || %{}

    current =
      case Integer.parse(to_string(params["split_value"] || "")) do
        {n, _} -> n
        :error -> 1
      end

    next = max(current + String.to_integer(delta), 1)
    {:noreply, rebuild_form(socket, Map.put(params, "split_value", next))}
  end

  def handle_event("toggle_manual_batch", %{"index" => index}, socket) do
    index = String.to_integer(index)
    params = socket.assigns.form.params || %{}
    manual? = MapSet.member?(socket.assigns.manual_batches, index)

    params =
      if manual?,
        do:
          put_in(params, [Access.key("pick_list", %{}), Access.key("#{index}", %{}), "batch"], ""),
        else: params

    changeset =
      socket.assigns.shipment
      |> Distributor.change_shipment(put_locked_origin(socket, params))
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(
       :manual_batches,
       if(manual?,
         do: MapSet.delete(socket.assigns.manual_batches, index),
         else: MapSet.put(socket.assigns.manual_batches, index)
       )
     )
     |> assign(:form, to_form(changeset, as: :shipment))
     |> assign_pick_plan()}
  end

  def handle_event("validate", %{"shipment" => attrs}, socket) do
    changeset =
      socket.assigns.shipment
      |> Distributor.change_shipment(put_locked_origin(socket, attrs))
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:form, to_form(changeset, as: :shipment))
     |> assign_pick_stock()
     |> assign_pick_plan()}
  end

  def handle_event("toggle_address_destination", _params, socket) do
    address_mode? = not socket.assigns.address_mode?

    attrs =
      @address_fields
      |> Map.values()
      |> Map.new(&{Atom.to_string(&1), nil})
      |> Map.merge(%{
        "destination_gln" => nil,
        "destination_country" => if(address_mode?, do: "KE")
      })

    changeset =
      Distributor.change_shipment(
        socket.assigns.shipment,
        put_locked_origin(socket, Map.merge(socket.assigns.form.params || %{}, attrs))
      )

    {:noreply,
     socket
     |> assign(:address_mode?, address_mode?)
     |> assign(:destination_check, :idle)
     |> assign(:form, to_form(changeset, as: :shipment))}
  end

  def handle_event("select_customer", %{"customer_id" => id}, socket) do
    customer = Enum.find(socket.assigns.customers, &(to_string(&1.id) == id))

    if customer do
      params = Map.put(socket.assigns.form.params || %{}, "destination_gln", customer.gln)

      form =
        socket.assigns.shipment
        |> Distributor.change_shipment(put_locked_origin(socket, params))
        |> to_form(as: :shipment)

      {:noreply,
       assign(socket,
         destination_check: {:matched, customer.name, customer.address},
         form: form
       )}
    else
      {:noreply, assign(socket, :destination_check, :idle)}
    end
  end

  def handle_event("save", %{"shipment" => attrs}, socket) do
    attrs =
      socket
      |> put_locked_origin(attrs)
      |> then(&put_selected_destination(socket, &1))

    cond do
      socket.assigns.address_mode? ->
        save_shipment(socket, Map.put(attrs, "destination_gln", nil))

      not match?({:matched, _, _}, socket.assigns.destination_check) and
          blank_destination?(attrs["destination_gln"]) ->
        {:noreply, put_flash(socket, :error, "Pick a destination before saving.")}

      true ->
        save_shipment(socket, attrs)
    end
  end

  defp save_shipment(socket, attrs) do
    %{current_scope: scope, shipment: shipment} = socket.assigns

    result =
      case socket.assigns.live_action do
        :new ->
          Distributor.create_shipment(
            scope,
            scope.organization_id,
            scope.user,
            attrs,
            "distributor"
          )

        :edit ->
          Distributor.update_shipment(scope, scope.organization_id, scope.user, shipment, attrs)
      end

    case result do
      {:ok, shipment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Shipment saved. Your mobile team can now find it by order number.")
         |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :shipment))}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, :not_editable} ->
        {:noreply,
         socket
         |> put_flash(:error, "This shipment has already been submitted and can't be edited.")
         |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")}
    end
  end

  defp blank_destination?(gln) when is_binary(gln), do: String.trim(gln) == ""
  defp blank_destination?(nil), do: true
  defp blank_destination?(_value), do: false

  defp selected(records, gln), do: Enum.find(records, &(&1.gln == gln))

  defp destination_record({:matched, company, address}, gln),
    do: %{name: company, address: address, po_box: nil, gln: gln}

  defp destination_record(_check, _gln), do: nil

  defp default_origin_gln(origins, scope) do
    site_id = SiteScoping.default_site_id(scope)
    Enum.find_value(origins, fn site -> site.id == site_id && site.gln end)
  end

  defp put_locked_origin(%{assigns: %{origin_locked?: true, shipment: shipment}}, attrs) do
    Map.put(attrs, "origin_gln", shipment.origin_gln)
  end

  defp put_locked_origin(_socket, attrs), do: attrs

  defp put_selected_destination(socket, attrs) do
    case socket.assigns.destination_check do
      {:matched, _company, _address} ->
        Map.put(attrs, "destination_gln", socket.assigns.form[:destination_gln].value)

      _idle ->
        attrs
    end
  end

  def handle_info({:gln_selected, "destination-gln", party}, socket) do
    check = if party, do: {:matched, party.company, party.address}, else: :idle
    gln = party && party.gln

    form =
      socket.assigns.shipment
      |> Distributor.change_shipment(
        put_locked_origin(socket, Map.put(socket.assigns.form.params, "destination_gln", gln))
      )
      |> to_form(as: :shipment)

    {:noreply, assign(socket, destination_check: check, form: form)}
  end

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/shipments"}
    >
      <.td_detail_page
        title={@page_title}
        subtitle="The mobile team finds this shipment by its order number, then scans units into shippers."
        back={
          if @live_action == :edit,
            do: ~p"/distributor/shipments/#{@shipment.id}",
            else: ~p"/distributor/shipments"
        }
      >
        <:body>
          <div class="grid items-start gap-6 lg:grid-cols-[minmax(0,1fr)_21rem]">
            <section class="overflow-hidden rounded-2xl border border-thamani-stone bg-td-surface">
              <.form
                for={@form}
                id="distributor-shipment-form"
                phx-change="validate"
                phx-submit="save"
                class="divide-y divide-thamani-stone"
              >
                <div class="p-5 sm:p-6">
                  <div class="mb-5 flex items-start gap-3">
                    <span class="grid size-7 shrink-0 place-items-center rounded-full bg-td-accent-tint text-xs font-semibold text-thamani-forest">
                      1
                    </span>
                    <div>
                      <h2 class="text-sm font-semibold text-thamani-ink">Shipment details</h2>
                      <p class="mt-0.5 text-xs leading-5 text-thamani-pewter">
                        Give the mobile team an order number to find this shipment.
                      </p>
                    </div>
                  </div>

                  <div class={["grid gap-5 pl-0 sm:pl-10", not @origin_locked? && "md:grid-cols-2"]}>
                    <.input
                      field={@form[:order_number]}
                      label="Order number"
                      placeholder="e.g. PO-2026-0142"
                      required
                    />
                    <input
                      :if={@origin_locked?}
                      type="hidden"
                      id="shipment-origin-gln"
                      name="shipment[origin_gln]"
                      value={@form[:origin_gln].value}
                    />
                    <div :if={not @origin_locked?}>
                      <.input
                        field={@form[:origin_gln]}
                        type="select"
                        label="Ship from"
                        prompt="Choose one of your sites"
                        options={Enum.map(@origins, &{"#{&1.name} · #{&1.gln}", &1.gln})}
                        required
                      />
                      <p :if={@origins == []} class="mt-2 text-xs leading-5 text-thamani-pewter">
                        No sites with a GLN yet. <.link
                          navigate={~p"/org/sites/new"}
                          class="font-semibold text-thamani-forest hover:underline"
                        >
                          Add a warehouse
                        </.link>.
                      </p>
                    </div>
                  </div>
                </div>

                <div class="p-5 sm:p-6">
                  <div class="mb-5 flex items-start gap-3">
                    <span class="grid size-7 shrink-0 place-items-center rounded-full bg-td-accent-tint text-xs font-semibold text-thamani-forest">
                      2
                    </span>
                    <div>
                      <h2 class="text-sm font-semibold text-thamani-ink">Destination</h2>
                      <p class="mt-0.5 text-xs leading-5 text-thamani-pewter">
                        Search your sites or the GS1 directory. A destination GLN is required.
                      </p>
                    </div>
                  </div>

                  <div class="space-y-3 pl-0 sm:pl-10">
                    <input
                      type="hidden"
                      name="shipment[destination_gln]"
                      value={@form[:destination_gln].value}
                    />
                    <.input
                      id="shipment-customer"
                      name="customer_id"
                      type="select"
                      label="Customer"
                      prompt="Choose a saved customer"
                      value={selected_customer_id(@customers, @form[:destination_gln].value)}
                      options={Enum.map(@customers, &{"#{&1.name} · #{&1.gln}", &1.id})}
                      phx-change="select_customer"
                      required
                    />
                    <p class="text-xs text-thamani-pewter">
                      Missing someone? <.link
                        navigate={~p"/distributor/customers/new"}
                        class="font-semibold text-thamani-forest hover:underline"
                      >Add and verify a customer</.link>.
                    </p>
                    <div class="hidden" aria-hidden="true">
                      <.live_component
                        module={GlnField}
                        id="destination-gln"
                        name="shipment[destination_gln]"
                        label="Destination GLN"
                        organization_id={@current_scope.organization_id}
                        api_token={@gs1_api_key}
                        exclude_gln={@form[:origin_gln].value}
                        selected={
                          destination_record(@destination_check, @form[:destination_gln].value)
                        }
                      />
                    </div>
                  </div>
                </div>

                <div class="p-5 sm:p-6" id="pick-list-section">
                  <div class="mb-5 flex items-start gap-3">
                    <span class="grid size-7 shrink-0 place-items-center rounded-full bg-td-accent-tint text-xs font-semibold text-thamani-forest">
                      3
                    </span>
                    <div>
                      <h2 class="text-sm font-semibold text-thamani-ink">
                        Items <span class="font-normal text-thamani-pewter">(optional)</span>
                      </h2>
                      <p class="mt-0.5 text-xs leading-5 text-thamani-pewter">
                        Add what's going out. Batches are picked first-expiry-first-out from stock at the origin site.
                        When set, the shipment can't be submitted until what's packed matches.
                      </p>
                    </div>
                  </div>

                  <div class="space-y-3 pl-0 sm:pl-10">
                    <.inputs_for :let={line} field={@form[:pick_list]}>
                      <% plan = Enum.at(@pick_plan.lines, line.index) %>
                      <% manual? = manual_batch?(@manual_batches, line) %>
                      <div
                        id={"pick-line-#{line.index}"}
                        class="rounded-xl border border-thamani-stone bg-td-surface p-3 transition-colors hover:border-thamani-forest/30"
                      >
                        <input type="hidden" name="shipment[pick_list_sort][]" value={line.index} />
                        <input
                          type="hidden"
                          name={line[:product_name].name}
                          value={line[:product_name].value}
                        />
                        <input
                          type="hidden"
                          name={line[:shipper_number].name}
                          value={line[:shipper_number].value}
                        />
                        <input :if={!manual?} type="hidden" name={line[:batch].name} value="" />
                        <div class="grid grid-cols-[minmax(0,1fr)_7rem_2.25rem] items-start gap-3">
                          <.input
                            field={line[:gtin]}
                            type="select"
                            prompt="Choose a product"
                            options={product_options(@pick_stock, line[:gtin].value)}
                            aria-label="Product"
                          />
                          <.input
                            field={line[:quantity]}
                            type="number"
                            min="1"
                            placeholder="Units"
                            aria-label="Units"
                          />
                          <button
                            type="button"
                            name="shipment[pick_list_drop][]"
                            value={line.index}
                            phx-click={JS.dispatch("change")}
                            id={"remove-pick-line-#{line.index}"}
                            class="mt-1 grid size-9 place-items-center rounded-lg text-thamani-pewter transition hover:bg-red-50 hover:text-red-600"
                            aria-label="Remove item"
                          >
                            <.icon name="hero-trash" class="size-4" />
                          </button>
                        </div>

                        <div
                          :if={line[:gtin].value not in [nil, ""]}
                          class="mt-2 flex flex-wrap items-center gap-2 text-xs"
                          id={"pick-line-#{line.index}-plan"}
                        >
                          <%= cond do %>
                            <% manual? -> %>
                              <div class="min-w-[16rem] flex-1 [&>div]:mb-0">
                                <.input
                                  field={line[:batch]}
                                  type="select"
                                  prompt="Choose a batch"
                                  options={
                                    batch_options(@pick_stock, line[:gtin].value, line[:batch].value)
                                  }
                                  aria-label="Batch"
                                />
                              </div>
                            <% plan && plan.error -> %>
                              <span class="inline-flex items-center gap-1 font-medium text-red-600">
                                <.icon name="hero-exclamation-triangle" class="size-3.5" /> {plan.error}
                              </span>
                            <% plan && plan.allocation != [] -> %>
                              <span class="font-semibold uppercase tracking-wide text-thamani-pewter">
                                FEFO
                              </span>
                              <span
                                :for={part <- plan.allocation}
                                class="inline-flex items-center gap-1.5 rounded-full bg-td-accent-tint px-2.5 py-1 text-thamani-forest"
                              >
                                <span class="font-mono font-medium">{part.batch_no}</span>
                                <span class="text-thamani-pewter">{expiry_label(part.expiry_date)}</span>
                                <span class="font-semibold tabular-nums">× {number(part.quantity)}</span>
                              </span>
                            <% true -> %>
                              <span class="text-thamani-pewter">
                                Enter units to see which batches are picked.
                              </span>
                          <% end %>
                          <span :if={(manual? and plan) && plan.error} class="w-full text-red-600">
                            {plan.error}
                          </span>
                          <button
                            type="button"
                            id={"pick-line-#{line.index}-batch-toggle"}
                            phx-click="toggle_manual_batch"
                            phx-value-index={line.index}
                            class="ml-auto font-medium text-thamani-forest underline decoration-thamani-forest/30 underline-offset-2 hover:decoration-thamani-forest"
                          >
                            {if manual?, do: "Use FEFO instead", else: "Choose batch"}
                          </button>
                        </div>
                      </div>
                    </.inputs_for>

                    <p
                      :if={@pick_stock == []}
                      id="pick-list-no-stock"
                      class="rounded-lg bg-thamani-canvas px-3 py-2 text-xs text-thamani-pewter"
                    >
                      No stock at the selected origin yet. Choose the origin first, or receive stock there.
                    </p>
                    <input type="hidden" name="shipment[pick_list_drop][]" />
                    <button
                      type="button"
                      name="shipment[pick_list_sort][]"
                      value="new"
                      phx-click={JS.dispatch("change")}
                      id="add-pick-line"
                      class="inline-flex items-center gap-1.5 rounded-lg border border-dashed border-thamani-stone px-3 py-2 text-sm font-medium text-thamani-forest transition hover:border-thamani-forest/40 hover:bg-td-accent-tint"
                    >
                      <.icon name="hero-plus" class="size-4" /> Add item
                    </button>
                  </div>
                </div>

                <div :if={@pick_plan.total > 0} class="p-5 sm:p-6" id="shipper-split-section">
                  <div class="mb-5 flex flex-wrap items-start justify-between gap-3">
                    <div class="flex items-start gap-3">
                      <span class="grid size-7 shrink-0 place-items-center rounded-full bg-td-accent-tint text-xs font-semibold text-thamani-forest">
                        4
                      </span>
                      <div>
                        <h2 class="text-sm font-semibold text-thamani-ink">Split into shippers</h2>
                        <p class="mt-0.5 text-xs leading-5 text-thamani-pewter">
                          Decide how the packer boxes these units.
                        </p>
                      </div>
                    </div>
                    <div
                      id="pick-total"
                      class="flex items-baseline gap-1.5 rounded-xl bg-thamani-canvas px-3 py-2"
                    >
                      <span class="text-xl font-semibold tabular-nums text-thamani-ink">
                        {number(@pick_plan.total)}
                      </span>
                      <span class="text-xs text-thamani-pewter">
                        units · {number(plan_product_count(@pick_plan))} {if plan_product_count(
                                                                               @pick_plan
                                                                             ) ==
                                                                               1,
                                                                             do: "product",
                                                                             else: "products"}
                      </span>
                    </div>
                  </div>

                  <div class="space-y-5 pl-0 sm:pl-10">
                    <input
                      type="hidden"
                      name="shipment[split_mode]"
                      value={@form[:split_mode].value}
                    />
                    <div
                      class="grid gap-3 sm:grid-cols-3"
                      id="split-modes"
                      role="radiogroup"
                      aria-label="How to split into shippers"
                    >
                      <button
                        :for={{mode, title, hint, icon} <- split_modes(@has_saved_split?)}
                        type="button"
                        role="radio"
                        aria-checked={to_string(@form[:split_mode].value == mode)}
                        id={"split-mode-#{mode}"}
                        phx-click="set_split_mode"
                        phx-value-mode={mode}
                        class={[
                          "group relative flex items-start gap-3 rounded-xl border p-4 text-left transition duration-200",
                          if(@form[:split_mode].value == mode,
                            do: "border-thamani-forest bg-td-accent-tint shadow-sm",
                            else:
                              "border-thamani-stone bg-td-surface hover:-translate-y-0.5 hover:border-thamani-forest/40 hover:shadow-sm"
                          )
                        ]}
                      >
                        <span class={[
                          "grid size-9 shrink-0 place-items-center rounded-lg transition",
                          if(@form[:split_mode].value == mode,
                            do: "bg-thamani-forest text-white",
                            else: "bg-thamani-canvas text-thamani-forest"
                          )
                        ]}>
                          <.icon name={icon} class="size-5" />
                        </span>
                        <span class="flex min-w-0 flex-1 flex-col gap-0.5">
                          <span class="block text-sm font-semibold text-thamani-ink">{title}</span>
                          <span class="block text-xs leading-5 text-thamani-pewter">{hint}</span>
                        </span>
                        <span class={[
                          "mt-0.5 grid size-4 shrink-0 place-items-center rounded-full border-2 transition",
                          if(@form[:split_mode].value == mode,
                            do: "border-thamani-forest",
                            else: "border-thamani-stone"
                          )
                        ]}>
                          <span
                            :if={@form[:split_mode].value == mode}
                            class="size-1.5 rounded-full bg-thamani-forest"
                          ></span>
                        </span>
                      </button>
                    </div>

                    <div
                      :if={@form[:split_mode].value in ["per_shipper", "shippers"]}
                      id="split-size"
                      class="flex flex-wrap items-center gap-3 rounded-xl border border-thamani-stone bg-thamani-canvas p-3"
                    >
                      <span class="text-sm text-thamani-ink">
                        {if @form[:split_mode].value == "per_shipper",
                          do: "Each shipper holds",
                          else: "Spread across"}
                      </span>
                      <div class="flex items-center overflow-hidden rounded-lg border border-thamani-stone bg-td-surface">
                        <button
                          type="button"
                          id="split-value-down"
                          phx-click="step_split_value"
                          phx-value-delta="-1"
                          class="grid size-9 place-items-center text-thamani-pewter transition hover:bg-thamani-canvas hover:text-thamani-ink"
                          aria-label="Decrease"
                        >
                          <.icon name="hero-minus" class="size-4" />
                        </button>
                        <input
                          type="number"
                          min="1"
                          id="shipment-split-value"
                          name="shipment[split_value]"
                          value={@form[:split_value].value}
                          phx-debounce="300"
                          class="h-9 w-20 border-x border-thamani-stone bg-transparent text-center text-sm font-semibold tabular-nums text-thamani-ink focus:outline-none"
                        />
                        <button
                          type="button"
                          id="split-value-up"
                          phx-click="step_split_value"
                          phx-value-delta="1"
                          class="grid size-9 place-items-center text-thamani-pewter transition hover:bg-thamani-canvas hover:text-thamani-ink"
                          aria-label="Increase"
                        >
                          <.icon name="hero-plus" class="size-4" />
                        </button>
                      </div>
                      <span class="text-sm text-thamani-ink">
                        {if @form[:split_mode].value == "per_shipper", do: "units", else: "shippers"}
                      </span>
                      <span
                        :if={@pick_plan.shippers != []}
                        id="split-summary"
                        class="ml-auto inline-flex items-center gap-1.5 text-sm text-thamani-pewter"
                      >
                        <.icon name="hero-arrow-right" class="size-4" />
                        {split_summary(@pick_plan.shippers)}
                      </span>
                      <span
                        :for={msg <- Keyword.get_values(@form.errors, :split_value)}
                        class="w-full text-xs text-red-600"
                      >
                        {elem(msg, 0)}
                      </span>
                    </div>

                    <div
                      :if={@pick_plan.shippers != []}
                      id="shipper-preview"
                      class="grid gap-3 sm:grid-cols-2 xl:grid-cols-3"
                    >
                      <% capacity = @pick_plan.shippers |> Enum.map(& &1.units) |> Enum.max() %>
                      <article
                        :for={shipper <- @pick_plan.shippers}
                        id={"shipper-preview-#{shipper.number}"}
                        class="flex flex-col gap-3 rounded-xl border border-thamani-stone bg-td-surface p-4 transition hover:border-thamani-forest/30 hover:shadow-sm"
                      >
                        <header class="flex items-center justify-between gap-2">
                          <span class="inline-flex items-center gap-2 text-sm font-semibold text-thamani-ink">
                            <span class="grid size-7 place-items-center rounded-lg bg-td-accent-tint text-thamani-forest">
                              <.icon name="hero-cube" class="size-4" />
                            </span>
                            Shipper {shipper.number}
                          </span>
                          <span class="text-sm font-semibold tabular-nums text-thamani-ink">
                            {number(shipper.units)}
                            <span class="text-xs font-normal text-thamani-pewter">units</span>
                          </span>
                        </header>
                        <div class="h-1.5 overflow-hidden rounded-full bg-thamani-canvas">
                          <div
                            class="h-full rounded-full bg-thamani-forest transition-all duration-500"
                            style={"width: #{round(shipper.units * 100 / max(capacity, 1))}%"}
                          >
                          </div>
                        </div>
                        <ul class="space-y-1.5 text-xs">
                          <li
                            :for={item <- shipper.items}
                            class="flex items-center justify-between gap-2"
                          >
                            <span class="min-w-0 truncate text-thamani-ink">
                              {item.product_name}
                              <span class="ml-1 rounded bg-thamani-canvas px-1.5 py-0.5 font-mono text-[11px] text-thamani-pewter">
                                {item.batch_no}
                              </span>
                            </span>
                            <span class="shrink-0 font-semibold tabular-nums">× {number(item.quantity)}</span>
                          </li>
                        </ul>
                      </article>
                    </div>

                    <p
                      :if={@form[:split_mode].value == "none"}
                      id="split-none-note"
                      class="flex items-center gap-2 text-xs text-thamani-pewter"
                    >
                      <.icon name="hero-information-circle" class="size-4" />
                      The packer can use as many shippers as they like; only the totals are checked.
                    </p>
                  </div>
                </div>

                <div class="flex flex-col-reverse gap-3 bg-thamani-canvas px-5 py-4 sm:flex-row sm:items-center sm:justify-end sm:px-6">
                  <.button
                    id="cancel-distributor-shipment"
                    variant="ghost"
                    navigate={
                      if @live_action == :edit,
                        do: ~p"/distributor/shipments/#{@shipment.id}",
                        else: ~p"/distributor/shipments"
                    }
                  >
                    Cancel
                  </.button>
                  <.button
                    id="save-distributor-shipment"
                    variant="primary"
                    phx-disable-with="Saving…"
                  >
                    {if @live_action == :new, do: "Create draft shipment", else: "Save changes"}
                  </.button>
                </div>
              </.form>
            </section>

            <aside class="rounded-2xl border border-thamani-stone bg-td-surface p-4 lg:sticky lg:top-6">
              <div class="mb-4">
                <h2 class="text-sm font-semibold text-thamani-ink">Route summary</h2>
                <p class="mt-1 text-xs leading-5 text-thamani-pewter">
                  Updates as you complete the form.
                </p>
              </div>
              <div class="space-y-3">
                <.gln_card
                  title="Ship from"
                  icon="hero-building-office-2"
                  record={selected(@origins, @form[:origin_gln].value)}
                />
                <div class="ml-5 h-4 border-l border-dashed border-thamani-stone"></div>
                <.gln_card
                  title="Ship to"
                  icon="hero-building-storefront"
                  record={destination_record(@destination_check, @form[:destination_gln].value)}
                />
              </div>
              <p class="mt-4 border-t border-thamani-stone pt-4 text-xs leading-5 text-thamani-pewter">
                Destination details are saved as a snapshot for labels and shipment records.
              </p>
            </aside>
          </div>
        </:body>
      </.td_detail_page>
    </Layouts.distributor_shell>
    """
  end

  attr :title, :string, required: true
  attr :icon, :string, required: true
  attr :record, :any, required: true

  defp gln_card(assigns) do
    ~H"""
    <div class={[
      "rounded-xl border p-4 transition-colors duration-200",
      if(@record,
        do: "border-thamani-forest/30 bg-td-accent-tint",
        else: "border-dashed border-thamani-stone bg-thamani-canvas"
      )
    ]}>
      <div class="flex items-center gap-2 text-xs font-semibold uppercase tracking-wide text-thamani-pewter">
        <.icon name={@icon} class="size-4" /> {@title}
      </div>
      <%= if @record do %>
        <p class="mt-2 font-medium text-thamani-forest">{@record.name}</p>
        <p :if={@record.address} class="text-sm text-thamani-ink">{@record.address}</p>
        <p :if={Map.get(@record, :po_box)} class="text-sm text-thamani-ink">{@record.po_box}</p>
        <p class="mt-1 font-mono text-xs text-thamani-pewter">GLN {@record.gln}</p>
      <% else %>
        <p class="mt-2 text-sm text-thamani-pewter">Not selected yet.</p>
      <% end %>
    </div>
    """
  end

  defp selected_customer_id(customers, gln) do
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
end
