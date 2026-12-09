defmodule ThamaniDawaWeb.DistributorShipmentLive.Form do
  @moduledoc """
  Creates or edits a draft shipment: order number, origin GLN (the current
  site when one is selected, otherwise one of the organization's own sites)
  and destination GLN (resolved live — another of this organization's sites,
  another organization's site on this platform, or any GS1-registered
  company). Editing is blocked once the shipment has left draft.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.{GlnLookup, Shipment}
  alias ThamaniDawaWeb.DestinationAddress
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
    socket
    |> assign(:shipment, shipment)
    |> assign(:page_title, title)
    |> assign(:form, to_form(Distributor.change_shipment(shipment), as: :shipment))
    |> assign_pick_stock()
  end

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

  def handle_event("validate", %{"shipment" => attrs}, socket) do
    changeset =
      socket.assigns.shipment
      |> Distributor.change_shipment(put_locked_origin(socket, attrs))
      |> Map.put(:action, :validate)

    {:noreply, socket |> assign(:form, to_form(changeset, as: :shipment)) |> assign_pick_stock()}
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

  defp destination_selection({:matched, company, address}, gln) when is_binary(gln),
    do: %{gln: gln, company: company, address: address}

  defp destination_selection(_check, _gln), do: nil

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
                        Search your sites or the GS1 directory, or enter an address.
                      </p>
                    </div>
                  </div>

                  <div class="space-y-3 pl-0 sm:pl-10">
                    <.live_component
                      :if={!@address_mode?}
                      module={GlnField}
                      id="destination-gln"
                      name="shipment[destination_gln]"
                      label="Ship to"
                      organization_id={@current_scope.organization_id}
                      api_token={@gs1_api_key}
                      exclude_gln={@form[:origin_gln].value}
                      selected={
                        destination_selection(@destination_check, @form[:destination_gln].value)
                      }
                      placeholder="Search by GLN, company, or address"
                      readonly_selected
                      required
                    />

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
                    <p :if={@address_mode?} class="td-note" id="address-destination-note">
                      PPB needs a destination GLN, so the shipping event is recorded as blocked.
                    </p>
                  </div>
                </div>

                <div class="p-5 sm:p-6" id="pick-list-section">
                  <div class="mb-5 flex items-start gap-3">
                    <span class="grid size-7 shrink-0 place-items-center rounded-full bg-td-accent-tint text-xs font-semibold text-thamani-forest">
                      3
                    </span>
                    <div>
                      <h2 class="text-sm font-semibold text-thamani-ink">
                        Pick list <span class="font-normal text-thamani-pewter">(optional)</span>
                      </h2>
                      <p class="mt-0.5 text-xs leading-5 text-thamani-pewter">
                        Choose from stock at the origin site. Leave the batch on FEFO and we split the quantity
                        across batches, earliest expiry first, when you save. Leave shipper blank for any shipper.
                        When set, the shipment can't be submitted until what's packed matches.
                      </p>
                    </div>
                  </div>

                  <div class="space-y-3 pl-0 sm:pl-10">
                    <div
                      :if={@form[:pick_list].value not in [nil, []]}
                      class="hidden grid-cols-[minmax(0,1.6fr)_minmax(0,1fr)_6rem_6rem_2.25rem] gap-3 px-1 text-xs font-semibold uppercase tracking-wide text-thamani-pewter md:grid"
                    >
                      <span>Product</span>
                      <span>Batch</span>
                      <span>Units</span>
                      <span>Shipper #</span>
                      <span></span>
                    </div>
                    <.inputs_for :let={line} field={@form[:pick_list]}>
                      <div
                        id={"pick-line-#{line.index}"}
                        class="grid grid-cols-2 items-start gap-3 rounded-xl border border-thamani-stone p-3 md:grid-cols-[minmax(0,1.6fr)_minmax(0,1fr)_6rem_6rem_2.25rem] md:border-0 md:p-0"
                      >
                        <input type="hidden" name="shipment[pick_list_sort][]" value={line.index} />
                        <input
                          type="hidden"
                          name={line[:product_name].name}
                          value={line[:product_name].value}
                        />
                        <div class="col-span-2 md:col-span-1">
                          <.input
                            field={line[:gtin]}
                            type="select"
                            prompt="Choose a product"
                            options={product_options(@pick_stock, line[:gtin].value)}
                            aria-label="Product"
                          />
                          <p
                            :if={line[:product_name].value}
                            class="mt-1 truncate text-xs text-thamani-pewter"
                          >
                            {line[:product_name].value}
                          </p>
                        </div>
                        <.input
                          field={line[:batch]}
                          type="select"
                          options={batch_options(@pick_stock, line[:gtin].value, line[:batch].value)}
                          aria-label="Batch"
                        />
                        <.input
                          field={line[:quantity]}
                          type="number"
                          min="1"
                          placeholder="Units"
                          aria-label="Units"
                        />
                        <.input
                          field={line[:shipper_number]}
                          type="number"
                          min="1"
                          placeholder="Any"
                          aria-label="Shipper number"
                        />
                        <button
                          type="button"
                          name="shipment[pick_list_drop][]"
                          value={line.index}
                          phx-click={JS.dispatch("change")}
                          id={"remove-pick-line-#{line.index}"}
                          class="mt-1 grid size-9 place-items-center rounded-lg text-thamani-pewter transition hover:bg-red-50 hover:text-red-600"
                          aria-label="Remove line"
                        >
                          <.icon name="hero-trash" class="size-4" />
                        </button>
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
                      <.icon name="hero-plus" class="size-4" /> Add pick line
                    </button>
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
end
