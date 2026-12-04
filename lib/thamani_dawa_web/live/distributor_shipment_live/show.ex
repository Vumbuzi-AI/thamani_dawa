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
  alias ThamaniDawa.Distributor.{GlnLookup, Shipment}
  alias ThamaniDawa.Distributor.Reports
  alias ThamaniDawa.Distributor.Shipper
  alias ThamaniDawaWeb.DestinationAddress
  alias ThamaniDawaWeb.GlnField
  alias ThamaniDawaWeb.LiveAuthorization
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
     |> assign(:approval_confirming?, false)
     |> assign(:serial_shortage?, false)
     |> assign(:rejecting?, false)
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

  def handle_params(params, _url, socket) do
    section =
      if params["section"] in ~w(shippers units route activity labels),
        do: params["section"],
        else: "shippers"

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
        !Customers.get_by_gln(organization_id, shipment.destination_gln)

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
  defp title_for(shipment, false), do: "Shipment #{shipment.reference}"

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
    |> assign(:labels, Reports.shipper_labels(shipment))
    |> assign(:unit_count, shipment.shippers |> Enum.map(&length(&1.items)) |> Enum.sum())
    |> assign(:shipper_count, shipper_count)
    |> assign(:new_sscc_count, Enum.count(shipment.shippers, &Shipper.needs_new_sscc?/1))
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

  def handle_event("open_reject", _params, %{assigns: %{approving?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("open_reject", _params, socket) do
    {:noreply,
     socket
     |> assign(:rejecting?, true)
     |> assign(:reject_form, to_form(%{"reason" => ""}, as: :reject))}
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

    case Customers.create_customer(organization_id, params) do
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
      case assigns.status do
        "draft" -> {"neutral", "Draft"}
        "submitted" -> {"warning", "Submitted"}
        "approved" -> {"success", "Approved"}
        "rejected" -> {"danger", "Rejected"}
        other -> {"neutral", Phoenix.Naming.humanize(other)}
      end

    assigns = assign(assigns, tone: tone, label: label)

    ~H"""
    <.td_badge tone={@tone} label={@label} />
    """
  end

  defp header_sub(%{status: "approved"} = s),
    do:
      "Order #{s.order_number} · Approved by #{user_name(s.approved_by)} on #{date_time(s.approved_at)} EAT"

  defp header_sub(%{status: "rejected"} = s),
    do:
      "Shipment #{s.reference} · Rejected by #{user_name(s.rejected_by)} on #{date_time(s.rejected_at)} EAT"

  defp header_sub(%{status: "submitted"} = s),
    do:
      "Shipment #{s.reference} · Submitted by #{(s.submitted_by && s.submitted_by.name) || "the mobile team"} on #{date_time(s.submitted_at)} EAT"

  defp header_sub(s),
    do:
      "Shipment #{s.reference} · Created by #{user_name(s.created_by)} on #{date_time(s.inserted_at)} EAT"

  defp user_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp user_name(%{email: email}) when is_binary(email), do: email
  defp user_name(_user), do: "an administrator"

  defp packed_by(%{submitted_by: %{name: name}}), do: name
  defp packed_by(%{assigned_to: %{name: name}}), do: name
  defp packed_by(_shipment), do: "Not started"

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
      many -> "#{length(many)} batches"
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
  defp count_phrase(count, word), do: "#{count} #{word}s"

  defp label_gs1_date(nil), do: "—"
  defp label_gs1_date(%Date{} = date), do: Calendar.strftime(date, "%y%m%d")

  defp label_ai_pairs(label) do
    [
      {"00", label.sscc},
      {"02", not label.mixed && label.gtin},
      {"10", not label.mixed && label.batch},
      {"17",
       not label.mixed && label.expiry_date && Calendar.strftime(label.expiry_date, "%y%m%d")},
      {"11",
       not label.mixed && label.production_date &&
         Calendar.strftime(label.production_date, "%y%m%d")},
      {"37", not label.mixed && label.unit_count},
      {"400", label.order_number}
    ]
    |> Enum.filter(fn {_ai, value} -> value not in [nil, false, ""] end)
  end

  defp label_gs1_text(label) do
    label |> label_ai_pairs() |> Enum.map_join(fn {ai, value} -> "(#{ai})#{value}" end)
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
  defp event_label("rejected"), do: "Rejected"
  defp event_label("reopened"), do: "Reopened as a draft"
  defp event_label("item_removed"), do: "Unit removed"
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
      crumb={if @order?, do: @shipment.order_number, else: @shipment.reference}
    >
      <div class="no-print td-recipe td-list-page td-detail-page" id="distributor-shipment-detail">
        <.td_back_link id="shipment-back" to={@return_to} label={@back_label} />
        <header class="td-idh">
          <div class="td-idh-text">
            <h1 class="td-idh-title">
              <span>{title_for(@shipment, @order?)}</span>
              <.shipment_badge status={@shipment.status} />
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
              label="Pack here"
              navigate={~p"/distributor/shipments/#{@shipment.id}/pack"}
            />
            <.td_button
              :if={@shipment.status == "draft"}
              id="edit-distributor-shipment"
              glyph="pencil-simple"
              label="Edit details"
              phx-click="open_edit"
            />
            <.td_button
              :if={@unit_count > 0}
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
              navigate={
                ~p"/distributor/shipments/#{@shipment.id}/packing-list?#{%{return_to: @self_path}}"
              }
            />
            <.td_button
              :if={@shipment.status == "approved"}
              id="delivery-note"
              variant="primary"
              glyph="file-text"
              label="Delivery note"
              navigate={
                ~p"/distributor/shipments/#{@shipment.id}/delivery-note?#{%{return_to: @self_path}}"
              }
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
              glyph={if !@approving?, do: "seal-check"}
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
            :for={
              {section, label, count} <- [
                {"shippers", "Shippers & SSCCs", @shipper_count},
                {"units", "Units", @unit_count},
                {"route", "Route", 0},
                {"activity", "Activity", length(@shipment.events)},
                {"labels", "Labels", length(@labels)}
              ]
            }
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
          <div :if={@shipment.status == "draft"} id="draft-banner" class="td-ban is-info">
            <.td_icon name="info" />
            <span>
              Pack it here, or let your mobile team pick it up. It moves to Submitted when packing
              is finished, then you can approve it.
            </span>
          </div>

          <div :if={@shipment.status == "approved"} id="approved-banner" class="td-ban is-success">
            <.td_icon name="check-circle" />
            <span>
              {count_phrase(@new_sscc_count, "new SSCC")} issued and the shipping event is queued for
              TNT. Print the labels, then the delivery note for the driver.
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
              <.td_icon name="warning" /> <span><b>{warning.count}</b> {warning.message}</span>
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
                  <strong>{@shipper_count}</strong>
                </div>

                <div>
                  <span>Units</span> <strong>{@unit_count}</strong>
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
                        "#{count_phrase(@shipper_count, "shipper")} · #{count_phrase(@unit_count, "unit")} packed on the mobile app",
                      else: "Hover an SSCC to preview it. Labels print in this order."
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
                <table
                  :if={@shipment.shippers != []}
                  class="td-rows is-tight"
                  id="shipment-shippers-table"
                >
                  <thead>
                    <tr>
                      <th>{if @order?, do: "Shipper", else: "SSCC"}</th>

                      <th>Product</th>

                      <th>Batch</th>

                      <th class="is-num">Units</th>

                      <th>Expiry</th>
                    </tr>
                  </thead>

                  <tbody>
                    <tr :for={shipper <- @shipment.shippers} id={"shipper-row-#{shipper.id}"}>
                      <td>
                        <%= if shipper.sscc do %>
                          <.td_pid id={"sscc-#{shipper.id}"} label={shipper.sscc} mono>
                            <:peek>
                              <.td_peek
                                kind="SSCC"
                                icon="package"
                                title={shipper.sscc}
                                mono
                                subtitle={shipper_product(shipper)}
                              >
                                <:row label="Batch" mono>{shipper_batch(shipper)}</:row>

                                <:row label="GTIN" mono>{shipper_gtin(shipper)}</:row>

                                <:row label="Expiry">{short_date(shipper_expiry(shipper))}</:row>

                                <:row label="Shipment">{@shipment.reference}</:row>

                                <:row label="Units">{length(shipper.items)}</:row>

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

                      <td>{shipper_product(shipper)}</td>

                      <td><span class="td-mono">{shipper_batch(shipper)}</span></td>

                      <td class="is-num">{length(shipper.items)}</td>

                      <td>{short_date(shipper_expiry(shipper))}</td>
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

                    <p class="text-xs text-thamani-pewter">{length(shipper.items)} unit(s)</p>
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
                    <span class="block text-xs text-thamani-pewter">Units</span>{group.count}
                  </span>

                  <span class="flex items-center gap-1 text-xs font-semibold text-thamani-forest">
                    <span class="sm:hidden">{group.count} ·</span> {if MapSet.member?(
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
                      <p class="truncate font-mono text-sm text-thamani-ink">{item.serial}</p>

                      <p class="text-thamani-pewter">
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
      </div>

      <div id="shipment-labels-panel" class={["td-pad print:block", @section != "labels" && "hidden"]}>
        <div :if={@labels == []} class="no-print" id="shipment-labels-empty">
          <.td_empty
            title="No SSCC labels yet"
            hint="Labels appear once the shipment is approved and its SSCCs are issued."
          />
        </div>

        <section :if={@labels != []} id="distributor-sscc-labels">
          <div class="no-print mb-3 flex flex-wrap items-center justify-between gap-3">
            <h2 class="text-sm font-semibold uppercase tracking-wide text-thamani-pewter">
              SSCC labels · one label per shipper
            </h2>

            <div class="flex flex-wrap items-center gap-3">
              <.td_button
                id="print-distributor-labels"
                type="button"
                glyph="printer"
                label="Print labels"
                phx-hook="PrintAllLabels"
              />
              <.button
                id="download-all-distributor-labels-svg"
                type="button"
                variant="primary"
                phx-hook="DownloadAllLabelsSvg"
              >
                <.icon name="hero-arrow-down-tray" class="size-4" /> Download all as SVG
              </.button>
            </div>
          </div>

          <div class="printable-sscc-labels flex flex-wrap justify-center gap-6">
            <div
              :for={label <- @labels}
              id={"sscc-label-#{label.id}"}
              class="flex w-[4in] shrink-0 flex-col gap-3"
            >
              <div
                id={"sscc-label-content-#{label.id}"}
                class="printable-sscc-label box-border flex h-[6in] w-[4in] flex-col overflow-hidden border-2 border-black bg-white text-black"
                style="font-family: Arial, Helvetica, sans-serif"
              >
                <div class="grid grid-cols-2 border-b-2 border-black">
                  <div class="border-r-2 border-black px-2.5 py-2.5">
                    <p class="text-[15px] font-bold leading-tight">From Address</p>

                    <p class="mt-1 text-[13px] leading-snug">{label.ship_from.company}</p>

                    <p class="text-[13px] leading-snug">{label.ship_from.address}</p>

                    <p :if={label.ship_from.gln} class="text-[13px] leading-snug">
                      GLN {label.ship_from.gln}
                    </p>
                  </div>

                  <div class="px-2.5 py-2.5">
                    <p class="text-[15px] font-bold leading-tight">To Address</p>

                    <p class="mt-1 text-[13px] leading-snug">{label.ship_to.company}</p>

                    <p class="text-[13px] leading-snug">{label.ship_to.address}</p>

                    <p :if={label.ship_to.po_box} class="text-[13px] leading-snug">
                      {label.ship_to.po_box}
                    </p>

                    <p :if={label.ship_to.gln} class="text-[13px] leading-snug">
                      GLN {label.ship_to.gln}
                    </p>
                  </div>
                </div>

                <div class="flex min-h-0 flex-1 flex-col px-2.5 py-3">
                  <div class="grid grid-cols-2 gap-x-4 gap-y-3.5">
                    <.label_field caption="SSCC" value={label.sscc} />
                    <.label_field caption="QUANTITY" value={label.unit_count} align="right" />
                    <.label_field
                      caption="CONTENT"
                      value={if(label.mixed, do: "Mixed", else: label.gtin)}
                    />
                    <.label_field
                      caption="EXPIRY"
                      value={if(label.mixed, do: "—", else: label_gs1_date(label.expiry_date))}
                      align="right"
                    />
                    <.label_field
                      caption="BATCH/LOT"
                      value={if(label.mixed, do: "—", else: label.batch)}
                    />
                    <.label_field
                      caption="PROD DATE"
                      value={if(label.mixed, do: "—", else: label_gs1_date(label.production_date))}
                      align="right"
                    />
                    <.label_field
                      caption="MATERIAL DESCRIPTION"
                      value={label.material_description || label.product_name || "—"}
                    />
                    <.label_field caption="ORDER NUMBER" value={label.order_number} align="right" />
                  </div>

                  <div class="mt-auto border-t-2 border-black pt-3">
                    <div class="flex items-start gap-3">
                      <canvas
                        id={"sscc-barcode-#{label.id}"}
                        phx-hook="DataMatrix"
                        phx-update="ignore"
                        data-gs1-text={label_gs1_text(label)}
                        class="size-[1.35in] shrink-0"
                      ></canvas>
                      <p class="pt-0.5 text-[11px] leading-[1.45] text-black">
                        <span :for={{ai, value} <- label_ai_pairs(label)} class="block">
                          ({ai}) {value}
                        </span>
                      </p>
                    </div>
                  </div>
                </div>
              </div>

              <div class="no-print rounded-2xl ff-surface-card p-4">
                <div class="flex items-center justify-between gap-3">
                  <p class="text-xs font-semibold uppercase tracking-wide text-thamani-pewter">
                    Serials in this shipper
                  </p>
                  <span class="text-xs text-thamani-pewter">{length(label.serials)} unit(s)</span>
                </div>

                <div class="mt-2 grid grid-cols-2 gap-1.5 font-mono text-xs text-thamani-ink">
                  <span
                    :for={serial <- label.serials}
                    class="truncate rounded bg-thamani-canvas px-2 py-1"
                  >
                    {serial}
                  </span>
                </div>

                <div class="mt-3 flex flex-wrap gap-2">
                  <.button
                    id={"print-distributor-label-#{label.id}"}
                    type="button"
                    class="text-xs"
                    phx-hook="LabelPrint"
                    data-print-target={"#sscc-label-content-#{label.id}"}
                  >
                    <.icon name="hero-printer" class="size-4" /> Print
                  </.button>

                  <.button
                    id={"download-svg-distributor-label-#{label.id}"}
                    type="button"
                    class="text-xs"
                    phx-hook="LabelSvgDownload"
                    data-role="download-label-svg"
                    data-sscc={label.sscc}
                    data-gs1-text={label_gs1_text(label)}
                    data-quantity={label.unit_count}
                    data-gtin={if label.mixed, do: "Mixed", else: label.gtin}
                    data-expiry={if label.mixed, do: nil, else: short_date(label.expiry_date)}
                    data-batch={if label.mixed, do: nil, else: label.batch}
                    data-production={if label.mixed, do: nil, else: short_date(label.production_date)}
                    data-material-description={label.material_description || label.product_name}
                    data-order-number={label.order_number}
                    data-from-company={label.ship_from.company}
                    data-from-address={label.ship_from.address}
                    data-to-company={label.ship_to.company}
                    data-to-address={label.ship_to.address}
                    data-to-po-box={label.ship_to.po_box}
                  >
                    <.icon name="hero-code-bracket" class="size-4" /> Download as SVG
                  </.button>
                </div>
              </div>
            </div>
          </div>
        </section>
      </div>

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
              :if={!@edit_address_mode?}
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
            <DestinationAddress.address_fields
              :if={@edit_address_mode?}
              id="edit-shipment-destination-address"
              form={@edit_form}
              fields={@edit_address_field_map}
            />
            <DestinationAddress.address_toggle
              id="edit-shipment-address-toggle"
              address_mode={@edit_address_mode?}
              event="toggle_edit_address_destination"
            />
            <p :if={@edit_address_mode?} class="td-note" id="edit-address-destination-note">
              PPB needs a destination GLN, so the shipping event is recorded as blocked.
            </p>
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
              <span id="approval-shipper-count">{@new_sscc_count}</span>
              <span :if={@new_sscc_count != @shipper_count} class="td-note">
                {@shipper_count - @new_sscc_count} ship under their own SSCC
              </span>
            </dd>
          </div>

          <div class="td-kv">
            <dt class="td-kv-label">Serials used</dt>

            <dd id="approval-credit-count" class="td-kv-value">{@new_sscc_count}</dd>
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
                "You have #{count_phrase(@remaining_allowance, "serial")} left and this order needs #{@new_sscc_count}.",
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
            This order needs {@new_sscc_count} serials, but only {@remaining_allowance} remain in your
            GS1 Kenya balance, buffer included.
          </span>
        </div>

        <p :if={not @serial_shortage?} class="td-note">
          SSCCs can't be withdrawn once issued. The stock is taken out of {@shipment.origin_company ||
            "the ship-from site"} and a shipping event is queued for TNT.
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
    </Layouts.distributor_shell>
    """
  end

  defp destination_place(shipment) do
    [shipment.destination_address, shipment.destination_city]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(", ")
  end

  defp edit_destination_selection({:matched, company, address}, gln) when is_binary(gln),
    do: %{gln: gln, company: company, address: address}

  defp edit_destination_selection(_check, _gln), do: nil
end
