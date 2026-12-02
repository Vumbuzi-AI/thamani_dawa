defmodule ThamaniDawaWeb.ManufacturerAggregationLive.PalletNew do
  @moduledoc """
  Builds a pallet from completed shipper SSCCs. Shippers are claimed onto a
  server-side draft, which survives refresh and is owned by the current user.
  """
  use ThamaniDawaWeb, :live_view

  import Ecto.Query, only: [from: 2]

  alias Ecto.UUID
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Manufacturing

  alias ThamaniDawa.Manufacturing.{
    PalletBox,
    PalletPacking,
    PalletSite,
    Product,
    Shipment,
    ShipmentItem,
    ShipperSscc
  }

  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.ReturnTo

  @per_page 10

  def mount(params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    scope = socket.assigns.current_scope

    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet),
         {:ok, site} <- PalletSite.resolve(organization_id, {:user, scope.user}) do
      mount_draft(socket, site, params)
    else
      {:error, reason} -> {:ok, leave(socket, mount_error(reason))}
    end
  end

  defp mount_draft(socket, site, %{"id" => id}) do
    case PalletPacking.get_pallet_box(organization_id(socket), id, owner(socket)) do
      {:ok, %{status: "draft"} = pallet} ->
        {:ok, socket |> draft_assigns(site) |> load_draft(pallet)}

      {:ok, _saved} ->
        {:ok, leave(socket, "That pallet has already been saved.")}

      {:error, _reason} ->
        {:ok, leave(socket, "That pallet draft could not be found.")}
    end
  end

  defp mount_draft(socket, site, _params) do
    if connected?(socket) do
      case PalletPacking.start_pallet(organization_id(socket), owner(socket)) do
        {:ok, _status, pallet} ->
          {:ok,
           socket
           |> draft_assigns(site)
           |> assign(:started_draft?, true)
           |> load_draft(pallet)}

        {:error, reason} ->
          {:ok, leave(socket, mount_error(reason))}
      end
    else
      {:ok,
       socket
       |> assign(:page_title, "Build a pallet")
       |> assign(:starting?, true)}
    end
  end

  defp draft_assigns(socket, site) do
    socket
    |> assign(:page_title, "Build a pallet")
    |> assign(:site, site)
    |> assign(:feedback, nil)
    |> assign(:query, "")
    |> assign(:page, 1)
    |> assign(:confirming?, false)
    |> assign(:idempotency_key, nil)
    |> assign(:pallet_form, pallet_form(%{}))
    |> assign(:pallet_error, nil)
    |> assign(:seeded?, false)
    |> assign(:back_path, ~p"/manufacturer/aggregations")
    |> assign(:back_label, "Back to Aggregation")
  end

  def handle_params(_params, _url, %{redirected: redirected} = socket)
      when not is_nil(redirected),
      do: {:noreply, socket}

  def handle_params(_params, _url, %{assigns: %{starting?: true}} = socket),
    do: {:noreply, socket}

  def handle_params(params, _url, %{assigns: %{started_draft?: true}} = socket) do
    query = Map.take(params, ["sscc", "return_to"])
    path = ~p"/manufacturer/aggregations/pallets/drafts/#{socket.assigns.pallet.id}?#{query}"

    {:noreply,
     socket
     |> assign(:started_draft?, false)
     |> push_patch(to: path, replace: true)}
  end

  def handle_params(params, _url, socket) do
    back = ReturnTo.path(params, ~p"/manufacturer/aggregations")

    socket =
      socket
      |> assign(:back_path, back)
      |> assign(:back_label, back_label(back, params))
      |> maybe_seed(params["sscc"])

    {:noreply, socket}
  end

  def handle_event("search", %{"q" => query}, socket) do
    {:noreply, socket |> assign(:query, query) |> assign(:page, 1)}
  end

  def handle_event("page", %{"to" => to}, socket) do
    case Integer.parse(to_string(to)) do
      {page, ""} -> {:noreply, assign(socket, :page, max(page, 1))}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("pick", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.pick_list, &(to_string(&1.id) == to_string(id))) do
      nil -> {:noreply, socket}
      shipper -> {:noreply, add_shipper(socket, shipper.code)}
    end
  end

  def handle_event("scan", %{"scan" => %{"code" => raw}}, socket) do
    case String.trim(raw) do
      "" -> {:noreply, socket}
      code -> {:noreply, socket |> add_shipper(code) |> push_event("pallet:scanned", %{})}
    end
  end

  def handle_event("choose_destination", %{"to" => gln}, socket) do
    scope = socket.assigns.current_scope

    case PalletPacking.set_destination(
           scope,
           scope.organization_id,
           socket.assigns.pallet.id,
           gln,
           owner(socket)
         ) do
      :ok ->
        {:noreply, socket |> reset_list() |> assign(:feedback, nil) |> reload_draft()}

      {:error, reason} ->
        {:noreply, edit_failed(socket, reason)}
    end
  end

  def handle_event("clear_pallet", _params, socket) do
    scope = socket.assigns.current_scope

    case PalletPacking.clear_pallet(
           scope,
           scope.organization_id,
           socket.assigns.pallet.id,
           owner(socket)
         ) do
      :ok ->
        {:noreply, socket |> reset_list() |> assign(:feedback, nil) |> reload_draft()}

      {:error, reason} ->
        {:noreply, edit_failed(socket, reason)}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    case Enum.find(socket.assigns.scanned, &(to_string(&1.id) == to_string(id))) do
      nil ->
        {:noreply, socket}

      scan ->
        case PalletPacking.release_shipper(
               scope,
               scope.organization_id,
               socket.assigns.pallet.id,
               scan.sscc,
               owner(socket)
             ) do
          :ok -> {:noreply, socket |> assign(:feedback, nil) |> reload_draft()}
          {:error, reason} -> {:noreply, edit_failed(socket, reason)}
        end
    end
  end

  def handle_event("confirm", _params, socket) do
    if socket.assigns.scanned == [] do
      {:noreply, put_flash(socket, :error, "Add at least one shipper SSCC.")}
    else
      {:noreply,
       socket
       |> assign(:confirming?, true)
       |> assign(:idempotency_key, UUID.generate())
       |> assign(
         :pallet_form,
         pallet_form(%{"order_number" => socket.assigns.pallet.suggested_po || ""})
       )
       |> assign(:pallet_error, nil)}
    end
  end

  def handle_event("cancel_confirm", _params, socket) do
    {:noreply, assign(socket, :confirming?, false)}
  end

  def handle_event("create", %{"pallet" => params}, socket) do
    scope = socket.assigns.current_scope

    case PalletPacking.save_pallet(
           scope,
           scope.organization_id,
           socket.assigns.pallet.id,
           socket.assigns.idempotency_key,
           params["order_number"],
           owner(socket)
         ) do
      {:ok, saved} ->
        pallet = find_pallet_by_code(organization_id(socket), saved.sscc)

        {:noreply,
         socket
         |> put_flash(:info, "Pallet SSCC #{saved.sscc} created.")
         |> push_navigate(to: ~p"/manufacturer/aggregations/pallets/#{pallet.id}")}

      {:error, :po_required} ->
        {:noreply,
         socket
         |> assign(:pallet_form, pallet_form(params))
         |> assign(:pallet_error, "Enter an order number for this pallet.")}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:confirming?, false)
         |> put_flash(:error, create_error(reason))
         |> reload_draft()}
    end
  end

  def handle_event("create", _params, socket) do
    {:noreply, put_flash(socket, :error, "Enter the pallet details and try again.")}
  end

  defp organization_id(socket), do: socket.assigns.current_scope.organization_id

  defp owner(socket), do: {:user, socket.assigns.current_scope.user}

  defp load_draft(socket, pallet) do
    organization_id = organization_id(socket)

    shippers =
      Enum.map(pallet.shippers, fn scan ->
        shipper =
          Repo.get_by!(ShipperSscc,
            organization_id: organization_id,
            code: scan.sscc
          )

        {scan, shipper}
      end)

    eligible =
      PalletPacking.list_eligible_shippers(
        organization_id,
        %PalletBox{id: pallet.id, to_gln: pallet.to_gln, site_id: socket.assigns.site.id}
      )

    products = draft_product_names(organization_id, shippers, eligible)

    scanned =
      Enum.map(shippers, fn {scan, shipper} ->
        scan
        |> Map.put(:id, shipper.id)
        |> Map.put(:product, product_name(products, shipper.gtin))
        |> Map.put(:order_number, shipper.order_number)
        |> Map.put(:to_name, party_name(shipper.to_company_name, shipper.to_gln))
        |> Map.put(:to_gln, shipper.to_gln)
        |> Map.put(:to_address, shipper.to_address)
      end)

    pick_list =
      Enum.map(eligible, fn shipper ->
        %{
          id: shipper.id,
          code: shipper.code,
          product: product_name(products, shipper.gtin),
          gtin: shipper.gtin,
          batch: shipper.batch,
          order_number: shipper.order_number,
          count_of_trade_items: shipper.count_of_trade_items,
          to_name: party_name(shipper.to_company_name, shipper.to_gln),
          to_gln: shipper.to_gln
        }
      end)

    origin_address =
      case shippers do
        [{_scan, shipper} | _] -> shipper.from_address
        [] -> nil
      end

    socket
    |> assign(:pallet, pallet)
    |> assign(:origin_address, origin_address)
    |> assign(:destination, destination(pallet, shippers, scanned, pick_list))
    |> assign(:scanned, Enum.reverse(scanned))
    |> assign(:pick_list, pick_list)
    |> assign(:units, scanned |> Enum.map(&(&1.count || 0)) |> Enum.sum())
  end

  defp draft_product_names(organization_id, shippers, eligible) do
    gtins =
      (Enum.map(shippers, fn {_scan, shipper} -> shipper.gtin end) ++
         Enum.map(eligible, & &1.gtin))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    if gtins == [] do
      %{}
    else
      Map.new(
        Repo.all(
          from p in Product,
            where: p.organization_id == ^organization_id and p.gtin in ^gtins,
            select: {p.gtin, p.name}
        )
      )
    end
  end

  defp destination(%{to_gln: gln}, _shippers, _scanned, _pick_list) when gln in [nil, ""],
    do: nil

  defp destination(pallet, shippers, scanned, pick_list) do
    %{
      gln: pallet.to_gln,
      name: destination_name(pallet, shippers, scanned ++ pick_list),
      address: destination_address(shippers)
    }
  end

  defp destination_name(pallet, shippers, units) do
    stored_destination_name(shippers) || pallet.to_name || listed_destination_name(units) ||
      pallet.to_gln
  end

  defp stored_destination_name([{_scan, %{to_company_name: name}} | _])
       when name not in [nil, ""],
       do: name

  defp stored_destination_name(_shippers), do: nil

  defp listed_destination_name([first | _]), do: first.to_name
  defp listed_destination_name([]), do: nil

  defp destination_address([{_scan, shipper} | _]), do: shipper.to_address
  defp destination_address([]), do: nil

  defp filter_shippers(shippers, query) do
    case query |> String.trim() |> String.downcase() do
      "" ->
        shippers

      term ->
        Enum.filter(shippers, fn shipper ->
          [
            shipper.code,
            shipper.product,
            shipper.gtin,
            shipper.batch,
            shipper.order_number,
            shipper.to_name,
            shipper.to_gln
          ]
          |> Enum.any?(&String.contains?(String.downcase(&1 || ""), term))
        end)
    end
  end

  defp reset_list(socket), do: socket |> assign(:query, "") |> assign(:page, 1)

  defp paginate(assigns) do
    matches = filter_shippers(assigns.pick_list, assigns.query)

    matches =
      if assigns.destination,
        do: matches,
        else: Enum.sort_by(matches, &{String.downcase(&1.to_name), &1.to_gln})

    total = length(matches)
    pages = max(ceil(total / @per_page), 1)
    page = min(assigns.page, pages)
    visible = Enum.slice(matches, (page - 1) * @per_page, @per_page)

    assign(assigns,
      visible: visible,
      match_count: total,
      destination_counts: Enum.frequencies_by(matches, & &1.to_gln),
      current_page: page,
      page_count: pages,
      page_from: (page - 1) * @per_page + 1,
      page_to: (page - 1) * @per_page + length(visible)
    )
  end

  defp destination_groups(shippers) do
    shippers
    |> Enum.group_by(& &1.to_gln)
    |> Enum.map(fn {gln, [first | _] = rows} -> %{gln: gln, name: first.to_name, rows: rows} end)
    |> Enum.sort_by(&{String.downcase(&1.name), &1.gln})
  end

  defp po_summary(shippers) do
    shippers
    |> Enum.frequencies_by(&po_label(&1.order_number))
    |> Enum.sort()
  end

  defp po_label(po) do
    case String.trim(po || "") do
      "" -> "No order number"
      value -> value
    end
  end

  defp add_shipper(socket, raw) do
    scope = socket.assigns.current_scope

    case PalletPacking.claim_shipper(
           scope,
           scope.organization_id,
           socket.assigns.pallet.id,
           raw,
           owner(socket)
         ) do
      {:ok, :repeat, scan} ->
        socket
        |> feedback(:error, scan.sscc, "Already on this pallet")
        |> reload_draft()

      {:ok, _status, scan} ->
        socket
        |> reset_list()
        |> feedback(:ok, scan.sscc, added_message(scan))
        |> reload_draft()

      {:error, reason} ->
        code = scanned_code(raw)

        socket
        |> feedback(:error, code, rejection_message(socket, reason, code))
        |> reload_draft()
    end
  end

  defp added_message(scan), do: "Added · #{pluralize(scan.count || 0, "unit")}"

  defp feedback(socket, status, code, message),
    do: assign(socket, :feedback, %{status: status, code: code, message: message})

  defp scanned_code(raw) do
    case Manufacturing.parse_sscc(raw) do
      {:ok, code} -> code
      {:error, _reason} -> raw
    end
  end

  defp rejection_message(socket, reason, code) do
    organization_id = organization_id(socket)
    shipper = Repo.get_by(ShipperSscc, organization_id: organization_id, code: code)

    case {reason, shipper, socket.assigns.destination} do
      {:different_origin, %ShipperSscc{} = shipper, _destination} ->
        "Packed at a different site: #{party_name(shipper.from_company_name, shipper.from_gln)}. " <>
          "This pallet is at #{socket.assigns.site.name}."

      {:different_destination, %ShipperSscc{} = shipper, %{name: name}} ->
        "Different destination: #{party_name(shipper.to_company_name, shipper.to_gln)} " <>
          "(GLN #{shipper.to_gln}). This pallet is for #{name}."

      _ ->
        claim_message(organization_id, reason, code)
    end
  end

  defp edit_failed(socket, :manufacturing_site_required),
    do: leave(socket, mount_error(:manufacturing_site_required))

  defp edit_failed(socket, reason) do
    socket
    |> put_flash(:error, edit_error(reason))
    |> reload_draft()
  end

  defp edit_error(:destination_locked),
    do: "Clear the pallet before changing its destination."

  defp edit_error(:no_shippers_for_destination),
    do: "No shippers at this site are ready for that destination."

  defp edit_error(_reason), do: "The pallet couldn't be updated. Try again."

  defp totals(shippers, units),
    do: "#{pluralize(length(shippers), "shipper")} · #{pluralize(units, "unit")}"

  defp pluralize(1, noun), do: "1 #{noun}"
  defp pluralize(count, noun), do: "#{count} #{noun}s"

  defp product_name(_products, nil), do: "—"
  defp product_name(products, gtin), do: Map.get(products, gtin) || gtin

  defp party_name(name, _gln) when is_binary(name) and name != "", do: name
  defp party_name(_name, gln) when is_binary(gln) and gln != "", do: gln
  defp party_name(_name, _gln), do: "—"

  defp reload_draft(socket) do
    case PalletPacking.get_pallet_box(
           organization_id(socket),
           socket.assigns.pallet.id,
           owner(socket)
         ) do
      {:ok, pallet} -> load_draft(socket, pallet)
      {:error, _reason} -> leave(socket, mount_error(:manufacturing_site_required))
    end
  end

  defp leave(socket, message) do
    socket
    |> put_flash(:error, message)
    |> push_navigate(to: ~p"/manufacturer/aggregations")
  end

  defp mount_error(:manufacturing_site_required),
    do: "Choose a manufacturing site with a GLN to build a pallet."

  defp mount_error(reason) when reason in [:unauthorized, :forbidden],
    do: "You don't have permission to build pallets."

  defp mount_error(_reason), do: "The pallet builder couldn't be opened. Try again."

  defp find_pallet_by_code(organization_id, code) do
    organization_id
    |> Manufacturing.list_pallets()
    |> Enum.find(&(&1.code == code))
  end

  defp maybe_seed(%{assigns: %{seeded?: true}} = socket, _id), do: socket

  defp maybe_seed(socket, id) when id in [nil, ""], do: assign(socket, :seeded?, true)

  defp maybe_seed(socket, id) do
    organization_id = organization_id(socket)
    socket = assign(socket, :seeded?, true)

    with {int, ""} <- Integer.parse(to_string(id)),
         %ShipperSscc{} = shipper <- Manufacturing.get_shipper_sscc(organization_id, int) do
      socket
      |> assign(:back_label, "Back to shipper #{shipper.code}")
      |> add_shipper(shipper.code)
    else
      _ -> socket
    end
  end

  defp pallet_form(params) do
    %{"order_number" => ""}
    |> Map.merge(params)
    |> to_form(as: :pallet)
  end

  defp claim_message(organization_id, reason, code)

  defp claim_message(_organization_id, :unreadable, _code), do: "Could not read that scan."

  defp claim_message(_organization_id, :unknown_shipper, code),
    do: "No shipper with that SSCC #{code}"

  defp claim_message(_organization_id, :shipper_in_transit, _code), do: "In transit"

  defp claim_message(organization_id, :shipper_blocked, code),
    do: blocked_message(organization_id, code)

  defp claim_message(_organization_id, :shipper_not_completed, _code), do: "Not packed yet"

  defp claim_message(_organization_id, :already_aggregated, _code), do: "Already on a pallet"

  defp claim_message(organization_id, :on_shipment, code),
    do: shipment_message(organization_id, code)

  defp claim_message(_organization_id, :empty_shipper, _code), do: "Empty shipper"

  defp claim_message(_organization_id, :already_claimed, _code),
    do: "Being loaded on another pallet"

  defp claim_message(_organization_id, :different_origin, _code),
    do: "Packed at a different site"

  defp claim_message(_organization_id, :manufacturing_site_required, _code),
    do: "Choose a manufacturing site with a GLN to build a pallet."

  defp claim_message(_organization_id, :different_destination, _code),
    do: "Different destination"

  defp claim_message(_organization_id, :missing_destination, _code),
    do: "Shipper has no destination"

  defp claim_message(_organization_id, _reason, _code), do: "That shipper could not be added."

  defp shipment_message(organization_id, code) do
    order =
      Repo.one(
        from i in ShipmentItem,
          join: shipment in Shipment,
          on: shipment.id == i.manufacturer_shipment_id,
          join: shipper in ShipperSscc,
          on: shipper.id == i.manufacturer_shipper_sscc_id,
          where:
            shipment.organization_id == ^organization_id and
              shipper.organization_id == ^organization_id and
              shipper.code == ^code,
          select: shipment.order_number,
          limit: 1
      )

    if order in [nil, ""], do: "Already on shipment", else: "Already on shipment #{order}"
  end

  defp blocked_message(organization_id, code) do
    reason =
      Repo.one(
        from s in ShipperSscc,
          where: s.organization_id == ^organization_id and s.code == ^code,
          select: s.blocked_reason,
          limit: 1
      )

    if reason in [nil, ""], do: "Label blocked", else: "Label blocked: #{reason}"
  end

  defp create_error(:unconfigured),
    do:
      "GS1 isn't set up for your organization. Add your GS1 key in organization settings, then try again."

  defp create_error(reason) when reason in [:unauthorized, :forbidden],
    do: "GS1 rejected your API key. Check it in organization settings, then try again."

  defp create_error(:unavailable),
    do: "We couldn't reach GS1. Your scanned shippers are still here; try again in a moment."

  defp create_error(:manufacturing_site_required),
    do: mount_error(:manufacturing_site_required)

  defp create_error(:empty_pallet),
    do: "Add at least one shipper SSCC before creating the pallet."

  defp create_error(reason)
       when reason in [
              :shipper_in_transit,
              :shipper_blocked,
              :shipper_not_completed,
              :already_aggregated,
              :on_shipment,
              :empty_shipper,
              :already_claimed,
              :different_origin,
              :different_destination,
              :missing_destination
            ],
       do: "A shipper on this pallet is no longer available. Review the shippers and try again."

  defp create_error({:invalid, _message}),
    do: "GS1 couldn't accept the pallet details. Check the scanned shippers and try again."

  defp create_error(_reason),
    do: "We couldn't create the pallet label. Try again in a moment."

  defp back_label(path, _params) do
    case path |> URI.parse() |> Map.get(:path) do
      "/manufacturer/aggregations" -> "Back to Aggregation"
      _ -> ReturnTo.label(path, "Back")
    end
  end

  defp dom_id(code), do: String.replace(code, ~r/[^A-Za-z0-9]/, "")

  attr :code, :string, required: true

  defp sscc(assigns) do
    {head, tail} = String.split_at(assigns.code, -6)
    assigns = assign(assigns, head: head, tail: tail)

    ~H"""
    <span class="font-mono whitespace-nowrap">
      <span class="text-td-ink-2">{@head}</span><span class="font-semibold">{@tail}</span>
    </span>
    """
  end

  attr :shipper, :map, required: true

  defp pick_row(assigns) do
    ~H"""
    <li
      id={"pallet-pick-row-#{@shipper.id}"}
      class="flex items-center justify-between gap-3 border-t border-td-hairline px-4 py-2 text-sm transition-colors hover:bg-td-hover"
    >
      <div class="min-w-0">
        <.sscc code={@shipper.code} />
        <p class="td-note" title={@shipper.gtin && "GTIN #{@shipper.gtin}"}>
          {@shipper.product} · Batch {@shipper.batch || "—"} · {pluralize(
            @shipper.count_of_trade_items || 0,
            "unit"
          )} · {po_label(@shipper.order_number)}
        </p>
      </div>
      <.td_icon_button
        id={"pallet-pick-#{@shipper.id}"}
        label={"Add shipper #{@shipper.code}"}
        phx-click="pick"
        phx-value-id={@shipper.id}
      >
        <:icon><.td_icon name="plus" /></:icon>
      </.td_icon_button>
    </li>
    """
  end

  def render(%{starting?: true} = assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/aggregations"}
      crumb="Build a pallet"
      crumb_parent="Aggregation"
    >
      <div id="pallet-starting" class="td-bnr is-info" role="status">
        <.icon name="hero-arrow-path" class="size-4 motion-safe:animate-spin" />
        <p>Starting a new pallet…</p>
      </div>
    </Layouts.manufacturer_shell>
    """
  end

  def render(assigns) do
    assigns = paginate(assigns)

    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/aggregations"}
      crumb="Build a pallet"
      crumb_parent="Aggregation"
    >
      <.td_back_link id="pallet-back" to={@back_path} label={@back_label} />
      <div class="td-idh">
        <div class="td-idh-text">
          <h1 class="td-idh-title">Build a pallet</h1>
          <p class="td-idh-sub">Add completed shippers going to the same destination.</p>
        </div>
        <p :if={@destination} id="pallet-draft-saved" class="td-note">Draft saved</p>
      </div>

      <div class="td-pad flex flex-col gap-4">
        <section id="pallet-route" class="td-card">
          <div class="flex flex-wrap items-center gap-x-4 gap-y-2 px-4 py-2">
            <div id="pallet-origin" class="flex flex-wrap items-baseline gap-x-2">
              <span class="td-note">From</span>
              <span class="text-sm">{@site.name}</span>
              <span class="td-mono">GLN {@site.gln}</span>
            </div>
            <.td_icon name="arrow-right" class="hidden size-4 text-td-ink-3 sm:block" />
            <div
              :if={@destination}
              id="pallet-destination"
              class="flex flex-wrap items-baseline gap-x-2"
            >
              <span class="td-note">To</span>
              <span class="text-sm">{@destination.name}</span>
              <span class="td-mono">GLN {@destination.gln}</span>
            </div>
            <div
              :if={!@destination}
              id="pallet-destination-empty"
              class="flex flex-wrap items-baseline gap-x-2"
            >
              <span class="td-note">To</span>
              <span class="text-sm">Not set</span>
              <span class="td-note">Choose a destination below, or add a first shipper.</span>
            </div>
            <div :if={@destination} class="ml-auto">
              <.td_button
                :if={@scanned == []}
                id="pallet-change-destination"
                label="Change destination"
                phx-click="clear_pallet"
              />
              <.td_button
                :if={@scanned != []}
                id="pallet-clear"
                label="Clear pallet"
                phx-click="clear_pallet"
                data-confirm="Remove all shippers from this pallet and unlock the destination?"
              />
            </div>
          </div>

          <div class="border-t border-td-hairline px-4 py-2">
            <form id="pallet-scan-form" phx-submit="scan" phx-hook=".PalletScan" autocomplete="off">
              <label for="pallet-scan-input" class="sr-only">Scan or enter shipper SSCC</label>
              <div class="flex items-center gap-2">
                <input
                  id="pallet-scan-input"
                  type="text"
                  name="scan[code]"
                  class="h-10 w-full rounded-lg border border-td-border bg-transparent px-3 text-sm text-td-ink outline-none transition-colors focus:border-td-accent"
                  placeholder="Scan or type a shipper SSCC, then press Enter"
                  autofocus
                />
                <.td_button type="submit" id="pallet-scan-submit" size="lg" label="Add" />
              </div>
            </form>
            <script :type={Phoenix.LiveView.ColocatedHook} name=".PalletScan">
              export default {
                mounted() {
                  const input = this.el.querySelector("input")
                  this.handleEvent("pallet:scanned", () => {
                    input.value = ""
                    input.focus()
                  })
                }
              }
            </script>
            <div id="pallet-scan-feedback" role="status" aria-live="polite">
              <p
                :if={@feedback && @feedback.status == :ok}
                id="pallet-scan-success"
                class="td-ban is-success mt-2"
              >
                <span><span class="font-mono">{@feedback.code}</span> · {@feedback.message}</span>
              </p>
              <p
                :if={@feedback && @feedback.status == :error}
                id={"pallet-rejection-#{dom_id(@feedback.code)}"}
                class="td-ban is-danger mt-2"
              >
                <span><span class="font-mono">{@feedback.code}</span> · {@feedback.message}</span>
              </p>
            </div>
          </div>
        </section>

        <div class={
          @destination && "grid items-start gap-4 min-[1101px]:grid-cols-[minmax(0,1fr)_380px]"
        }>
          <section :if={@destination} id="pallet-panel" class="td-card">
            <.td_card_header title="On this pallet" />
            <p :if={@scanned == []} id="pallet-contents-empty" class="td-empty-inline">
              No shippers yet. Scan one, or add it from the list.
            </p>
            <div :if={@scanned != []} class="overflow-x-auto">
              <.td_data_table
                id="pallet-scanned"
                rows={@scanned}
                row_id={&"pallet-scanned-#{&1.id}"}
              >
                <:col :let={shipper} label="Shipper SSCC">
                  <.sscc code={shipper.sscc} />
                </:col>
                <:col :let={shipper} label="Product">
                  <span title={shipper.gtin && "GTIN #{shipper.gtin}"}>{shipper.product}</span>
                </:col>
                <:col :let={shipper} label="Batch">
                  <span class="font-mono">{shipper.batch_no || "—"}</span>
                </:col>
                <:col :let={shipper} label="Order number">{po_label(shipper.order_number)}</:col>
                <:col :let={shipper} label="Units">
                  <span class="is-num">{shipper.count || 0}</span>
                </:col>
                <:action :let={shipper}>
                  <.td_icon_button
                    id={"pallet-remove-#{shipper.id}"}
                    label={"Remove shipper #{shipper.sscc}"}
                    phx-click="remove"
                    phx-value-id={shipper.id}
                  >
                    <:icon><.td_icon name="x" /></:icon>
                  </.td_icon_button>
                </:action>
              </.td_data_table>
            </div>
          </section>

          <section id="pallet-available" class="td-card">
            <.td_card_header title={
              if(@destination,
                do: "Can also add (#{length(@pick_list)})",
                else: "Available shippers (#{length(@pick_list)})"
              )
            } />
            <form
              :if={@pick_list != []}
              id="pallet-search-form"
              class="px-4 pb-3"
              phx-change="search"
              phx-submit="search"
            >
              <.td_search
                name="q"
                value={@query}
                placeholder={
                  if(@destination,
                    do: "Search SSCC, product, batch, order number",
                    else: "Search destination name, GLN or SSCC"
                  )
                }
                id="pallet-search"
                phx-debounce="150"
              />
            </form>
            <.td_empty
              :if={@pick_list == []}
              id="pallet-pick-empty"
              icon="package"
              title="No shippers available"
              hint={
                if(@destination,
                  do: "No other shippers at this site are ready for this destination.",
                  else: "Completed shippers packed at this site will appear here."
                )
              }
            />
            <p
              :if={@pick_list != [] and @visible == []}
              id="pallet-search-empty"
              class="td-empty-inline"
            >
              No ready shippers match your search.
            </p>

            <ul :if={@destination && @visible != []} id="pallet-pick-list">
              <.pick_row :for={shipper <- @visible} shipper={shipper} />
            </ul>

            <div :if={!@destination && @visible != []} id="pallet-pick-list">
              <div :for={group <- destination_groups(@visible)} id={"pallet-group-#{group.gln}"}>
                <div class="flex flex-wrap items-center justify-between gap-3 border-t border-td-hairline px-4 py-3">
                  <div>
                    <p class="text-sm font-semibold">{group.name}</p>
                    <p class="td-mono">GLN {group.gln}</p>
                    <p class="td-note">{pluralize(@destination_counts[group.gln], "shipper")}</p>
                  </div>
                  <.td_button
                    id={"pallet-destination-#{group.gln}"}
                    label="Choose destination"
                    phx-click="choose_destination"
                    phx-value-to={group.gln}
                  />
                </div>
                <ul>
                  <.pick_row :for={shipper <- group.rows} shipper={shipper} />
                </ul>
              </div>
            </div>

            <.td_pagination
              :if={@page_count > 1}
              id="pallet-pagination"
              from={@page_from}
              to={@page_to}
              total={@match_count}
              noun="shippers"
              current={@current_page}
              pages={@page_count}
              event="page"
            />
          </section>
        </div>
      </div>

      <div :if={@destination} id="pallet-action-bar" class="sticky bottom-0 z-10">
        <div class="td-toolbar justify-between border-t border-td-hairline">
          <span id="pallet-totals" class="text-base font-semibold">
            {totals(@scanned, @units)}
          </span>
          <.td_button
            id="open-create-pallet"
            variant="primary"
            label="Review & create"
            disabled={@scanned == []}
            phx-click="confirm"
          />
        </div>
      </div>

      <.td_modal
        :if={@confirming?}
        id="create-pallet-modal"
        show
        title="Create pallet SSCC"
        subtitle={totals(@scanned, @units)}
        on_cancel={JS.push("cancel_confirm")}
      >
        <:body>
          <p class="td-note">
            Creates the pallet SSCC and reports its contents to EPCIS. No shipment is created.
          </p>
          <div :if={@destination} class="td-g2">
            <div id="pallet-modal-origin">
              <p class="td-k">From</p>
              <p class="text-sm">{@site.name}</p>
              <p class="td-mono">GLN {@site.gln}</p>
              <p class="td-note">{@origin_address}</p>
            </div>
            <div id="pallet-modal-destination">
              <p class="td-k">To</p>
              <p class="text-sm">{@destination.name}</p>
              <p class="td-mono">GLN {@destination.gln}</p>
              <p class="td-note">{@destination.address}</p>
            </div>
          </div>
          <ul id="create-pallet-preview" class="td-stack max-h-40 shrink-0 overflow-y-auto text-sm">
            <li :for={shipper <- @scanned} class="flex flex-wrap justify-between gap-x-3 gap-y-1">
              <.sscc code={shipper.sscc} />
              <span class="td-note">
                {shipper.product}
              </span>
            </li>
          </ul>
          <div :if={length(po_summary(@scanned)) > 1} id="pallet-po-mixed" class="td-ban is-info">
            <div>
              <p>
                These shippers don't share one order number, so none was filled in. Each keeps its own.
              </p>
              <p :for={{po, count} <- po_summary(@scanned)} class="td-note">
                {po}: {pluralize(count, "shipper")}
              </p>
            </div>
          </div>
          <.form
            for={@pallet_form}
            id="pallet-details-form"
            phx-submit="create"
            class="td-stack"
          >
            <.td_input
              field={@pallet_form[:order_number]}
              id="pallet-order-number"
              label="Pallet order number"
              placeholder="e.g. PO-2026-0142"
              required
            />
            <p :if={@pallet_error} id="pallet-details-error" class="td-ban is-danger">
              {@pallet_error}
            </p>
          </.form>
        </:body>
        <:footer>
          <.td_button label="Cancel" phx-click="cancel_confirm" />
          <.td_button
            id="create-pallet-sscc"
            type="submit"
            form="pallet-details-form"
            variant="primary"
            label="Create pallet SSCC"
            phx-disable-with="Creating…"
          />
        </:footer>
      </.td_modal>
    </Layouts.manufacturer_shell>
    """
  end
end
