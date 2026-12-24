defmodule ThamaniDawaWeb.DistributorShipmentLive.Show do
  @moduledoc """
  The shipment review screen: origin/destination/order summary, the mobile
  user holding or submitting it, review warnings, scanned units grouped per
  shipper and product/batch, and — depending on status — approve/reject
  actions, per-unit removal, printable SSCC shipper labels, CSV export, and
  the shipment's activity log.
  """

  use ThamaniDawaWeb, :live_view

  require Logger

  alias ThamaniDawa.Customers
  alias ThamaniDawa.Customers.Customer
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Distributor.{GlnLookup, Shipment}
  alias ThamaniDawa.Distributor.Reports
  alias ThamaniDawa.Distributor.Shipper
  alias ThamaniDawa.GS1Encoder
  alias ThamaniDawaWeb.DistributorShipmentLive.{DispatchModal, Document}
  alias ThamaniDawaWeb.GlnField
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel
  alias ThamaniDawaWeb.SerialisationBalance
  alias ThamaniDawaWeb.SiteScoping

  @address_fields %{
    company: :destination_company,
    address: :destination_address,
    city: :destination_city,
    country: :destination_country,
    contact_name: :destination_contact_name,
    contact_phone: :destination_contact_phone
  }

  def mount(%{"id" => id}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    if connected?(socket), do: Distributor.subscribe(organization_id)

    {:ok,
     socket
     |> SerialisationBalance.assign_defaults()
     |> assign(:problems, [])
     |> assign(:expanded, MapSet.new())
     |> assign(:approving?, false)
     |> assign(:doc, nil)
     |> assign(:viewing_label, nil)
     |> assign(:pallet_pick, MapSet.new())
     |> assign(:palletising?, false)
     |> assign(:approval_confirming?, false)
     |> assign(:ship_confirming?, false)
     |> assign(:serial_shortage?, false)
     |> assign(:rejecting?, false)
     |> assign(:deleting?, false)
     |> assign(:prompt_save_customer, false)
     |> assign(:saving_customer?, false)
     |> assign(:customer_form, nil)
     |> assign(:editing?, false)
     |> assign(:edit_form, nil)
     |> assign(:edit_origins, [])
     |> assign(:edit_origin_locked?, false)
     |> assign(:edit_destination_check, :idle)
     |> assign(:edit_address_mode?, false)
     |> assign(:edit_gs1_api_key, nil)
     |> assign(:edit_address_field_map, @address_fields)
     |> assign(:reject_form, to_form(%{"reason" => ""}, as: :reject))
     |> load(id)}
  end

  # Once labels exist the next job is printing them, so they come first.
  defp shipment_tabs(assigns) do
    label_count = length(assigns.labels) + length(assigns.pallet_labels)
    labels = {"labels", "Labels", label_count}

    rest = [
      {"shippers", "Shippers & SSCCs", assigns.shipper_count},
      {"units", "Units", assigns.unit_count},
      {"route", "Route", 0},
      {"activity", "Activity", length(assigns.shipment.events)}
    ]

    tabs = if label_count > 0, do: [labels | rest], else: rest ++ [labels]

    if assigns.pick_check.has_pick_list,
      do: [{"packing", "Packing list", length(assigns.pick_check.lines)} | tabs],
      else: tabs
  end

  def handle_params(params, _url, socket) do
    section =
      if params["section"] in ~w(packing shippers units route activity labels),
        do: params["section"],
        else: socket.assigns |> shipment_tabs() |> hd() |> elem(0)

    socket =
      socket
      |> assign_return_to(params)
      |> assign(:section, section)
      |> maybe_prompt_save_customer(params)

    {:noreply, assign(socket, :self_path, shipment_section_path(socket.assigns, section))}
  end

  defp shipment_section_path(assigns, section) do
    ~p"/distributor/shipments/#{assigns.shipment.id}?#{Map.put(assigns.return_query, "section", section)}"
  end

  defp maybe_prompt_save_customer(socket, %{"prompt_save_customer" => _}) do
    organization_id = socket.assigns.current_scope.organization_id
    shipment = socket.assigns.shipment

    should_prompt =
      shipment.destination_gln &&
        !Customers.get_by_gln(
          organization_id,
          shipment.destination_gln,
          shipment.origin_site_id
        )

    assign(socket, :prompt_save_customer, should_prompt)
  end

  defp maybe_prompt_save_customer(socket, _params), do: socket

  # Back link: `return_to` when given, else Orders for drafts, submitted
  # and rejected orders, Shipments once approved.
  defp assign_return_to(socket, params) do
    shipment = socket.assigns.shipment
    list = list_path(shipment)
    return_to = ThamaniDawaWeb.ReturnTo.path(params, list)

    return_query =
      if Map.has_key?(params, "return_to"), do: %{"return_to" => return_to}, else: %{}

    socket
    |> assign(:return_to, return_to)
    |> assign(:return_query, return_query)
    |> assign(
      :back_label,
      ThamaniDawaWeb.ReturnTo.label(
        return_to,
        "Back to Shipments"
      )
    )
    |> assign(:self_path, "/distributor/shipments/#{shipment.id}")
  end

  defp list_path(%{is_return: true}), do: "/distributor/returns"
  defp list_path(_shipment), do: "/distributor/shipments"

  defp title_for(%{is_return: true} = shipment, _order?),
    do: "Return #{shipment.order_number || shipment.reference}"

  defp title_for(shipment, true), do: "Order #{shipment.order_number}"
  defp title_for(shipment, false), do: "Order #{shipment.order_number || shipment.reference}"

  defp return_reason_label(nil), do: "no reason"

  defp return_reason_label(reason),
    do: reason |> String.replace("_", " ") |> String.capitalize()

  defp load(socket, id) do
    organization_id = socket.assigns.current_scope.organization_id
    shipment = Distributor.get_shipment!(organization_id, id)
    shipper_count = length(shipment.shippers)

    order? = shipment.status != "approved"

    socket
    |> assign(:shipment, shipment)
    |> assign(:deletable?, Distributor.deletable?(shipment))
    |> assign(:epcis_automatic?, Organizations.epcis_submission_automatic?(organization_id))
    |> assign(:order?, order?)
    |> assign(
      :nav_path,
      if(shipment.is_return, do: "/distributor/returns", else: "/distributor/shipments")
    )
    |> assign(:crumb_parent, if(shipment.is_return, do: "Returns", else: "Shipments"))
    |> assign(
      :page_title,
      title_for(shipment, order?)
    )
    |> assign(:warnings, Reports.shipment_warnings(shipment))
    |> assign(:item_groups, Reports.item_groups(shipment))
    |> assign(:pick_check, Distributor.pick_list_check(shipment))
    |> assign(:labels, Reports.shipper_labels(shipment))
    |> assign(:pallet_labels, Reports.pallet_labels(shipment))
    |> assign(:unit_count, shipment.shippers |> Enum.map(&length(&1.items)) |> Enum.sum())
    |> assign(:shipper_count, shipper_count)
    |> assign(:new_sscc_count, Enum.count(shipment.shippers, &Shipper.needs_new_sscc?/1))
    |> assign(:doc, if(shipment.status == "approved", do: socket.assigns.doc))
    |> then(fn socket ->
      case socket.assigns.viewing_label do
        {_kind, %{id: id}} -> assign(socket, :viewing_label, find_label(socket.assigns, id))
        _ -> socket
      end
    end)
    |> assign_allowance()
  end

  defp assign_allowance(socket) do
    available = SerialisationBalance.available(socket.assigns.balance)

    socket
    |> assign(:remaining_allowance, available)
    |> assign(
      :insufficient_allowance?,
      is_integer(available) and socket.assigns.new_sscc_count > available
    )
  end

  def handle_info({:distributor_shipment, :deleted, shipment_id}, socket) do
    if shipment_id == socket.assigns.shipment.id do
      {:noreply,
       socket
       |> put_flash(:info, "This shipment was deleted.")
       |> push_navigate(to: ~p"/distributor/shipments")}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:distributor_shipment, _event, shipment_id}, socket) do
    if shipment_id == socket.assigns.shipment.id do
      {:noreply, load(socket, shipment_id)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:gln_selected, "edit-destination-gln", party}, socket) do
    check = if party, do: {:matched, party.company, party.address}, else: :idle
    gln = party && party.gln

    form =
      socket.assigns.shipment
      |> Distributor.change_shipment(
        put_locked_edit_origin(
          socket,
          Map.put(socket.assigns.edit_form.params || %{}, "destination_gln", gln)
        )
      )
      |> to_form(as: :shipment)

    {:noreply, assign(socket, edit_destination_check: check, edit_form: form)}
  end

  def handle_event("open_packing_list", _params, socket), do: open_doc(socket, :packing_list)

  def handle_event("open_delivery_note", _params, socket), do: open_doc(socket, :delivery_note)

  def handle_event("close_doc", _params, socket), do: {:noreply, assign(socket, :doc, nil)}

  def handle_event("toggle_pallet_pick", %{"id" => id}, socket) do
    id = String.to_integer(id)
    pick = socket.assigns.pallet_pick

    pick = if MapSet.member?(pick, id), do: MapSet.delete(pick, id), else: MapSet.put(pick, id)
    {:noreply, assign(socket, :pallet_pick, pick)}
  end

  def handle_event("clear_pallet_pick", _params, socket),
    do: {:noreply, assign(socket, :pallet_pick, MapSet.new())}

  def handle_event("palletise", _params, %{assigns: %{palletising?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("palletise", _params, socket) do
    %{current_scope: scope, shipment: shipment, pallet_pick: pick} = socket.assigns

    case Distributor.palletise_approved(
           scope,
           scope.organization_id,
           scope.user,
           shipment.id,
           MapSet.to_list(pick)
         ) do
      {:ok, %{pallet: pallet, reissued: reissued}} ->
        note =
          if reissued == [],
            do: "",
            else:
              " GS1 reissued #{count_phrase(length(reissued), "shipper SSCC")}, so print those shipper labels again."

        {:noreply,
         socket
         |> assign(:pallet_pick, MapSet.new())
         |> load(shipment.id)
         |> put_flash(:info, "Pallet SSCC #{pallet.sscc} issued.#{note}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, palletise_error(reason))}
    end
  end

  def handle_event("view_label", %{"id" => id}, socket) do
    {:noreply, assign(socket, :viewing_label, find_label(socket.assigns, id))}
  end

  def handle_event("close_label", _params, socket),
    do: {:noreply, assign(socket, :viewing_label, nil)}

  def handle_event("confirm_print", _params, socket) do
    {:noreply, push_event(socket, "td:print", %{url: nil})}
  end

  def handle_event("open_edit", _params, %{assigns: %{shipment: %{status: "draft"}}} = socket) do
    organization_id = socket.assigns.current_scope.organization_id
    origins = GlnLookup.search_origin(organization_id, "", 500)
    shipment = socket.assigns.shipment

    site_id = SiteScoping.default_site_id(socket.assigns.current_scope)
    origin_locked? = Enum.any?(origins, &(&1.id == site_id and &1.gln == shipment.origin_gln))

    {:noreply,
     assign(socket,
       editing?: true,
       edit_form: to_form(Distributor.change_shipment(shipment), as: :shipment),
       edit_origins: origins,
       edit_origin_locked?: origin_locked?,
       edit_destination_check: edit_destination_check(shipment),
       edit_address_mode?: Shipment.address_destination?(shipment),
       edit_gs1_api_key: ThamaniDawa.Organizations.gs1_api_key(organization_id)
     )}
  end

  def handle_event("open_edit", _params, socket),
    do: {:noreply, put_flash(socket, :error, "Only draft shipments can be edited.")}

  def handle_event("close_edit", _params, socket),
    do: {:noreply, assign(socket, editing?: false, edit_form: nil)}

  def handle_event("validate_edit", %{"shipment" => attrs}, socket) do
    changeset =
      socket.assigns.shipment
      |> Distributor.change_shipment(put_locked_edit_origin(socket, attrs))
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :edit_form, to_form(changeset, as: :shipment))}
  end

  def handle_event("toggle_edit_address_destination", _params, socket) do
    address_mode? = not socket.assigns.edit_address_mode?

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
        put_locked_edit_origin(socket, Map.merge(socket.assigns.edit_form.params || %{}, attrs))
      )

    {:noreply,
     assign(socket,
       edit_address_mode?: address_mode?,
       edit_destination_check: :idle,
       edit_form: to_form(changeset, as: :shipment)
     )}
  end

  def handle_event("save_edit", %{"shipment" => attrs}, socket) do
    attrs =
      socket
      |> put_locked_edit_origin(attrs)
      |> put_selected_edit_destination(socket)

    cond do
      socket.assigns.edit_address_mode? ->
        update_shipment(socket, Map.put(attrs, "destination_gln", nil))

      not match?({:matched, _, _}, socket.assigns.edit_destination_check) and
          blank_destination?(attrs["destination_gln"]) ->
        {:noreply, put_flash(socket, :error, "Pick a destination before saving.")}

      true ->
        update_shipment(socket, attrs)
    end
  end

  def handle_event("toggle_group", %{"group" => group_id}, socket) do
    expanded = socket.assigns.expanded

    expanded =
      if MapSet.member?(expanded, group_id),
        do: MapSet.delete(expanded, group_id),
        else: MapSet.put(expanded, group_id)

    {:noreply, assign(socket, :expanded, expanded)}
  end

  def handle_event("open_approve", _params, %{assigns: %{approving?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("open_approve", _params, socket),
    do:
      {:noreply,
       socket
       |> assign(approval_confirming?: true)
       |> assign_allowance()
       |> SerialisationBalance.load_async()}

  def handle_event("close_approve", _params, socket),
    do: {:noreply, assign(socket, approval_confirming?: false, serial_shortage?: false)}

  def handle_event("approve", _params, %{assigns: %{approving?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("approve", _params, socket) do
    socket = assign(socket, approving?: true, approval_confirming?: false)
    %{current_scope: scope, shipment: shipment} = socket.assigns

    {:noreply,
     start_async(socket, :approve_shipment, fn ->
       Distributor.approve_shipment(scope, scope.organization_id, scope.user, shipment.id)
     end)}
  end

  def handle_event("open_ship", _params, socket) do
    if LiveAuthorization.can?(socket, :dist_shipment_dispatch),
      do: {:noreply, assign(socket, :ship_confirming?, true)},
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("close_ship", _params, socket),
    do: {:noreply, assign(socket, :ship_confirming?, false)}

  def handle_event("ship", _params, socket) do
    %{current_scope: scope, shipment: shipment} = socket.assigns
    socket = assign(socket, :ship_confirming?, false)

    case Distributor.ship_shipment(scope, scope.organization_id, scope.user, shipment.id) do
      {:ok, shipment} ->
        {:noreply,
         socket
         |> load(shipment.id)
         |> put_flash(
           :info,
           DispatchModal.success_message(socket.assigns.epcis_automatic?)
         )}

      {:error, :already_shipped} ->
        {:noreply,
         socket
         |> put_flash(:info, "This shipment has already been dispatched.")
         |> load(shipment.id)}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        Logger.warning("Distributor ship-out #{shipment.id} failed: #{inspect(reason)}")

        {:noreply,
         socket
         |> put_flash(:error, "Shipment could not be dispatched.")
         |> load(shipment.id)}
    end
  end

  def handle_event("open_reject", _params, %{assigns: %{approving?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("open_reject", _params, socket) do
    {:noreply,
     socket
     |> assign(:rejecting?, true)
     |> assign(:reject_form, to_form(%{"reason" => ""}, as: :reject))}
  end

  def handle_event("open_delete", _params, socket),
    do: {:noreply, assign(socket, :deleting?, true)}

  def handle_event("close_delete", _params, socket),
    do: {:noreply, assign(socket, :deleting?, false)}

  def handle_event("delete_shipment", _params, socket) do
    %{current_scope: scope, shipment: shipment} = socket.assigns

    case Distributor.delete_shipment(scope, scope.organization_id, shipment.id) do
      {:ok, _shipment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Shipment deleted.")
         |> push_navigate(to: ~p"/distributor/shipments")}

      {:error, :already_picking} ->
        {:noreply,
         socket
         |> assign(:deleting?, false)
         |> put_flash(
           :error,
           "Picking has started on this shipment, so it can no longer be deleted."
         )
         |> load(shipment.id)}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:deleting?, false)
         |> put_flash(:error, "Could not delete this shipment.")}
    end
  end

  def handle_event("close_reject", _params, socket) do
    {:noreply, assign(socket, :rejecting?, false)}
  end

  def handle_event("reject", %{"reject" => %{"reason" => reason}}, socket) do
    %{current_scope: scope, shipment: shipment} = socket.assigns

    case Distributor.reject_shipment(
           scope,
           scope.organization_id,
           scope.user,
           shipment.id,
           reason
         ) do
      {:ok, _shipment} ->
        {:noreply,
         socket
         |> assign(:rejecting?, false)
         |> put_flash(:info, "Shipment rejected. Its units are free to be packed again.")
         |> load(shipment.id)}

      {:error, :reason_required} ->
        form =
          to_form(%{"reason" => reason}, as: :reject, errors: [reason: {"Give a reason", []}])

        {:noreply, assign(socket, :reject_form, form)}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:rejecting?, false)
         |> put_flash(:error, error_message(reason))
         |> load(shipment.id)}
    end
  end

  def handle_event("remove_item", %{"id" => item_id}, socket) do
    %{current_scope: scope, shipment: shipment} = socket.assigns

    case Distributor.remove_item(scope, scope.organization_id, scope.user, shipment.id, item_id) do
      {:ok, _shipment} ->
        {:noreply, socket |> put_flash(:info, "Unit removed.") |> load(shipment.id)}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  def handle_event("remove_shipper", %{"id" => shipper_id}, socket) do
    %{current_scope: scope, shipment: shipment} = socket.assigns

    case Distributor.remove_empty_shipper(
           scope,
           scope.organization_id,
           scope.user,
           shipment.id,
           shipper_id
         ) do
      {:ok, _shipment} ->
        {:noreply,
         socket
         |> assign(:pallet_pick, MapSet.new())
         |> put_flash(:info, "Shipper removed.")
         |> load(shipment.id)}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, error_message(reason)) |> load(shipment.id)}
    end
  end

  def handle_event("open_save_customer", _params, socket) do
    shipment = socket.assigns.shipment

    attrs = %{
      "gln" => shipment.destination_gln,
      "name" => shipment.destination_company,
      "address" => shipment.destination_address
    }

    {:noreply,
     socket
     |> assign(:saving_customer?, true)
     |> assign(
       :customer_form,
       to_form(Customers.change_customer(%Customer{}, attrs), as: :customer)
     )}
  end

  def handle_event("close_save_customer", _params, socket) do
    {:noreply, assign(socket, :saving_customer?, false)}
  end

  def handle_event("validate_customer", %{"customer" => params}, socket) do
    changeset =
      %Customer{}
      |> Customers.change_customer(params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, :customer_form, to_form(changeset, as: :customer))}
  end

  def handle_event("save_customer", %{"customer" => params}, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    case Customers.create_customer(
           organization_id,
           params,
           socket.assigns.shipment.origin_site_id
         ) do
      {:ok, customer} ->
        {:noreply,
         socket
         |> assign(:saving_customer?, false)
         |> assign(:prompt_save_customer, false)
         |> put_flash(:info, "#{customer.name} saved as a customer.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :customer_form, to_form(changeset, as: :customer))}
    end
  end

  def handle_async(:serialisation_balance, result, socket),
    do: {:noreply, socket |> SerialisationBalance.assign_result(result) |> assign_allowance()}

  def handle_async(:approve_shipment, result, socket) do
    socket = assign(socket, :approving?, false)
    shipment_id = socket.assigns.shipment.id

    case result do
      {:ok, {:ok, _shipment}} ->
        socket = load(socket, shipment_id)

        {:noreply,
         socket
         |> assign(:problems, [])
         |> put_flash(
           :info,
           "Approved. #{count_phrase(socket.assigns.new_sscc_count, "new SSCC")} issued."
         )}

      {:ok, {:error, {:billing, :insufficient_allowance}}} ->
        {:noreply,
         socket
         |> assign(:serial_shortage?, true)
         |> load(shipment_id)
         |> SerialisationBalance.refresh_async()}

      {:ok, {:already_approved, _shipment}} ->
        {:noreply,
         socket |> put_flash(:info, "This shipment is already approved.") |> load(shipment_id)}

      {:ok, {:error, {:invalid, problems}}} ->
        {:noreply,
         socket
         |> assign(:problems, problems)
         |> put_flash(:error, "This shipment can't be approved yet. See the problems below.")
         |> load(shipment_id)}

      {:ok, {:error, :forbidden}} ->
        LiveAuthorization.deny(socket)

      {:ok, {:error, reason}} ->
        Logger.warning("Distributor approval #{shipment_id} failed: #{inspect(reason)}")
        {:noreply, socket |> put_flash(:error, error_message(reason)) |> load(shipment_id)}

      {:exit, reason} ->
        Logger.warning("Distributor approval #{shipment_id} crashed: #{inspect(reason)}")

        {:noreply, socket |> put_flash(:error, error_message(:unknown)) |> load(shipment_id)}
    end
  end

  @doc false
  def error_message(:missing_gs1_company_prefix),
    do: "Set your GS1 Company Prefix in Settings before approving. It's needed to issue SSCCs."

  def error_message({:gs1, :unconfigured}),
    do: "SSCC issuing is not configured. Contact your platform administrator."

  def error_message({:gs1, :unauthorized}),
    do: "GS1 rejected the API credentials. Contact your platform administrator."

  def error_message({:gs1, :forbidden}),
    do: "This account is not allowed to issue SSCCs at GS1."

  def error_message({:gs1, :unavailable}),
    do: "GS1 could not issue an SSCC just now. Try again in a moment."

  def error_message({:gs1, {:invalid, message}}) when is_binary(message),
    do: "GS1 rejected the SSCC: #{message}"

  def error_message({:gs1, reason}),
    do:
      "GS1 could not issue an SSCC (#{gs1_reason(reason)}). Try again; SSCCs already issued are kept."

  def error_message({:billing, :no_active_plan}),
    do: "You have no active serialisation plan. Set one up at gs1kenya.org/healthcare."

  def error_message({:billing, :insufficient_allowance}),
    do:
      "Not enough serials left to issue SSCCs for every shipper. Top up at gs1kenya.org/healthcare."

  def error_message(:reservation_missing),
    do:
      "Some scanned units no longer hold a reservation. Reject the shipment so it can be resubmitted."

  def error_message(:unknown_unit),
    do: "Every scanned unit must match a received batch before this shipment can be approved."

  def error_message(:insufficient_stock),
    do:
      "A scanned unit's batch no longer has enough remaining stock. Reject the shipment so it can be packed again."

  def error_message({:invalid_state, status}),
    do: "This shipment is #{status} and can't be changed."

  def error_message(:approval_in_progress),
    do: "This shipment is being approved right now. Refresh in a moment."

  def error_message(:already_approved), do: "Approved shipments can't be changed."
  def error_message(:not_found), do: "That item no longer exists."

  def error_message(:shipper_not_empty),
    do: "Only empty shippers can be removed. Remove its units first."

  def error_message(:shipper_has_sscc),
    do: "GS1 already issued this shipper an SSCC, so it can't be removed."

  def error_message({:batch_not_accepted, batches}),
    do:
      "GS1 Kenya won't issue SSCC labels for batch #{Enum.join(batches, ", ")}: batch numbers can only use letters and digits. Take those packs out of the shipment."

  def error_message(_reason), do: "Something went wrong. Please try again."

  defp update_shipment(socket, attrs) do
    %{current_scope: scope, shipment: shipment} = socket.assigns

    case Distributor.update_shipment(scope, scope.organization_id, scope.user, shipment, attrs) do
      {:ok, updated_shipment} ->
        {:noreply,
         socket
         |> assign(editing?: false, edit_form: nil)
         |> put_flash(:info, "Shipment details updated.")
         |> load(updated_shipment.id)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :edit_form, to_form(changeset, as: :shipment))}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, :not_editable} ->
        {:noreply,
         socket
         |> assign(editing?: false, edit_form: nil)
         |> put_flash(:error, "This shipment has already been submitted and can't be edited.")
         |> load(shipment.id)}
    end
  end

  defp edit_destination_check(shipment) do
    if shipment.destination_gln,
      do: {:matched, shipment.destination_company, shipment.destination_address},
      else: :idle
  end

  defp put_locked_edit_origin(
         %{assigns: %{edit_origin_locked?: true, shipment: shipment}},
         attrs
       ),
       do: Map.put(attrs, "origin_gln", shipment.origin_gln)

  defp put_locked_edit_origin(_socket, attrs), do: attrs

  defp put_selected_edit_destination(attrs, socket) do
    case socket.assigns.edit_destination_check do
      {:matched, _company, _address} ->
        Map.put(attrs, "destination_gln", socket.assigns.edit_form[:destination_gln].value)

      _idle ->
        attrs
    end
  end

  defp blank_destination?(gln) when is_binary(gln), do: String.trim(gln) == ""
  defp blank_destination?(nil), do: true
  defp blank_destination?(_value), do: false

  defp gs1_reason(reason) when is_atom(reason),
    do: reason |> to_string() |> String.replace("_", " ")

  defp gs1_reason({:http, status}) when is_integer(status), do: "HTTP #{status}"
  defp gs1_reason(_reason), do: "unexpected response"

  attr :caption, :string, required: true
  attr :value, :any, required: true
  attr :align, :string, default: "left"

  defp label_field(assigns) do
    ~H"""
    <div class={[@align == "right" && "text-right"]}>
      <p class="text-[11px] font-normal leading-none">{@caption}</p>

      <p class="mt-1 text-[15px] font-bold leading-tight [overflow-wrap:anywhere]">{@value}</p>
    </div>
    """
  end

  defp shipment_badge(assigns) do
    {tone, label} =
      case {assigns.status, assigns[:shipped_at]} do
        {"draft", _} -> {"neutral", "Draft"}
        {"submitted", _} -> {"warning", "Submitted"}
        {"approved", nil} -> {"info", "Awaiting dispatch"}
        {"approved", _} -> {"success", "Dispatched"}
        {"rejected", _} -> {"danger", "Rejected"}
        {other, _} -> {"neutral", Phoenix.Naming.humanize(other)}
      end

    assigns = assign(assigns, tone: tone, label: label)

    ~H"""
    <.td_badge tone={@tone} label={@label} />
    """
  end

  defp header_sub(%{status: "approved", shipped_at: %DateTime{}} = s),
    do:
      "Order #{s.order_number} · Dispatched by #{user_name(s.shipped_by)} on #{date_time(s.shipped_at)} EAT"

  defp header_sub(%{status: "approved"} = s),
    do:
      "Order #{s.order_number} · Approved by #{user_name(s.approved_by)} on #{date_time(s.approved_at)} EAT"

  defp header_sub(%{status: "rejected"} = s),
    do:
      "Order #{s.order_number || s.reference} · Rejected by #{user_name(s.rejected_by)} on #{date_time(s.rejected_at)} EAT"

  defp header_sub(%{status: "submitted"} = s),
    do:
      "Order #{s.order_number || s.reference} · Submitted by #{submitter(s)} on #{date_time(s.submitted_at)} EAT"

  defp header_sub(s),
    do:
      "Order #{s.order_number || s.reference} · Created by #{user_name(s.created_by)} on #{date_time(s.inserted_at)} EAT"

  defp submitter(%{submitted_by: %{name: name}}) when is_binary(name), do: name

  defp submitter(shipment) do
    shipment.events
    |> Enum.filter(&(&1.event == "submitted"))
    |> List.last()
    |> case do
      %{user: %{} = user} -> user_name(user)
      %{mobile_user: %{name: name}} when is_binary(name) -> name
      _none -> "the mobile team"
    end
  end

  defp shipper_tree(shipment) do
    {children, top} = Enum.split_with(shipment.shippers, & &1.parent_shipper_id)

    Enum.flat_map(top, fn unit ->
      [
        {unit, false}
        | for(child <- children, child.parent_shipper_id == unit.id, do: {child, true})
      ]
    end)
  end

  defp unit_breakdown(shipment) do
    pallets = Enum.count(shipment.shippers, &(&1.kind in ["new_pallet", "existing_pallet"]))
    shippers = length(shipment.shippers) - pallets

    [pallets > 0 && count_phrase(pallets, "pallet"), count_phrase(shippers, "shipper")]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  defp pallet_children(shipment, pallet),
    do: Enum.filter(shipment.shippers, &(&1.parent_shipper_id == pallet.id))

  defp tree_units(shipment, %{kind: "new_pallet"} = pallet),
    do: shipment |> pallet_children(pallet) |> Enum.map(&length(&1.items)) |> Enum.sum()

  defp tree_units(_shipment, shipper), do: length(shipper.items)

  defp peek_subtitle(shipment, %{kind: "new_pallet"} = pallet) do
    children = pallet_children(shipment, pallet)

    "#{count_phrase(length(children), "shipper")} · #{count_phrase(tree_units(shipment, pallet), "unit")} inside"
  end

  defp peek_subtitle(_shipment, shipper), do: shipper_product(shipper)

  defp parent_name(shipment, %{parent_shipper_id: id}) when is_integer(id) do
    case Enum.find(shipment.shippers, &(&1.id == id)) do
      %{name: name} when is_binary(name) and name != "" -> name
      %{} -> "its pallet"
      nil -> nil
    end
  end

  defp parent_name(_shipment, _shipper), do: nil

  defp user_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp user_name(%{email: email}) when is_binary(email), do: email
  defp user_name(_user), do: "an administrator"

  defp packed_by(%{submitted_by: %{name: name}}), do: name
  defp packed_by(%{assigned_to: %{name: name}}), do: name

  defp packed_by(%{events: events}) when is_list(events) do
    events
    |> Enum.filter(&(&1.event == "submitted"))
    |> Enum.sort_by(& &1.id)
    |> List.last()
    |> case do
      %{user: %{name: name}} when is_binary(name) and name != "" -> name
      _ -> "Not started"
    end
  end

  defp shipper_items_field(shipper, field) do
    shipper.items |> Enum.map(&Map.get(&1, field)) |> Enum.reject(&is_nil/1) |> Enum.uniq()
  end

  defp shipper_product(shipper) do
    case shipper.product_name || List.first(shipper_items_field(shipper, :product_name)) do
      nil ->
        if shipper.items == [], do: "Empty", else: "Unverified product"

      name ->
        if length(shipper_items_field(shipper, :gtin)) > 1, do: "#{name} and more", else: name
    end
  end

  defp shipper_batch(shipper) do
    case shipper.batch || shipper_items_field(shipper, :batch) do
      batch when is_binary(batch) -> batch
      [] -> "—"
      [one] -> one
      many -> "#{number(length(many))} batches"
    end
  end

  defp shipper_gtin(shipper) do
    case shipper.gtin || shipper_items_field(shipper, :gtin) do
      gtin when is_binary(gtin) -> gtin
      [] -> "—"
      [one] -> one
      _many -> "Mixed"
    end
  end

  defp shipper_expiry(shipper) do
    shipper.expiry_date ||
      shipper.items
      |> Enum.map(& &1.expiry_date)
      |> Enum.reject(&is_nil/1)
      |> Enum.min(Date, fn -> nil end)
  end

  defp count_phrase(1, word), do: "1 #{word}"
  defp count_phrase(count, word), do: "#{number(count)} #{word}s"

  defp label_gs1_date(nil), do: "—"
  defp label_gs1_date(%Date{} = date), do: Calendar.strftime(date, "%y%m%d")

  # A batch or order number GS1 can't encode (a space, say) would blank the
  # whole barcode. It stays in the printed fields above and is left out here.
  defp label_ai_pairs(label) do
    [
      {"00", label.sscc},
      {"02", not label.mixed && label.gtin},
      {"10", not label.mixed && GS1Encoder.encodable(label.batch)},
      {"17",
       not label.mixed && label.expiry_date && Calendar.strftime(label.expiry_date, "%y%m%d")},
      {"11",
       not label.mixed && label.production_date &&
         Calendar.strftime(label.production_date, "%y%m%d")},
      {"37", not label.mixed && label.unit_count},
      {"400", GS1Encoder.encodable(label.order_number)}
    ]
    |> Enum.filter(fn {_ai, value} -> value not in [nil, false, ""] end)
  end

  defp palletise_error(:no_shippers), do: "Tick the shippers to put on the pallet first."

  defp palletise_error(:invalid_shipper),
    do: "Only shippers with an SSCC that are not already on a pallet can be palletised."

  defp palletise_error(:already_shipped), do: "This shipment has already been dispatched."
  defp palletise_error(:not_approved), do: "Approve the shipment first."
  defp palletise_error({:billing, _}), do: "Not enough SSCC allowance left for a pallet SSCC."

  defp palletise_error({:gs1, {:invalid, message}}) when is_binary(message),
    do: "GS1 would not issue the pallet SSCC: #{message}"

  defp palletise_error({:gs1, reason}),
    do: "GS1 would not issue the pallet SSCC (#{gs1_reason(reason)}). Try again."

  defp palletise_error(_reason), do: "The pallet could not be created."

  defp can_palletise?(%{status: "approved", shipped_at: nil}), do: true
  defp can_palletise?(_shipment), do: false

  defp removable_shipper?(shipment, shipper),
    do: is_nil(shipper.sscc) and Distributor.empty_shipper?(shipment, shipper)

  defp palletisable?(shipper),
    do:
      shipper.kind in ["new_shipper", "existing_shipper"] and is_nil(shipper.parent_shipper_id) and
        shipper.sscc != nil

  defp find_label(assigns, id) do
    id = to_string(id)

    Enum.find_value(assigns.pallet_labels, fn label ->
      if to_string(label.id) == id, do: {:pallet, label}
    end) ||
      Enum.find_value(assigns.labels, fn label ->
        if to_string(label.id) == id, do: {:shipper, label}
      end)
  end

  defp label_viewable?(assigns, shipper),
    do: shipper.sscc != nil and find_label(assigns, shipper.id) != nil

  defp label_gs1_text(label) do
    label |> label_ai_pairs() |> Enum.map_join(fn {ai, value} -> "(#{ai})#{value}" end)
  end

  defp labels_subtitle(pallets, shippers) do
    [
      pallets != [] && count_phrase(length(pallets), "pallet label"),
      shippers != [] && count_phrase(length(shippers), "shipper label")
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  defp pallet_inside(%{shipper_count: count, unit_count: units}) when count > 0 do
    "#{count_phrase(count, "shipper")} · #{count_phrase(units, "unit")} inside"
  end

  defp pallet_inside(label), do: "#{count_phrase(label.unit_count, "unit")} inside"

  defp pallet_print_target(%{shippers: [_ | _]} = label),
    do: "#dist-pallet-label-content-#{label.id}"

  defp pallet_print_target(label), do: "#sscc-label-content-#{label.id}"

  defp download_fields(%{shippers: [_ | _]} = label), do: pallet_download_fields(label)
  defp download_fields(label), do: shipper_download_fields(label)

  defp shipper_download_fields(label) do
    %{
      sscc: label.sscc,
      gs1: label_gs1_text(label),
      quantity: label.unit_count,
      gtin: if(label.mixed, do: "Mixed", else: label.gtin),
      expiry: if(label.mixed, do: nil, else: short_date(label.expiry_date)),
      batch: if(label.mixed, do: nil, else: label.batch),
      production: if(label.mixed, do: nil, else: short_date(label.production_date)),
      material: label.material_description || label.product_name,
      order_number: label.order_number,
      from_company: label.ship_from.company,
      from_address: label.ship_from.address,
      to_company: label.ship_to.company,
      to_address: label.ship_to.address,
      to_po_box: label.ship_to.po_box
    }
  end

  defp pallet_download_fields(label) do
    meta = label |> pallet_sheet() |> PalletLabel.label()

    %{
      kind: "pallet",
      sscc: label.sscc,
      gs1: pallet_gs1_text(label.sscc, meta),
      quantity: meta.shipper_count,
      gtin: meta.content,
      expiry: present_ai(meta.expiry),
      batch: present_ai(meta.batch),
      production: present_ai(meta.production),
      material: pallet_material(label),
      order_number: label.order_number,
      from_company: label.ship_from.company,
      from_address: label.ship_from.address,
      to_company: label.ship_to.company,
      to_address: label.ship_to.address,
      to_po_box: label.ship_to.po_box
    }
  end

  defp pallet_sheet(label) do
    %{
      id: label.id,
      code: label.sscc,
      order_number: label.order_number,
      from_company_name: label.ship_from.company,
      from_address: label.ship_from.address,
      from_gln: label.ship_from.gln,
      to_company_name: label.ship_to.company,
      to_address: label.ship_to.address,
      to_gln: label.ship_to.gln,
      shipper_ssccs:
        Enum.map(label.shippers, fn shipper ->
          %{
            gtin: shipper.gtin,
            batch: shipper.batch,
            expiry_date: shipper.expiry_date,
            production_date: shipper.production_date
          }
        end)
    }
  end

  defp pallet_material(label) do
    case label.shippers |> Enum.map(& &1.product_name) |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [name] -> name
      [] -> label.name
      _many -> "Mixed"
    end
  end

  defp pallet_gs1_text(code, %{single?: true} = meta) do
    [
      {"00", code},
      {"01", meta.gtin14},
      {"10", meta.batch |> present_ai() |> GS1Encoder.encodable()},
      {"17", present_ai(meta.expiry)},
      {"11", present_ai(meta.production)},
      {"37", meta.shipper_count && to_string(meta.shipper_count)},
      {"400", GS1Encoder.encodable(meta.order_number)}
    ]
    |> ai_text()
  end

  defp pallet_gs1_text(code, meta) do
    [{"00", code}, {"400", GS1Encoder.encodable(meta.order_number)}] |> ai_text()
  end

  defp ai_text(pairs) do
    pairs
    |> Enum.reject(fn {_ai, value} -> value in [nil, "", "—"] end)
    |> Enum.map_join(fn {ai, value} -> "(#{ai})#{value}" end)
  end

  defp present_ai(nil), do: nil
  defp present_ai("—"), do: nil
  defp present_ai(value), do: value

  attr :label, :map, required: true
  attr :id_prefix, :string, default: "sscc"

  defp shipper_sheet(assigns) do
    ~H"""
    <div
      id={"#{@id_prefix}-label-content-#{@label.id}"}
      class="printable-sscc-label box-border flex h-[6in] w-[4in] flex-col overflow-hidden border-2 border-black bg-white text-black"
      style="font-family: Arial, Helvetica, sans-serif"
    >
      <div class="grid grid-cols-2 border-b-2 border-black">
        <div class="border-r-2 border-black px-2.5 py-2.5">
          <p class="text-[15px] font-bold leading-tight">From Address</p>
          <p class="mt-1 text-[13px] leading-snug">{@label.ship_from.company}</p>
          <p class="text-[13px] leading-snug">{@label.ship_from.address}</p>
          <p :if={@label.ship_from.gln} class="text-[13px] leading-snug">
            GLN {@label.ship_from.gln}
          </p>
        </div>
        <div class="px-2.5 py-2.5">
          <p class="text-[15px] font-bold leading-tight">To Address</p>
          <p class="mt-1 text-[13px] leading-snug">{@label.ship_to.company}</p>
          <p class="text-[13px] leading-snug">{@label.ship_to.address}</p>
          <p :if={@label.ship_to.po_box} class="text-[13px] leading-snug">{@label.ship_to.po_box}</p>
          <p :if={@label.ship_to.gln} class="text-[13px] leading-snug">
            GLN {@label.ship_to.gln}
          </p>
        </div>
      </div>
      <div class="flex min-h-0 flex-1 flex-col px-2.5 py-3">
        <div class="grid grid-cols-2 gap-x-4 gap-y-3.5">
          <.label_field caption="SSCC" value={@label.sscc} />
          <.label_field caption="QUANTITY" value={@label.unit_count} align="right" />
          <.label_field
            caption="CONTENT"
            value={if(@label.mixed, do: "Mixed", else: @label.gtin)}
          />
          <.label_field
            caption="EXPIRY"
            value={if(@label.mixed, do: "—", else: label_gs1_date(@label.expiry_date))}
            align="right"
          />
          <.label_field
            caption="BATCH/LOT"
            value={if(@label.mixed, do: "—", else: @label.batch)}
          />
          <.label_field
            caption="PROD DATE"
            value={if(@label.mixed, do: "—", else: label_gs1_date(@label.production_date))}
            align="right"
          />
          <.label_field
            caption="MATERIAL DESCRIPTION"
            value={@label.material_description || @label.product_name || "—"}
          />
          <.label_field caption="ORDER NUMBER" value={@label.order_number} align="right" />
        </div>
        <div class="mt-auto border-t-2 border-black pt-3">
          <div class="flex items-start gap-3">
            <canvas
              id={"#{@id_prefix}-barcode-#{@label.id}"}
              phx-hook="DataMatrix"
              phx-update="ignore"
              data-gs1-text={label_gs1_text(@label)}
              class="size-[1.35in] shrink-0"
            ></canvas>
            <p class="pt-0.5 text-[11px] leading-[1.45] text-black">
              <span :for={{ai, value} <- label_ai_pairs(@label)} class="block">
                ({ai}) {value}
              </span>
            </p>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :fields, :map, required: true

  defp svg_download(assigns) do
    ~H"""
    <.td_button
      id={@id}
      type="button"
      glyph="download-simple"
      label="Download SVG"
      tip="Download this label as an SVG file"
      phx-hook="LabelSvgDownload"
      data-role="download-label-svg"
      data-sscc={@fields.sscc}
      data-kind={@fields[:kind]}
      data-gs1-text={@fields.gs1}
      data-quantity={@fields.quantity}
      data-gtin={@fields.gtin}
      data-expiry={@fields.expiry}
      data-batch={@fields.batch}
      data-production={@fields.production}
      data-material-description={@fields.material}
      data-order-number={@fields.order_number}
      data-from-company={@fields.from_company}
      data-from-address={@fields.from_address}
      data-to-company={@fields.to_company}
      data-to-address={@fields.to_address}
      data-to-po-box={@fields.to_po_box}
    />
    """
  end

  defp gs1_text(item) do
    [
      "(01)",
      item.gtin,
      item.production_date && "(11)" <> Calendar.strftime(item.production_date, "%y%m%d"),
      item.expiry_date && "(17)" <> Calendar.strftime(item.expiry_date, "%y%m%d"),
      item.batch && "(10)" <> item.batch,
      "(21)",
      item.serial
    ]
    |> Enum.filter(& &1)
    |> Enum.join()
  end

  defp event_label("created"), do: "Created"
  defp event_label("updated"), do: "Updated"
  defp event_label("selected"), do: "Claimed on the mobile app"
  defp event_label("released"), do: "Released on the mobile app"
  defp event_label("submitted"), do: "Submitted for approval"
  defp event_label("approved"), do: "Approved · SSCCs issued"
  defp event_label("shipped"), do: "Dispatched · reported to PPB"
  defp event_label("rejected"), do: "Rejected"
  defp event_label("reopened"), do: "Reopened as a draft"
  defp event_label("item_removed"), do: "Unit removed"
  defp event_label("shipper_removed"), do: "Shipper removed"
  defp event_label("palletised"), do: "Palletised · pallet SSCC issued"
  defp event_label(event), do: Phoenix.Naming.humanize(event)

  defp actor(%{user: %{name: name}}), do: name
  defp actor(%{mobile_user: %{name: name}}), do: "#{name} (mobile)"
  defp actor(_event), do: "System"

  defp customer_type_icon(:pharmacy), do: "hero-building-storefront"
  defp customer_type_icon(:wholesaler), do: "hero-truck"
  defp customer_type_icon(:hospital), do: "hero-building-office-2"
  defp customer_type_icon(:other), do: "hero-tag"

  defp customer_type_description(:pharmacy), do: "Retail or chain pharmacy"
  defp customer_type_description(:wholesaler), do: "Buys in bulk to resell to others"
  defp customer_type_description(:hospital), do: "Hospital, clinic, lab, or health center"
  defp customer_type_description(:other), do: "Another type of customer"

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@nav_path}
      crumb_parent={@crumb_parent}
      crumb={@shipment.order_number || @shipment.reference}
    >
      <div class="no-print td-recipe td-list-page td-detail-page" id="distributor-shipment-detail">
        <.td_back_link id="shipment-back" to={@return_to} label={@back_label} />
        <header class="td-idh">
          <div class="td-idh-text">
            <h1 class="td-idh-title">
              <span>{title_for(@shipment, @order?)}</span>
              <.shipment_badge status={@shipment.status} shipped_at={@shipment.shipped_at} />
              <.td_badge
                :if={@shipment.is_return}
                tone="neutral"
                label={"Return · #{return_reason_label(@shipment.return_reason)}"}
              />
            </h1>

            <p class="td-idh-sub">{header_sub(@shipment)}</p>
          </div>

          <div class="td-idh-actions">
            <.td_button
              :if={@shipment.status == "draft" and is_nil(@shipment.assigned_mobile_user_id)}
              id="pack-distributor-shipment"
              variant="primary"
              glyph="package"
              label={if @unit_count > 0, do: "Continue packing", else: "Pack here"}
              navigate={
                if @unit_count > 0,
                  do: ~p"/distributor/shipments/#{@shipment.id}/pack?#{%{tab: "pack"}}",
                  else: ~p"/distributor/shipments/#{@shipment.id}/pack"
              }
            />
            <.td_button
              :if={@deletable?}
              id="delete-distributor-shipment"
              variant="danger"
              glyph="trash"
              label="Delete"
              phx-click="open_delete"
            />
            <.td_confirm
              :if={@deleting?}
              id="delete-shipment-confirm"
              title="Delete this shipment?"
              body="Nothing has been picked for it yet. This removes the draft for good and cannot be undone."
              confirm="Delete shipment"
              confirm_id="confirm-delete-shipment"
              confirm_click="delete_shipment"
              on_cancel={JS.push("close_delete")}
            />
            <.td_button
              :if={@shipment.status == "draft"}
              id="edit-distributor-shipment"
              glyph="pencil-simple"
              label="Edit details"
              phx-click="open_edit"
            />
            <.td_button
              :if={@shipment.status in ["draft", "submitted"] and @unit_count > 0}
              id="export-distributor-shipment"
              glyph="download-simple"
              label="Export CSV"
              href={~p"/distributor/shipments/#{@shipment.id}/export"}
            />
            <.td_button
              :if={@shipment.status == "approved"}
              id="packing-list"
              glyph="list-checks"
              label="Packing list"
              phx-click="open_packing_list"
            />
            <.td_button
              :if={@shipment.status == "approved"}
              id="delivery-note"
              glyph="file-text"
              label="Delivery note"
              phx-click="open_delivery_note"
            />
            <.td_button
              :if={Shipment.awaiting_ship_out?(@shipment)}
              id="ship-distributor-shipment"
              variant="primary"
              glyph="truck"
              label="Dispatch"
              phx-click="open_ship"
            />
            <.td_button
              :if={@shipment.status == "submitted"}
              id="reject-distributor-shipment"
              variant="danger"
              label="Reject"
              phx-click="open_reject"
              disabled={@approving?}
            />
            <.td_button
              :if={@shipment.status == "submitted"}
              id="approve-distributor-shipment"
              variant="primary"
              glyph={if @approving?, do: "spinner-gap", else: "seal-check"}
              label={if @approving?, do: "Approving…", else: "Approve and issue SSCCs"}
              phx-click="open_approve"
              disabled={@approving?}
            />
          </div>
        </header>

        <nav
          id="distributor-shipment-sections"
          class="td-tabs overflow-x-auto"
          aria-label="Shipment sections"
        >
          <.td_tab
            :for={{section, label, count} <- shipment_tabs(assigns)}
            id={"shipment-tab-#{section}"}
            label={label}
            count={count}
            active={@section == section}
            aria-current={@section == section && "page"}
            aria-controls={"shipment-#{section}-panel"}
            patch={shipment_section_path(assigns, section)}
          />
        </nav>

        <div class="td-pad td-stack">
          <div :if={@approving?} id="approving-banner" class="td-ban is-info" role="status">
            <.td_icon name="spinner-gap" class="size-4 animate-spin" />
            <span>
              Issuing SSCCs with GS1 Kenya. This can take a few seconds per unit; keep this page open.
            </span>
          </div>

          <div :if={@shipment.status == "draft"} id="draft-banner" class="td-ban is-info">
            <.td_icon name="info" />
            <span :if={@unit_count == 0}>
              Pack it here, or let your mobile team pick it up. It moves to Submitted when packing
              is finished, then you can approve it.
            </span>
            <span :if={@unit_count > 0 and is_nil(@shipment.assigned_mobile_user_id)}>
              Packing has started: {count_phrase(@unit_count, "unit")} picked so far. Continue packing
              to add more or arrange pallets, then submit it for approval.
            </span>
            <span :if={@unit_count > 0 and @shipment.assigned_mobile_user_id}>
              A mobile user is packing this shipment. It moves to Submitted when they finish.
            </span>
          </div>

          <div
            :if={Shipment.awaiting_ship_out?(@shipment)}
            id="awaiting-ship-banner"
            class="td-ban is-info"
          >
            <.td_icon name="truck" />
            <span>
              {count_phrase(@new_sscc_count, "new SSCC")} issued. Print the labels and the delivery note,
              then dispatch it when it leaves {@shipment.origin_company || "the site"}. Nothing
              is reported to PPB until then.
            </span>
          </div>

          <div
            :if={@shipment.status == "approved" and @shipment.shipped_at}
            id="approved-banner"
            class="td-ban is-success"
          >
            <.td_icon name="check-circle" />
            <span>
              Dispatched. The shipping event is {DispatchModal.event_status(@epcis_automatic?)} PPB.
            </span>
          </div>

          <div
            :if={@shipment.status == "rejected"}
            id="distributor-rejection-reason"
            class="td-ban is-danger"
          >
            <.td_icon name="x-circle" />
            <span>
              <b>Reason sent to {(@shipment.submitted_by && @shipment.submitted_by.name) ||
                "the packer"}:</b> {@shipment.rejection_reason}
              <span class="td-note">The packer can reopen it as a draft on the mobile app, fix it, and submit it again.</span>
            </span>
          </div>

          <div :if={@problems != []} id="distributor-approval-problems" class="td-ban is-danger">
            <.td_icon name="warning-circle" />
            <span>
              <b>Can't approve yet</b>
              <span :for={problem <- @problems} class="block">{problem.message}</span>
            </span>
          </div>

          <div :if={@warnings != []} id="distributor-shipment-warnings" class="td-stack">
            <div :for={warning <- @warnings} id={"warning-#{warning.code}"} class="td-ban is-warning">
              <.td_icon name="warning" />
              <span><b>{number(warning.count)}</b> {warning.message}</span>
            </div>
          </div>

          <div :if={@prompt_save_customer} id="save-customer-prompt" class="td-ban is-info">
            <.td_icon name="address-book" />
            <span class="flex-1">
              <b>{@shipment.destination_company}</b>
              <span class="block">Save this destination as a customer for faster ordering next time.</span>
            </span>

            <.td_button
              variant="primary"
              glyph="plus"
              label="Add customer"
              phx-click="open_save_customer"
            />
          </div>

          <div
            :if={@pick_check.has_pick_list}
            id="shipment-packing-panel"
            hidden={@section != "packing"}
            class={["space-y-4", @section != "packing" && "hidden"]}
          >
            <.pick_list_progress id="shipment-pick-list" check={@pick_check} />
            <.packing_plan id="shipment-packing-plan" check={@pick_check} />
          </div>

          <div
            id="shipment-route-panel"
            hidden={@section != "route"}
            class={[@section != "route" && "hidden"]}
          >
            <section class="td-card" id="shipment-route-card">
              <div class="td-receive-route is-flush" id="shipment-route">
                <div class="td-receive-party">
                  <span class="td-receive-party-icon is-destination"><.td_icon name="warehouse" /></span>
                  <div>
                    <span>Ship from</span> <strong>{@shipment.origin_company || "—"}</strong>
                    <small :if={@shipment.origin_gln} class="td-mono">GLN {@shipment.origin_gln}</small>
                    <small :if={@shipment.origin_address not in [nil, ""]}>{@shipment.origin_address}</small>
                  </div>
                </div>

                <span class="td-receive-route-arrow" aria-hidden="true"><.td_icon name="arrow-right" /></span>
                <div class="td-receive-party">
                  <span class="td-receive-party-icon">
                    <.td_icon name={if @shipment.is_return, do: "factory", else: "storefront"} />
                  </span>

                  <div>
                    <span>
                      Ship to · {if @shipment.is_return, do: "Supplier", else: "Customer"}
                    </span>
                    <strong>{@shipment.destination_company || "—"}</strong>
                    <small :if={@shipment.destination_gln} class="td-mono">
                      GLN {@shipment.destination_gln}
                    </small>

                    <small :if={!@shipment.destination_gln and destination_place(@shipment) != ""}>
                      {destination_place(@shipment)}
                    </small>
                  </div>
                </div>
              </div>

              <div class="td-receive-glance is-3" id="shipment-glance">
                <div :if={@order?}>
                  <span>Packed by</span> <strong class="is-text">{packed_by(@shipment)}</strong>
                </div>

                <div :if={!@order?}>
                  <span>Order</span> <strong class="is-text">{@shipment.order_number}</strong>
                </div>

                <div>
                  <span>{if @order?, do: "Shippers", else: "SSCCs"}</span>
                  <strong>{number(@shipper_count)}</strong>
                </div>

                <div>
                  <span>Units</span> <strong>{number(@unit_count)}</strong>
                </div>
              </div>
            </section>
          </div>

          <div class="contents">
            <div
              id="shipment-shippers-panel"
              hidden={@section != "shippers"}
              class={[@section != "shippers" && "hidden"]}
            >
              <div class="td-card" id="distributor-shippers">
                <.td_card_header
                  title={if @order?, do: "Shippers", else: "Shippers and SSCCs"}
                  subtitle={
                    if @order?,
                      do:
                        "#{unit_breakdown(@shipment)} · #{count_phrase(@unit_count, "unit")} packed",
                      else: "Hover an SSCC to preview it, or open its label to print it."
                  }
                />
                <.td_empty
                  :if={@shipment.shippers == []}
                  id="shippers-empty"
                  icon="package"
                  title="Ready for the first scan"
                  hint={
                  "Open order #{@shipment.order_number} in the mobile app and scan a shipper. Packed shippers will appear here."
                }
                />
                <div
                  :if={can_palletise?(@shipment) and @shipment.shippers != []}
                  id="palletise-bar"
                  class="flex flex-wrap items-center gap-2 border-b border-td-hairline px-4 py-3"
                >
                  <%= if MapSet.size(@pallet_pick) == 0 do %>
                    <span class="td-note">
                      Tick shippers to put them on a pallet. GS1 issues the pallet its own SSCC.
                    </span>
                  <% else %>
                    <span class="td-note">
                      {count_phrase(MapSet.size(@pallet_pick), "shipper")} selected
                    </span>
                    <.td_button
                      id="palletise-clear"
                      type="button"
                      label="Clear"
                      phx-click="clear_pallet_pick"
                    />
                    <.td_button
                      id="palletise-submit"
                      type="button"
                      variant="primary"
                      glyph="stack"
                      label="Put on new pallet"
                      phx-click="palletise"
                      phx-disable-with="Issuing pallet SSCC…"
                    />
                  <% end %>
                </div>
                <table
                  :if={@shipment.shippers != []}
                  class="td-rows"
                  id="shipment-shippers-table"
                >
                  <thead>
                    <tr>
                      <th :if={can_palletise?(@shipment)} class="w-10"></th>
                      <th>{if @order?, do: "Shipper", else: "SSCC"}</th>

                      <th>Product</th>

                      <th>Batch</th>

                      <th class="is-num">Units</th>

                      <th>Expiry</th>

                      <th :if={not @order?}>SSCC label</th>

                      <th :if={@shipment.status != "approved"}></th>
                    </tr>
                  </thead>

                  <tbody>
                    <tr
                      :for={{shipper, nested?} <- shipper_tree(@shipment)}
                      id={"shipper-row-#{shipper.id}"}
                      class={[shipper.kind == "new_pallet" && "bg-td-wash"]}
                    >
                      <td :if={can_palletise?(@shipment)}>
                        <input
                          :if={palletisable?(shipper)}
                          id={"pallet-pick-#{shipper.id}"}
                          type="checkbox"
                          class="size-4 cursor-pointer accent-thamani-forest"
                          checked={MapSet.member?(@pallet_pick, shipper.id)}
                          phx-click="toggle_pallet_pick"
                          phx-value-id={shipper.id}
                          aria-label={"Put #{shipper.sscc} on a pallet"}
                        />
                      </td>
                      <td class={[nested? && "pl-8"]}>
                        <span :if={nested?} class="td-note">↳</span>
                        <%= if shipper.sscc do %>
                          <.td_pid id={"sscc-#{shipper.id}"} label={shipper.sscc} mono>
                            <:peek>
                              <.td_peek
                                kind="SSCC"
                                icon="package"
                                title={shipper.sscc}
                                mono
                                subtitle={peek_subtitle(@shipment, shipper)}
                              >
                                <:row label="Batch" mono>{shipper_batch(shipper)}</:row>

                                <:row label="GTIN" mono>{shipper_gtin(shipper)}</:row>

                                <:row label="Expiry">{short_date(shipper_expiry(shipper))}</:row>

                                <:row label="Order">
                                  {@shipment.order_number || @shipment.reference}
                                </:row>

                                <:row label="Units">{number(tree_units(@shipment, shipper))}</:row>

                                <:row :if={shipper.sscc_assigned_at} label="Issued">
                                  {date_time(shipper.sscc_assigned_at)} EAT
                                </:row>
                              </.td_peek>
                            </:peek>
                          </.td_pid>
                        <% else %>
                          {shipper.name || "Shipper #{shipper.sequence}"}
                        <% end %>
                      </td>

                      <%= if shipper.kind == "new_pallet" do %>
                        <td class="td-note">
                          Pallet · {count_phrase(
                            length(pallet_children(@shipment, shipper)),
                            "shipper"
                          )}
                        </td>
                        <td></td>
                        <td class="is-num">{number(tree_units(@shipment, shipper))}</td>
                        <td></td>
                      <% else %>
                        <td>{shipper_product(shipper)}</td>

                        <td><span class="td-mono">{shipper_batch(shipper)}</span></td>

                        <td class="is-num">{number(length(shipper.items))}</td>

                        <td>{short_date(shipper_expiry(shipper))}</td>
                      <% end %>

                      <td :if={not @order?} id={"shipper-gs1-#{shipper.id}"}>
                        <.td_button
                          :if={label_viewable?(assigns, shipper)}
                          id={"view-label-#{shipper.id}"}
                          type="button"
                          glyph="printer"
                          label="View & print"
                          phx-click="view_label"
                          phx-value-id={shipper.id}
                        />
                      </td>

                      <td :if={@shipment.status != "approved"} class="td-row-actions">
                        <.td_button
                          :if={removable_shipper?(@shipment, shipper)}
                          id={"remove-shipper-#{shipper.id}"}
                          type="button"
                          variant="danger"
                          label="Remove"
                          phx-click="remove_shipper"
                          phx-value-id={shipper.id}
                          data-confirm={"Remove #{shipper.name || "Shipper #{shipper.sequence}"} from this order?"}
                        />
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>

            <div
              id="shipment-activity-panel"
              hidden={@section != "activity"}
              class={[@section != "activity" && "hidden"]}
            >
              <div class="td-card" id="distributor-shipment-activity">
                <.td_card_header title="Activity" subtitle="Times in EAT" />
                <p :if={@shipment.events == []} class="td-empty-inline td-note">No activity yet.</p>

                <ol :if={@shipment.events != []} class="td-list">
                  <li :for={event <- @shipment.events} class="td-li">
                    <.td_orb seed={actor(event)} size={24} />
                    <div class="td-li-g">
                      <b>{event_label(event.event)}</b>
                      <span>{actor(event)} · {date_time(event.inserted_at)}</span>
                      <span :if={event.details["reason"]} class="td-note">“{event.details["reason"]}”</span>
                    </div>
                  </li>
                </ol>
              </div>
            </div>
          </div>
        </div>

        <.modal
          :if={@saving_customer?}
          id="save-customer-modal"
          show
          on_cancel={JS.push("close_save_customer")}
        >
          <h2 class="mb-4 text-2xl font-medium tracking-tight text-thamani-forest">
            Add customer
          </h2>

          <.form
            for={@customer_form}
            id="save-customer-form"
            phx-change="validate_customer"
            phx-submit="save_customer"
          >
            <input type="hidden" name="customer[gln]" value={@customer_form[:gln].value} />
            <div class="mb-6 space-y-4">
              <.input field={@customer_form[:name]} label="Name" required />
              <.input field={@customer_form[:address]} label="Address" />
              <p :if={@customer_form[:gln].value not in [nil, ""]} class="text-xs text-thamani-pewter">
                GLN {@customer_form[:gln].value}
              </p>
            </div>

            <fieldset class="mb-6">
              <legend class="mb-2 text-xs font-semibold text-thamani-forest">
                Customer type <span class="text-red-600">*</span>
              </legend>

              <div class="grid grid-cols-1 gap-2.5 sm:grid-cols-2">
                <.activity_card
                  :for={type <- Customer.customer_types()}
                  type="radio"
                  name="customer[customer_type]"
                  value={to_string(type)}
                  label={Phoenix.Naming.humanize(type)}
                  description={customer_type_description(type)}
                  icon={customer_type_icon(type)}
                  selected={to_string(@customer_form[:customer_type].value) == to_string(type)}
                  compact
                />
              </div>

              <p
                :for={error <- @customer_form[:customer_type].errors}
                class="mt-2 text-xs text-red-700"
              >
                {translate_error(error)}
              </p>
            </fieldset>

            <div class="space-y-4 rounded-xl border border-td-hairline bg-td-wash/50 p-3.5">
              <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <.input field={@customer_form[:contact_name]} label="Contact person" />
                <.input field={@customer_form[:contact_email]} label="Contact email" />
              </div>
              <.input field={@customer_form[:contact_phone]} label="Contact phone" />
            </div>

            <div class="mt-6 flex items-center justify-end gap-3">
              <.button type="button" phx-click="close_save_customer">Cancel</.button>
              <.button variant="primary">Save customer</.button>
            </div>
          </.form>
        </.modal>

        <div
          id="shipment-units-panel"
          hidden={@section != "units"}
          class={[@section != "units" && "hidden"]}
        >
          <div :if={@item_groups == []} id="shipment-units-empty" class="td-pad">
            <.td_empty
              title="No units packed yet"
              hint="Scanned units will appear here, grouped by shipper, product and batch."
            />
          </div>

          <section :if={@item_groups != []} class="td-pad td-stack" id="distributor-units">
            <h2 class="td-sec">Units by shipper</h2>

            <article
              :for={%{shipper: shipper, groups: groups} <- @item_groups}
              id={"shipper-#{shipper.id}"}
              class="overflow-hidden rounded-2xl ff-surface-card"
            >
              <header class="flex flex-wrap items-center justify-between gap-3 border-b border-thamani-stone px-4 py-3 sm:px-5">
                <div class="flex items-center gap-3">
                  <span class="flex size-8 items-center justify-center rounded-lg bg-thamani-canvas text-sm font-semibold text-thamani-forest">
                    {shipper.sequence}
                  </span>

                  <div>
                    <p class="font-medium text-thamani-forest">{shipper.name}</p>

                    <p class="text-xs text-thamani-pewter">
                      {count_phrase(length(shipper.items), "unit")}
                      <span :if={parent_name(@shipment, shipper)}>
                        · on {parent_name(@shipment, shipper)}
                      </span>
                    </p>
                  </div>
                </div>

                <span
                  :if={shipper.sscc}
                  class="rounded-lg bg-td-accent-tint px-3 py-1 font-mono text-xs font-semibold text-thamani-forest"
                >
                  SSCC {shipper.sscc}
                </span>
              </header>

              <p :if={groups == []} class="px-5 py-4 text-sm text-thamani-pewter">
                No units scanned into this shipper.
              </p>

              <div
                :for={group <- groups}
                id={group.id}
                class="border-b border-thamani-stone last:border-b-0"
              >
                <button
                  type="button"
                  phx-click="toggle_group"
                  phx-value-group={group.id}
                  class="grid w-full grid-cols-[minmax(0,1fr)_auto] items-center gap-3 px-4 py-3 text-left transition-colors duration-150 hover:bg-thamani-canvas sm:grid-cols-[minmax(0,2fr)_repeat(3,minmax(0,1fr))_auto] sm:px-5"
                  aria-expanded={to_string(MapSet.member?(@expanded, group.id))}
                >
                  <span class="min-w-0">
                    <span class="block truncate text-sm font-medium text-thamani-ink">
                      {group.product_name || "Unverified product"}
                    </span>
                    <span class="block font-mono text-xs text-thamani-pewter">{group.gtin}</span>
                  </span>

                  <span class="hidden text-sm sm:block">
                    <span class="block text-xs text-thamani-pewter">Batch</span>{group.batch || "—"}
                  </span>

                  <span class="hidden text-sm sm:block">
                    <span class="block text-xs text-thamani-pewter">Expiry</span>{short_date(
                      group.expiry_date
                    )}
                  </span>

                  <span class="hidden text-sm sm:block">
                    <span class="block text-xs text-thamani-pewter">Units</span>{number(group.count)}
                  </span>

                  <span class="flex items-center gap-1 text-xs font-semibold text-thamani-forest">
                    <span class="sm:hidden">{number(group.count)} ·</span> {if MapSet.member?(
                                                                                 @expanded,
                                                                                 group.id
                                                                               ),
                                                                               do: "Hide units",
                                                                               else: "View units"}
                    <.icon
                      name="hero-chevron-down"
                      class={[
                        "size-4 transition-transform duration-200",
                        MapSet.member?(@expanded, group.id) && "rotate-180"
                      ]}
                    />
                  </span>
                </button>

                <ul
                  :if={MapSet.member?(@expanded, group.id)}
                  id={"#{group.id}-units"}
                  class="grid gap-3 bg-thamani-canvas/60 px-4 py-4 sm:grid-cols-2 sm:px-5 xl:grid-cols-3"
                >
                  <li
                    :for={item <- group.items}
                    id={"shipment-item-#{item.id}"}
                    class="relative flex gap-3 rounded-xl border border-thamani-stone bg-td-surface p-3"
                  >
                    <canvas
                      id={"unit-datamatrix-#{item.id}"}
                      phx-hook="DataMatrix"
                      phx-update="ignore"
                      data-gs1-text={gs1_text(item)}
                      class="size-16 shrink-0"
                    ></canvas>
                    <div class="min-w-0 flex-1 pr-6 text-xs">
                      <.gs1_hri id={"unit-hri-#{item.id}"} text={gs1_text(item)} class="is-compact" />

                      <p class="mt-1 text-thamani-pewter">
                        {(item.scanned_by && item.scanned_by.name) || "—"} · {date_time(
                          item.scanned_at
                        )}
                      </p>

                      <div :if={item.validation_status != "ok"} class="mt-1.5">
                        <.validation_badge status={item.validation_status} />
                      </div>
                    </div>

                    <button
                      :if={@shipment.status != "approved"}
                      type="button"
                      id={"remove-item-#{item.id}"}
                      phx-click="remove_item"
                      phx-value-id={item.id}
                      data-confirm="Remove this unit from the shipment?"
                      aria-label={"Remove unit #{item.serial}"}
                      class="absolute right-2 top-2 inline-flex size-6 items-center justify-center rounded-md text-rose-600 transition-colors hover:bg-rose-50 hover:text-rose-700"
                    >
                      <.icon name="hero-trash" class="size-4" />
                    </button>
                  </li>
                </ul>
              </div>
            </article>
          </section>
        </div>
        <div
          id="shipment-labels-panel"
          hidden={@section != "labels"}
          class={[@section != "labels" && "hidden"]}
        >
          <div class="td-pad td-stack">
            <div
              :if={@labels == [] and @pallet_labels == []}
              class="no-print"
              id="shipment-labels-empty"
            >
              <.td_empty
                title="No SSCC labels yet"
                hint="Labels appear once the shipment is approved and its SSCCs are issued."
              />
            </div>

            <div
              :if={@labels != [] or @pallet_labels != []}
              id="distributor-sscc-labels"
              class="td-stack"
            >
              <div class="no-print td-card">
                <.td_card_header
                  title="Labels"
                  subtitle={labels_subtitle(@pallet_labels, @labels)}
                >
                  <:actions>
                    <.td_button
                      id="print-distributor-labels"
                      type="button"
                      glyph="printer"
                      label="Print labels"
                      phx-hook="PrintAllLabels"
                      data-print-container="#distributor-sscc-labels"
                      data-print-title={"Shipment-#{@shipment.order_number || @shipment.reference || @shipment.id}-labels"}
                      data-print-target=".printable-sscc-label"
                    />
                    <.td_button
                      id="download-all-distributor-labels-svg"
                      type="button"
                      glyph="download-simple"
                      label="Download all as SVG"
                      phx-hook="DownloadAllLabelsSvg"
                      data-download-container="#distributor-sscc-labels"
                    />
                  </:actions>
                </.td_card_header>
              </div>

              <div class="printable-sscc-labels td-stack">
                <section :if={@pallet_labels != []} id="distributor-pallet-labels" class="td-stack">
                  <h2 class="td-sec no-print">Pallet labels</h2>
                  <article
                    :for={label <- @pallet_labels}
                    id={"pallet-label-card-#{label.id}"}
                    class="td-card"
                  >
                    <div class="no-print">
                      <.td_card_header
                        title={label.name || "Pallet"}
                        subtitle={"SSCC #{label.sscc} · #{pallet_inside(label)}"}
                      >
                        <:actions>
                          <.td_button
                            id={"print-pallet-label-#{label.id}"}
                            type="button"
                            glyph="printer"
                            label="Print"
                            phx-hook="LabelPrint"
                            data-print-target={pallet_print_target(label)}
                            data-print-title={"Pallet-SSCC-#{label.sscc}"}
                            data-label-size={label.shippers != [] && "100mm auto"}
                          />
                          <.svg_download
                            id={"download-svg-pallet-label-#{label.id}"}
                            fields={download_fields(label)}
                          />
                        </:actions>
                      </.td_card_header>
                    </div>
                    <div class="grid items-start gap-6 p-4 lg:grid-cols-[minmax(0,1fr)_auto]">
                      <div class="no-print min-w-0">
                        <%= if label.shippers != [] do %>
                          <p class="text-sm font-medium text-thamani-forest">
                            Shippers on this pallet
                          </p>
                          <p class="td-note mt-1">
                            {pallet_inside(label)}. Each shipper has its own label below.
                          </p>
                          <ul
                            id={"pallet-contents-#{label.id}"}
                            class="mt-3 divide-y divide-td-hairline overflow-hidden rounded-xl border border-td-hairline"
                          >
                            <li
                              :for={shipper <- label.shippers}
                              id={"pallet-shipper-#{shipper.id}"}
                              class="flex items-center justify-between gap-3 px-3 py-2.5"
                            >
                              <span class="min-w-0">
                                <span class="block truncate font-medium text-thamani-forest">
                                  {shipper.name}
                                </span>
                                <span class="td-mono block truncate text-xs text-thamani-pewter">
                                  {shipper.sscc}
                                </span>
                              </span>
                              <span class="shrink-0 text-sm tabular-nums text-thamani-ink">
                                {count_phrase(shipper.unit_count, "unit")}
                              </span>
                            </li>
                          </ul>
                        <% else %>
                          <p class="text-sm font-medium text-thamani-forest">Units in this pallet</p>
                          <p class="td-note mt-1">{pallet_inside(label)}</p>
                          <ul
                            id={"pallet-serials-#{label.id}"}
                            class="mt-3 flex flex-wrap gap-1.5"
                          >
                            <li
                              :for={serial <- label.serials}
                              class="td-mono rounded-md border border-td-hairline bg-td-wash px-2 py-1 text-xs"
                            >
                              {serial}
                            </li>
                          </ul>
                        <% end %>
                      </div>
                      <div class="flex justify-center">
                        <PalletLabel.sheet
                          :if={label.shippers != []}
                          pallet={pallet_sheet(label)}
                          id_prefix="dist-pallet-label"
                        />
                        <.shipper_sheet :if={label.shippers == []} label={label} />
                      </div>
                    </div>
                  </article>
                </section>

                <section :if={@labels != []} id="distributor-shipper-labels" class="td-stack">
                  <h2 class="td-sec no-print">Shipper labels</h2>
                  <article
                    :for={label <- @labels}
                    id={"sscc-label-#{label.id}"}
                    class="td-card"
                  >
                    <div class="no-print">
                      <.td_card_header
                        title={label.name || "Shipper"}
                        subtitle={"SSCC #{label.sscc} · #{count_phrase(label.unit_count, "unit")}"}
                      >
                        <:actions>
                          <.td_button
                            id={"print-distributor-label-#{label.id}"}
                            type="button"
                            glyph="printer"
                            label="Print"
                            phx-hook="LabelPrint"
                            data-print-target={"#sscc-label-content-#{label.id}"}
                            data-print-title={"Shipper-SSCC-#{label.sscc}"}
                          />
                          <.svg_download
                            id={"download-svg-distributor-label-#{label.id}"}
                            fields={download_fields(label)}
                          />
                        </:actions>
                      </.td_card_header>
                    </div>
                    <div class="grid items-start gap-6 p-4 lg:grid-cols-[minmax(0,1fr)_auto]">
                      <div class="no-print min-w-0">
                        <p class="text-sm font-medium text-thamani-forest">Serials in this shipper</p>
                        <p class="td-note mt-1">{count_phrase(length(label.serials), "unit")}</p>
                        <ul id={"label-serials-#{label.id}"} class="mt-3 flex flex-wrap gap-1.5">
                          <li
                            :for={serial <- label.serials}
                            class="td-mono rounded-md border border-td-hairline bg-td-wash px-2 py-1 text-xs"
                          >
                            {serial}
                          </li>
                        </ul>
                      </div>
                      <div class="flex justify-center">
                        <.shipper_sheet label={label} />
                      </div>
                    </div>
                  </article>
                </section>
              </div>
            </div>
          </div>
        </div>
      </div>

      <.modal
        :if={@viewing_label}
        id="view-sscc-label-modal"
        show
        size="wide"
        title={"SSCC #{elem(@viewing_label, 1).sscc}"}
        subtitle={elem(@viewing_label, 1).name}
        on_cancel={JS.push("close_label")}
      >
        <% {kind, label} = @viewing_label %>
        <div class="flex justify-center overflow-x-auto py-2">
          <%= if kind == :pallet and label.shippers != [] do %>
            <PalletLabel.sheet pallet={pallet_sheet(label)} id_prefix="view-pallet-label" />
          <% else %>
            <.shipper_sheet label={label} id_prefix="view-sscc" />
          <% end %>
        </div>
        <div class="mt-4 flex justify-end gap-2">
          <.td_button
            id="view-label-close"
            type="button"
            label="Close"
            phx-click="close_label"
          />
          <.td_button
            id="view-label-print"
            type="button"
            variant="primary"
            glyph="printer"
            label="Print"
            phx-hook="LabelPrint"
            data-print-target={
              if kind == :pallet and label.shippers != [],
                do: "#view-pallet-label-content-#{label.id}",
                else: "#view-sscc-label-content-#{label.id}"
            }
            data-label-size={(kind == :pallet and label.shippers != []) && "100mm auto"}
            data-print-title={"#{if kind == :pallet, do: "Pallet", else: "Shipper"}-SSCC-#{label.sscc}"}
          />
        </div>
      </.modal>

      <.modal
        :if={@editing?}
        id="edit-distributor-shipment-modal"
        show
        size="wide"
        title={"Edit order #{@shipment.order_number}"}
        subtitle="Update the order number or destination without leaving this shipment."
        on_cancel={JS.push("close_edit")}
      >
        <.form
          for={@edit_form}
          id="edit-distributor-shipment-form"
          phx-change="validate_edit"
          phx-submit="save_edit"
          class="td-modal-form"
        >
          <div class={[
            "grid gap-4",
            not @edit_origin_locked? && "sm:grid-cols-2"
          ]}>
            <.input
              field={@edit_form[:order_number]}
              label="Order number"
              placeholder="e.g. PO-2026-0142"
              required
            />
            <input
              :if={@edit_origin_locked?}
              type="hidden"
              id="edit-shipment-origin-gln"
              name="shipment[origin_gln]"
              value={@edit_form[:origin_gln].value}
            />
            <.input
              :if={not @edit_origin_locked?}
              field={@edit_form[:origin_gln]}
              type="select"
              label="Ship from"
              prompt="Choose one of your sites"
              options={Enum.map(@edit_origins, &{"#{&1.name} · #{&1.gln}", &1.gln})}
              required
            />
          </div>

          <div class="mt-5 border-t border-thamani-stone pt-5">
            <.live_component
              module={GlnField}
              id="edit-destination-gln"
              name="shipment[destination_gln]"
              label="Ship to"
              organization_id={@current_scope.organization_id}
              api_token={@edit_gs1_api_key}
              exclude_gln={@edit_form[:origin_gln].value}
              selected={
                edit_destination_selection(
                  @edit_destination_check,
                  @edit_form[:destination_gln].value
                )
              }
              placeholder="Search by GLN, company, or address"
              readonly_selected
              required
            />
          </div>
        </.form>

        <:footer>
          <.td_button type="button" label="Cancel" phx-click="close_edit" />
          <.td_button
            id="save-edit-distributor-shipment"
            type="submit"
            form="edit-distributor-shipment-form"
            variant="primary"
            label="Save changes"
            phx-disable-with="Saving…"
          />
        </:footer>
      </.modal>

      <.modal
        :if={@rejecting?}
        id="distributor-reject-modal"
        show
        size="confirm"
        title={"Reject order #{@shipment.order_number}?"}
        subtitle={"The order goes back to #{packed_by(@shipment)} with your reason."}
        on_cancel={JS.push("close_reject")}
      >
        <.form
          for={@reject_form}
          id="distributor-reject-form"
          class="td-modal-form"
          phx-submit="reject"
        >
          <.input
            field={@reject_form[:reason]}
            type="textarea"
            label="Reason for the packer"
            placeholder="For example: Shipper 2 has the wrong batch. Repack without it."
            required
          />
          <p class="td-note">
            The packer sees this reason on the mobile app. All {count_phrase(@unit_count, "unit")} are
            released so they can be packed again.
          </p>
        </.form>

        <:footer>
          <.td_button type="button" label="Cancel" phx-click="close_reject" />
          <.td_button
            id="confirm-reject-shipment"
            type="submit"
            form="distributor-reject-form"
            variant="danger-confirm"
            label="Reject order"
          />
        </:footer>
      </.modal>

      <.modal
        :if={@approval_confirming? or @serial_shortage?}
        id="distributor-approve-modal"
        show
        title={"Approve order #{@shipment.order_number}?"}
        subtitle="Approving issues one SSCC per shipper and turns this order into a shipment."
        on_cancel={JS.push("close_approve")}
      >
        <dl class="td-kv-grid is-2">
          <div class="td-kv">
            <dt class="td-kv-label">Order</dt>

            <dd id="approval-order-number" class="td-kv-value">{@shipment.order_number}</dd>
          </div>

          <div class="td-kv">
            <dt class="td-kv-label">Customer</dt>

            <dd class="td-kv-value">{@shipment.destination_company || "—"}</dd>
          </div>

          <div class="td-kv">
            <dt class="td-kv-label">SSCCs to issue</dt>

            <dd id="approval-sscc-count" class="td-kv-value">
              <span id="approval-shipper-count">{number(@new_sscc_count)}</span>
              <span :if={@new_sscc_count != @shipper_count} class="td-note">
                {number(@shipper_count - @new_sscc_count)} ship under their own SSCC
              </span>
            </dd>
          </div>

          <div class="td-kv">
            <dt class="td-kv-label">Serials used</dt>

            <dd id="approval-credit-count" class="td-kv-value">{number(@new_sscc_count)}</dd>
          </div>

          <div class="td-kv">
            <dt class="td-kv-label">Organization balance now</dt>

            <dd id="approval-current-allowance" class="td-kv-value">
              {SerialisationBalance.available_label(@balance)}
            </dd>
          </div>

          <div class="td-kv">
            <dt class="td-kv-label">After approval</dt>

            <dd id="approval-remaining-allowance" class="td-kv-value">
              {cond do
                @serial_shortage? ->
                  "Not enough"

                is_integer(@remaining_allowance) ->
                  count_phrase(max(@remaining_allowance - @new_sscc_count, 0), "serial")

                true ->
                  SerialisationBalance.available_label(@balance)
              end}
            </dd>
          </div>
        </dl>
        <p
          :if={@balance_refresh_error}
          id="approval-balance-refresh-error"
          class="td-note"
          role="alert"
        >
          {SerialisationBalance.refresh_failure_note(@balance_refresh_error)}
        </p>
        <div
          :if={@serial_shortage?}
          id="approval-not-enough-serials"
          role="alert"
          class="td-ban is-danger"
        >
          <.td_icon name="warning-circle" />
          <span>
            {if is_integer(@remaining_allowance),
              do:
                "You have #{count_phrase(@remaining_allowance, "serial")} left and this order needs #{number(@new_sscc_count)}.",
              else: "There are not enough serials left for this order."} Buy more on GS1 Kenya, then approve again.
          </span>
        </div>

        <div
          :if={@insufficient_allowance? and not @serial_shortage?}
          id="approval-insufficient-allowance"
          role="alert"
          class="td-ban is-warning"
        >
          <.td_icon name="warning" />
          <span>
            This order needs {number(@new_sscc_count)} serials, but only {number(@remaining_allowance)} remain in your
            GS1 Kenya balance, buffer included.
          </span>
        </div>

        <p :if={not @serial_shortage?} class="td-note">
          SSCCs can't be withdrawn once issued. The stock is taken out of {@shipment.origin_company ||
            "the ship-from site"}. Events go to PPB when you dispatch it.
        </p>

        <:footer>
          <.td_button
            id="cancel-approve-shipment"
            type="button"
            label="Cancel"
            phx-click="close_approve"
          />
          <.td_button
            :if={@serial_shortage?}
            id="buy-serials"
            variant="primary"
            label="Buy on GS1 Kenya"
            href={SerialisationBalance.manage_url()}
            target="_blank"
            rel="noopener noreferrer"
          />
          <.td_button
            :if={not @serial_shortage?}
            id="confirm-approve-shipment"
            variant="primary"
            label="Approve and issue SSCCs"
            phx-click="approve"
            phx-disable-with="Approving…"
            disabled={@approving? or is_nil(@balance)}
          />
        </:footer>
      </.modal>

      <DispatchModal.dispatch_modal
        :if={@ship_confirming?}
        shipment={@shipment}
        unit_count={@unit_count}
        epcis_automatic?={@epcis_automatic?}
      />

      <.td_modal
        :if={@doc}
        id="shipment-document-modal"
        class="td-doc-modal"
        show
        width={900}
        title={if(@doc == :packing_list, do: "Packing list", else: "Delivery note")}
        subtitle={@shipment.reference}
        on_cancel={JS.push("close_doc")}
      >
        <:body>
          <Document.paper kind={@doc} shipment={@shipment} />
        </:body>
        <:footer>
          <.td_button id="close-shipment-document" label="Close" phx-click="close_doc" />
          <.td_button
            id="shipment-document-print"
            variant="primary"
            glyph="printer"
            label="Print"
            phx-click="confirm_print"
          />
        </:footer>
      </.td_modal>

      <.td_browser_file id="distributor-shipment-browser-file" />
    </Layouts.distributor_shell>
    """
  end

  defp open_doc(%{assigns: %{shipment: %{status: "approved"}}} = socket, kind) do
    {:noreply, assign(socket, :doc, kind)}
  end

  defp open_doc(socket, _kind), do: {:noreply, socket}

  defp destination_place(shipment) do
    [shipment.destination_address, shipment.destination_city]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(", ")
  end

  defp edit_destination_selection({:matched, company, address}, gln) when is_binary(gln),
    do: %{gln: gln, company: company, address: address}

  defp edit_destination_selection(_check, _gln), do: nil
end
