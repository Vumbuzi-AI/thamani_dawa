defmodule ThamaniDawaWeb.DistributorShipmentLive.Form do
  @moduledoc """
  Creates or edits a draft shipment: order number, origin GLN (one of the
  organization's own sites) and destination GLN (resolved live — another
  organization's site on this platform, or any GS1-registered company).
  Editing is blocked once the shipment has left draft.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.{GlnLookup, Shipment}
  alias ThamaniDawaWeb.DestinationAddress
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

    socket =
      socket
      |> assign(:origins, GlnLookup.search_origin(organization_id, "", 500))
      |> assign(:referenceable_shipments, Distributor.list_approved_shipments(organization_id))
      |> assign(:gs1_api_key, ThamaniDawa.Organizations.gs1_api_key(organization_id))
      |> assign(:address_field_map, @address_fields)

    case socket.assigns.live_action do
      :new ->
        shipment = %Shipment{origin_gln: default_origin_gln(socket)}

        {:ok,
         socket
         |> assign(:destination_check, :idle)
         |> assign(:address_mode?, false)
         |> assign(:transfer_mode, false)
         |> assign_form(shipment, "New shipment")}

      :edit ->
        case Distributor.fetch_editable_shipment(organization_id, params["id"]) do
          {:ok, shipment} ->
            destination_check = destination_check(shipment)

            {:ok,
             socket
             |> assign(:destination_check, destination_check)
             |> assign(:address_mode?, Shipment.address_destination?(shipment))
             |> assign(:transfer_mode, false)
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
  end

  def handle_event("validate", %{"shipment" => attrs}, socket) do
    changeset =
      socket.assigns.shipment
      |> Distributor.change_shipment(attrs)
      |> Map.put(:action, :validate)

    socket =
      socket
      |> assign(:form, to_form(changeset, as: :shipment))

    {:noreply, socket}
  end

  def handle_event("toggle_transfer_mode", _params, socket) do
    {:noreply,
     socket
     |> update(:transfer_mode, &(!&1))
     |> assign(:address_mode?, false)
     |> assign(:destination_check, :idle)}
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
        Map.merge(socket.assigns.form.params || %{}, attrs)
      )

    {:noreply,
     socket
     |> assign(:address_mode?, address_mode?)
     |> assign(:transfer_mode, false)
     |> assign(:destination_check, :idle)
     |> assign(:form, to_form(changeset, as: :shipment))}
  end

  def handle_event("save", %{"shipment" => attrs}, socket) do
    cond do
      socket.assigns.address_mode? ->
        save_shipment(socket, Map.put(attrs, "destination_gln", nil))

      socket.assigns.transfer_mode ->
        if selected(
             other_origins(socket.assigns.origins, attrs["origin_gln"]),
             attrs["destination_gln"]
           ),
           do: save_shipment(socket, attrs),
           else: {:noreply, put_flash(socket, :error, "Choose a destination site before saving.")}

      not match?({:matched, _, _}, socket.assigns.destination_check) and
          blank_destination?(attrs["destination_gln"]) ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Search the GS1 directory and pick a destination GLN before saving."
         )}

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

  defp other_origins(origins, origin_gln), do: Enum.reject(origins, &(&1.gln == origin_gln))

  defp destination_record({:matched, company, address}, gln),
    do: %{name: company, address: address, po_box: nil, gln: gln}

  defp destination_record(_check, _gln), do: nil

  defp default_origin_gln(socket) do
    site_id = SiteScoping.default_site_id(socket.assigns.current_scope)
    Enum.find_value(socket.assigns.origins, fn site -> site.id == site_id && site.gln end)
  end

  defp destination_selection({:matched, company, address}, gln) when is_binary(gln),
    do: %{gln: gln, company: company, address: address}

  defp destination_selection(_check, _gln), do: nil

  def handle_info({:gln_selected, "destination-gln-search", party}, socket) do
    check = if party, do: {:matched, party.company, party.address}, else: :idle
    gln = party && party.gln

    form =
      socket.assigns.shipment
      |> Distributor.change_shipment(Map.put(socket.assigns.form.params, "destination_gln", gln))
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
                    <span class="grid size-7 shrink-0 place-items-center rounded-full bg-td-accent-tint text-xs font-semibold text-thamani-forest">1</span>
                    <div>
                      <h2 class="text-sm font-semibold text-thamani-ink">Shipment details</h2>
                      <p class="mt-0.5 text-xs leading-5 text-thamani-pewter">
                        Give the mobile team an order to find and choose where stock leaves from.
                      </p>
                    </div>
                  </div>

                  <div class="grid gap-5 md:grid-cols-2">
                    <.input
                      field={@form[:order_number]}
                      label="Order number"
                      placeholder="e.g. PO-2026-0142"
                      required
                    />
                    <div>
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
                        >Add a warehouse</.link>.
                      </p>
                    </div>
                  </div>
                </div>

                <div class="p-5 sm:p-6">
                  <div class="mb-5 flex items-start justify-between gap-4">
                    <div class="flex items-start gap-3">
                      <span class="grid size-7 shrink-0 place-items-center rounded-full bg-td-accent-tint text-xs font-semibold text-thamani-forest">2</span>
                      <div>
                        <h2 class="text-sm font-semibold text-thamani-ink">Destination</h2>
                        <p class="mt-0.5 text-xs leading-5 text-thamani-pewter">
                          Find a customer in the GS1 directory or choose one of your sites.
                        </p>
                      </div>
                    </div>
                    <label class="flex min-h-8 shrink-0 cursor-pointer items-center gap-2 rounded-lg border border-thamani-stone px-3 text-xs font-medium text-thamani-ink transition-colors hover:bg-td-hover">
                      <input
                        type="checkbox"
                        checked={@transfer_mode}
                        phx-click="toggle_transfer_mode"
                        class="size-4 rounded border-thamani-stone accent-thamani-forest"
                      /> My site
                    </label>
                  </div>

                  <div class="space-y-3 pl-0 sm:pl-10">
                    <.input
                      :if={@transfer_mode}
                      field={@form[:destination_gln]}
                      type="select"
                      label="Destination site"
                      prompt="Choose one of your sites"
                      options={
                        Enum.map(
                          other_origins(@origins, @form[:origin_gln].value),
                          &{"#{&1.name} · #{&1.gln}", &1.gln}
                        )
                      }
                      phx-debounce="0"
                      required
                    />
                    <p
                      :if={@transfer_mode and other_origins(@origins, @form[:origin_gln].value) == []}
                      class="text-xs leading-5 text-thamani-pewter"
                    >
                      No other sites with a GLN yet.
                    </p>
                    <.live_component
                      :if={!@transfer_mode and !@address_mode?}
                      module={ThamaniDawaWeb.GlnSearchField}
                      id="destination-gln-search"
                      name="shipment[destination_gln]"
                      label="Ship to"
                      api_token={@gs1_api_key}
                      selected={destination_selection(@destination_check, @shipment.destination_gln)}
                      required
                    />

                    <DestinationAddress.address_fields
                      :if={@address_mode? and !@transfer_mode}
                      id="shipment-destination-address"
                      form={@form}
                      fields={@address_field_map}
                    />
                    <DestinationAddress.address_toggle
                      :if={!@transfer_mode}
                      id="shipment-address-toggle"
                      address_mode={@address_mode?}
                    />
                    <p :if={@address_mode?} class="td-note" id="address-destination-note">
                      PPB needs a destination GLN, so the shipping event is recorded as blocked.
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
                  record={
                    destination_record(@destination_check, @form[:destination_gln].value) ||
                      (@transfer_mode && selected(@origins, @form[:destination_gln].value))
                  }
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
