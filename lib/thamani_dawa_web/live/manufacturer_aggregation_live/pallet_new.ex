defmodule ThamaniDawaWeb.ManufacturerAggregationLive.PalletNew do
  @moduledoc """
  Builds pallets from completed shipper SSCCs for one destination. Selected shippers are claimed onto a
  server-side draft, which survives refresh and is owned by the current user.
  """
  use ThamaniDawaWeb, :live_view

  import Ecto.Query, only: [from: 2]

  alias Ecto.UUID
  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Customers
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
  alias ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel
  alias ThamaniDawaWeb.ReturnTo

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

  @group_page 6
  @card_page 9

  defp draft_assigns(socket, site) do
    socket
    |> assign(:page_title, "Build a pallet")
    |> assign(:site, site)
    |> assign(:feedback, nil)
    |> assign(:query, "")
    |> assign(:page, 1)
    |> assign(:dest_page, 1)
    |> assign(:tab, "scan")
    |> assign(:chip, nil)
    |> assign(:group_by, "batch")
    |> assign(:destination_view, "customer")
    |> assign(:customers_by_gln, customers_by_gln(socket))
    |> assign(:collapsed, MapSet.new())
    |> assign(:open_pallet, nil)
    |> assign(:label_pallet, nil)
    |> assign(:label_shipper, nil)
    |> assign(:order_number, "")
    |> assign(:order_touched?, false)
    |> assign(:pallet_error, nil)
    |> assign(:seeded?, false)
    |> assign(:auto_selected?, false)
    |> assign(:back_path, ~p"/manufacturer/aggregations")
    |> assign(:back_label, "Back to Aggregation")
  end

  defp customers_by_gln(socket) do
    scope = socket.assigns.current_scope

    scope.organization_id
    |> Customers.list_customers(scope.current_site_id)
    |> Map.new(&{&1.gln, &1})
  end

  def handle_params(_params, _url, %{redirected: redirected} = socket)
      when not is_nil(redirected),
      do: {:noreply, socket}

  def handle_params(_params, _url, %{assigns: %{starting?: true}} = socket),
    do: {:noreply, socket}

  def handle_params(params, _url, %{assigns: %{started_draft?: true}} = socket) do
    query =
      Map.take(params, ["sscc", "return_to", "tab", "pallet", "made", "q", "print", "all"])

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
      |> assign_tab(params["tab"])
      |> assign_open_pallet(params["pallet"])
      |> assign_made(params["made"])
      |> assign_print(params["print"])
      |> assign_search(params["q"])
      |> maybe_seed(params["sscc"])
      |> maybe_select_all(params["all"])

    {:noreply, socket}
  end

  defp assign_made(socket, made) do
    ids =
      made
      |> to_string()
      |> String.split(",", trim: true)
      |> Enum.flat_map(fn id ->
        case Integer.parse(id) do
          {int, ""} -> [int]
          _other -> []
        end
      end)

    socket
    |> assign(:made_ids, ids)
    |> assign(:route_pallets, route_pallets(socket, socket.assigns[:destination], ids))
  end

  defp assign_search(socket, q) when is_binary(q) and q != "",
    do: socket |> assign(:chip, q) |> assign(:page, 1) |> assign(:dest_page, 1)

  defp assign_search(socket, _q), do: socket

  defp assign_print(socket, id) do
    case Integer.parse(to_string(id || "")) do
      {int, ""} ->
        assign(socket, :label_pallet, Enum.find(socket.assigns.route_pallets, &(&1.id == int)))

      _ ->
        socket
    end
  end

  defp assign_tab(socket, "select"), do: assign(socket, :tab, "ready")

  defp assign_tab(socket, tab) when tab in ["scan", "ready", "pallets"],
    do: assign(socket, :tab, tab)

  defp assign_tab(socket, _tab), do: socket

  defp assign_open_pallet(socket, id) do
    case Integer.parse(to_string(id || "")) do
      {int, ""} -> assign(socket, :open_pallet, int)
      _ -> socket
    end
  end

  def handle_event("search", %{"q" => query}, socket) do
    {:noreply, socket |> assign(:query, query) |> assign(:page, 1) |> assign(:dest_page, 1)}
  end

  def handle_event("scan", %{"q" => raw}, socket) do
    code = String.trim(raw)

    cond do
      code == "" ->
        {:noreply, socket}

      match?({:ok, _}, Manufacturing.parse_sscc(code)) ->
        {:noreply, socket |> add_shipper(code) |> push_event("pallet:scanned", %{})}

      is_nil(socket.assigns.destination) ->
        case filter_cards(
               destination_cards(socket.assigns.pick_list, socket.assigns.destination_view),
               code
             ) do
          [card] -> choose_destination(assign(socket, :query, code), card.gln)
          _ -> {:noreply, assign(socket, :query, code)}
        end

      true ->
        {:noreply, socket |> assign(:query, code) |> assign(:page, 1)}
    end
  end

  def handle_event("scan_shipper", %{"raw_gs1" => raw}, socket) when is_binary(raw) do
    socket =
      case ThamaniDawa.GS1Decoder.split(raw) do
        [] -> socket
        [code] -> scan_one_shipper(socket, code)
        codes -> scan_many_shippers(socket, codes)
      end

    {:noreply,
     push_event(socket, "scan_feedback", %{ok: match?(%{status: :ok}, socket.assigns.feedback)})}
  end

  def handle_event("scan_shipper", _params, socket), do: {:noreply, socket}

  def handle_event("remove_chip", _params, socket),
    do: {:noreply, socket |> assign(:chip, nil) |> assign(:page, 1) |> assign(:dest_page, 1)}

  def handle_event("remove_shipper", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.scanned, &(to_string(&1.id) == to_string(id))) do
      nil -> {:noreply, socket}
      row -> {:noreply, socket |> release([row]) |> reload_draft()}
    end
  end

  def handle_event("page", %{"to" => to}, socket), do: {:noreply, set_page(socket, :page, to)}

  def handle_event("dest_page", %{"to" => to}, socket),
    do: {:noreply, set_page(socket, :dest_page, to)}

  def handle_event("choose_destination", %{"to" => gln}, socket),
    do: choose_destination(socket, gln)

  def handle_event("clear_pallet", _params, socket) do
    scope = socket.assigns.current_scope

    case PalletPacking.clear_pallet(
           scope,
           scope.organization_id,
           socket.assigns.pallet.id,
           owner(socket)
         ) do
      :ok ->
        {:noreply,
         socket
         |> reset_list()
         |> assign(:feedback, nil)
         |> assign(:tab, "ready")
         |> assign(:open_pallet, nil)
         |> reload_draft()}

      {:error, reason} ->
        {:noreply, edit_failed(socket, reason)}
    end
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.ready, &(to_string(&1.id) == to_string(id))) do
      nil -> {:noreply, socket}
      %{selected?: true} = row -> {:noreply, socket |> release([row]) |> reload_draft()}
      row -> {:noreply, socket |> claim([row]) |> reload_draft()}
    end
  end

  def handle_event("toggle_group", %{"key" => key}, socket) do
    rows =
      socket.assigns.ready
      |> visible_shippers(socket.assigns)
      |> Enum.filter(&(group_key(&1, socket.assigns.group_by) == key))

    socket =
      if rows != [] and Enum.all?(rows, & &1.selected?),
        do: release(socket, rows),
        else: claim(socket, Enum.reject(rows, & &1.selected?))

    {:noreply, reload_draft(socket)}
  end

  def handle_event("select_all", _params, socket) do
    rows = visible_shippers(socket.assigns.pick_list, socket.assigns)
    {:noreply, socket |> claim(rows) |> reload_draft()}
  end

  def handle_event("clear_selection", _params, socket) do
    {:noreply, socket |> release(socket.assigns.scanned) |> reload_draft()}
  end

  def handle_event("group_by", %{"by" => by}, socket) when by in ["batch", "order"] do
    {:noreply,
     socket |> assign(:group_by, by) |> assign(:collapsed, MapSet.new()) |> assign(:page, 1)}
  end

  def handle_event("destination_view", %{"view" => view}, socket)
      when view in ["customer", "location"] do
    {:noreply, socket |> assign(:destination_view, view) |> assign(:dest_page, 1)}
  end

  def handle_event("collapse", %{"key" => key}, socket) do
    collapsed = socket.assigns.collapsed

    collapsed =
      if MapSet.member?(collapsed, key),
        do: MapSet.delete(collapsed, key),
        else: MapSet.put(collapsed, key)

    {:noreply, assign(socket, :collapsed, collapsed)}
  end

  def handle_event("tab", %{"tab" => tab}, socket) when tab in ["scan", "ready", "pallets"] do
    {:noreply, socket |> assign(:tab, tab) |> assign(:feedback, nil)}
  end

  def handle_event("show_label", %{"id" => id}, socket) do
    pallet = Enum.find(socket.assigns.route_pallets, &(to_string(&1.id) == id))
    {:noreply, assign(socket, :label_pallet, pallet)}
  end

  def handle_event("show_shipper_label", %{"id" => id}, socket) do
    row = Enum.find(socket.assigns.ready, &(to_string(&1.id) == to_string(id)))

    shipper =
      case Integer.parse(to_string(id)) do
        {shipper_id, ""} -> Manufacturing.get_shipper_sscc(organization_id(socket), shipper_id)
        _ -> nil
      end

    label = if shipper, do: %{sscc: shipper, product_name: row && row.product}
    {:noreply, assign(socket, :label_shipper, label)}
  end

  def handle_event("close_shipper_label", _params, socket),
    do: {:noreply, assign(socket, :label_shipper, nil)}

  def handle_event("close_label", _params, socket),
    do: {:noreply, assign(socket, :label_pallet, nil)}

  def handle_event("order_change", %{"pallet" => %{"order_number" => po}}, socket) do
    {:noreply,
     socket
     |> assign(:order_number, po)
     |> assign(:order_touched?, true)
     |> assign(:pallet_error, nil)}
  end

  def handle_event("create", %{"pallet" => %{"order_number" => po}}, socket) do
    scope = socket.assigns.current_scope
    socket = assign(socket, :order_number, po)

    case PalletPacking.save_pallet(
           scope,
           scope.organization_id,
           socket.assigns.pallet.id,
           UUID.generate(),
           po,
           owner(socket)
         ) do
      {:ok, saved} ->
        {:noreply, after_save(socket, saved)}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, create_error(reason)) |> reload_draft()}
    end
  end

  defp after_save(socket, saved) do
    organization_id = organization_id(socket)
    pallet = find_pallet_by_code(organization_id, saved.sscc)
    gln = socket.assigns.destination.gln

    next =
      with {:ok, _status, draft} <- PalletPacking.start_pallet(organization_id, owner(socket)),
           :ok <-
             PalletPacking.reopen_destination(
               socket.assigns.current_scope,
               organization_id,
               draft.id,
               gln,
               owner(socket)
             ) do
        query =
          %{
            tab: "pallets",
            pallet: pallet.id,
            print: pallet.id,
            made: Enum.join(Enum.uniq((socket.assigns[:made_ids] || []) ++ [pallet.id]), ",")
          }
          |> then(
            &if(socket.assigns.chip in [nil, ""],
              do: &1,
              else: Map.put(&1, :q, socket.assigns.chip)
            )
          )
          |> then(
            &if(socket.assigns.back_path == ~p"/manufacturer/aggregations",
              do: &1,
              else: Map.put(&1, :return_to, socket.assigns.back_path)
            )
          )

        {~p"/manufacturer/aggregations/pallets/drafts/#{draft.id}?#{query}",
         if(PalletPacking.ready_shippers?(organization_id, owner(socket), gln),
           do: "Pallet SSCC #{saved.sscc} created.",
           else:
             "Pallet SSCC #{saved.sscc} created. Every ready shipper for this destination is now on a pallet."
         )}
      else
        _ ->
          {~p"/manufacturer/aggregations/pallets/#{pallet.id}",
           "Pallet SSCC #{saved.sscc} created."}
      end

    {path, message} = next

    socket
    |> put_flash(:info, message)
    |> push_navigate(to: path)
  end

  defp choose_destination(socket, gln) do
    scope = socket.assigns.current_scope

    case PalletPacking.set_destination(
           scope,
           scope.organization_id,
           socket.assigns.pallet.id,
           gln,
           owner(socket)
         ) do
      :ok ->
        socket =
          if narrow_stock?(socket.assigns.pick_list, gln, socket.assigns.query),
            do: assign(socket, :page, 1),
            else: reset_list(socket)

        {:noreply, socket |> assign(:feedback, nil) |> reload_draft()}

      {:error, reason} ->
        {:noreply, edit_failed(socket, reason)}
    end
  end

  defp set_page(socket, key, to) do
    case Integer.parse(to_string(to)) do
      {page, ""} -> assign(socket, key, max(page, 1))
      _ -> socket
    end
  end

  defp claim(socket, rows) do
    scope = socket.assigns.current_scope

    Enum.reduce(rows, assign(socket, :feedback, nil), fn row, acc ->
      case PalletPacking.claim_shipper(
             scope,
             scope.organization_id,
             acc.assigns.pallet.id,
             row.code,
             owner(acc)
           ) do
        {:ok, _status, _scan} ->
          acc

        {:error, reason} ->
          feedback(acc, :error, row.code, rejection_message(acc, reason, row.code))
      end
    end)
  end

  defp release(socket, rows) do
    scope = socket.assigns.current_scope

    Enum.reduce(rows, assign(socket, :feedback, nil), fn row, acc ->
      case PalletPacking.release_shipper(
             scope,
             scope.organization_id,
             acc.assigns.pallet.id,
             row.code,
             owner(acc)
           ) do
        :ok -> acc
        {:error, reason} -> put_flash(acc, :error, edit_error(reason))
      end
    end)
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

    customers = socket.assigns.customers_by_gln

    scanned =
      Enum.map(shippers, fn {_scan, shipper} -> row(shipper, products, customers, true) end)

    pick_list = Enum.map(eligible, &row(&1, products, customers, false))

    ready = Enum.sort_by(scanned ++ pick_list, &row_order/1)

    destination = destination(pallet, shippers, scanned, pick_list)

    socket
    |> assign(:pallet, pallet)
    |> assign(:destination, destination)
    |> assign(:scanned, scanned)
    |> assign(:pick_list, pick_list)
    |> assign(:ready, ready)
    |> assign(:route_pallets, route_pallets(socket, destination, socket.assigns[:made_ids] || []))
    |> assign_order_number(pallet)
  end

  defp row(shipper, products, customers, selected?) do
    customer = Map.get(customers, shipper.to_gln)

    %{
      id: shipper.id,
      code: shipper.code,
      product: product_name(products, shipper.gtin),
      gtin: shipper.gtin,
      batch: shipper.batch,
      expiry: shipper.expiry_date,
      order_number: shipper.order_number,
      count: shipper.count_of_trade_items || 0,
      created_at: shipper.inserted_at,
      to_name: party_name(shipper.to_company_name, shipper.to_gln),
      to_gln: shipper.to_gln,
      customer_id: customer && customer.id,
      customer_name: customer && customer.name,
      selected?: selected?
    }
  end

  defp route_pallets(_socket, nil, _made_ids), do: []
  defp route_pallets(_socket, _destination, []), do: []

  defp route_pallets(socket, destination, made_ids) do
    socket
    |> organization_id()
    |> Manufacturing.list_route_pallets(socket.assigns.site.gln, destination.gln)
    |> Enum.filter(&(&1.id in made_ids))
  end

  defp assign_order_number(%{assigns: %{order_touched?: true}} = socket, _pallet), do: socket

  defp assign_order_number(socket, pallet),
    do: assign(socket, :order_number, pallet.suggested_po || "")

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
    stored_destination_name(shippers) || listed_destination_name(units) || pallet.to_name ||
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
    case term(query) do
      "" -> shippers
      needle -> Enum.filter(shippers, &shipper_match?(&1, needle))
    end
  end

  defp shipper_match?(shipper, needle) do
    [
      shipper.code,
      shipper.product,
      shipper.gtin,
      shipper.batch,
      shipper.order_number,
      shipper.to_name,
      shipper.to_gln
    ]
    |> Enum.any?(&contains?(&1, needle))
  end

  defp reset_list(socket), do: socket |> assign(:query, "") |> assign(:page, 1)

  defp visible_shippers(rows, assigns) do
    rows
    |> filter_shippers(assigns.chip || "")
    |> filter_shippers(assigns.query)
  end

  defp chip_label(nil, _rows, _from_batch?), do: nil

  defp chip_label(chip, rows, from_batch?) do
    needle = String.downcase(chip)

    if from_batch? or Enum.any?(rows, &(String.downcase(&1.batch || "") == needle)),
      do: "Batch #{chip}",
      else: "Matching “#{chip}”"
  end

  defp destination_cards(shippers, view) do
    shippers
    |> Enum.group_by(& &1.to_gln)
    |> Enum.map(fn {gln, [first | _] = rows} ->
      %{
        gln: gln,
        name: card_name(first, view),
        customer_name: first.customer_name,
        location_name: first.to_name,
        rows: rows,
        batches: card_batches(rows),
        units: rows |> Enum.map(& &1.count) |> Enum.sum(),
        products: rows |> Enum.map(& &1.product) |> Enum.uniq() |> length(),
        match_count: nil,
        narrowed?: false
      }
    end)
    |> Enum.sort_by(&{-length(&1.rows), String.downcase(&1.name)})
  end

  defp card_name(row, "customer"), do: row.customer_name || row.to_name
  defp card_name(row, _view), do: row.to_name

  defp filter_cards(cards, query) do
    case term(query) do
      "" -> cards
      needle -> Enum.flat_map(cards, &filter_card(&1, needle))
    end
  end

  defp filter_card(card, needle) do
    if destination_match?(card, needle) do
      [card]
    else
      matched = Enum.filter(card.rows, &shipper_match?(&1, needle))

      if matched == [] do
        []
      else
        [
          %{
            card
            | batches: card_batches(matched),
              match_count: length(matched),
              narrowed?: length(matched) < length(card.rows)
          }
        ]
      end
    end
  end

  defp destination_match?(card, needle) do
    contains?(card.name, needle) or contains?(card.customer_name, needle) or
      contains?(card.location_name, needle) or contains?(card.gln, needle)
  end

  defp narrow_stock?(pick_list, gln, query) do
    needle = term(query)
    rows = Enum.filter(pick_list, &(&1.to_gln == gln))

    needle != "" and not Enum.any?(rows, &destination_row?(&1, needle)) and
      Enum.any?(rows, &shipper_match?(&1, needle))
  end

  defp destination_row?(row, needle) do
    contains?(row.to_name, needle) or contains?(row.to_gln, needle)
  end

  defp card_batches(rows) do
    rows
    |> Enum.sort_by(&created_key(&1.created_at), :desc)
    |> Enum.map(&"#{&1.product} · #{&1.batch || "—"}")
    |> Enum.uniq()
  end

  defp created_key(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  defp created_key(%NaiveDateTime{} = at),
    do: at |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix(:microsecond)

  defp created_key(_at), do: 0

  defp row_order(row), do: {-created_key(row.created_at), -row.id}

  defp batch_preview(batches) do
    shown = batches |> Enum.take(3) |> Enum.join(", ")
    extra = length(batches) - 3

    if extra > 0, do: shown <> " +" <> number(extra) <> " more", else: shown
  end

  defp term(query), do: query |> to_string() |> String.trim() |> String.downcase()

  attr :text, :string, default: nil
  attr :query, :string, default: ""

  defp highlight(assigns) do
    assigns = assign(assigns, :parts, highlight_parts(assigns.text, assigns.query))

    ~H"""
    <%= for {part, match?} <- @parts do %>
      <mark :if={match?} class="td-match">{part}</mark><span :if={!match?}>{part}</span>
    <% end %>
    """
  end

  defp highlight_parts(nil, _query), do: []

  defp highlight_parts(text, query) do
    case query |> to_string() |> String.trim() do
      "" ->
        [{text, false}]

      needle ->
        ~r/#{Regex.escape(needle)}/iu
        |> Regex.split(text, include_captures: true, trim: true)
        |> Enum.map(&{&1, String.downcase(&1) == String.downcase(needle)})
    end
  end

  defp contains?(value, needle), do: String.contains?(String.downcase(value || ""), needle)

  defp group_key(row, "order"), do: po_label(row.order_number)
  defp group_key(row, _batch), do: "#{row.gtin}|#{row.batch}"

  defp groups(rows, by) do
    rows
    |> Enum.group_by(&group_key(&1, by))
    |> Enum.map(fn {key, members} ->
      members = Enum.sort_by(members, &row_order/1)
      [first | _] = members

      %{
        key: key,
        dom: dom_id(key),
        title: if(by == "order", do: key, else: first.product),
        subtitle: if(by == "order", do: nil, else: batch_subtitle(first)),
        rows: members,
        newest: members |> Enum.map(&created_key(&1.created_at)) |> Enum.max(),
        selected: Enum.count(members, & &1.selected?),
        units: members |> Enum.map(& &1.count) |> Enum.sum()
      }
    end)
    |> Enum.sort_by(&{-&1.newest, String.downcase(&1.title), &1.key})
  end

  defp batch_subtitle(row) do
    [
      "Batch #{row.batch || "—"}",
      row.expiry && "Exp #{Calendar.strftime(row.expiry, "%d %b %Y")}"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp paginate(assigns) do
    if assigns.destination, do: paginate_groups(assigns), else: paginate_cards(assigns)
  end

  defp paginate_groups(assigns) do
    rows = visible_shippers(assigns.ready, assigns)
    all = groups(rows, assigns.group_by)
    {visible, page, pages} = slice(all, assigns.page, @group_page)

    assign(assigns,
      match_rows: rows,
      groups: visible,
      group_count: length(all),
      current_page: page,
      page_count: pages,
      page_from: (page - 1) * @group_page + 1,
      page_to: (page - 1) * @group_page + length(visible),
      summary: summary(assigns.scanned)
    )
  end

  defp paginate_cards(assigns) do
    card_query = if assigns.query in [nil, ""], do: assigns.chip || "", else: assigns.query

    all =
      assigns.pick_list |> destination_cards(assigns.destination_view) |> filter_cards(card_query)

    {visible, page, pages} = slice(all, assigns.dest_page, @card_page)

    assign(assigns,
      cards: visible,
      card_count: length(all),
      current_page: page,
      page_count: pages,
      page_from: (page - 1) * @card_page + 1,
      page_to: (page - 1) * @card_page + length(visible),
      summary: summary(assigns.scanned)
    )
  end

  defp slice(items, page, size) do
    pages = max(ceil(length(items) / size), 1)
    page = min(page, pages)
    {Enum.slice(items, (page - 1) * size, size), page, pages}
  end

  defp summary(rows) do
    lines =
      rows
      |> Enum.group_by(&{&1.product, &1.batch})
      |> Enum.map(fn {{product, batch}, members} ->
        %{
          product: product,
          batch: batch,
          shippers: length(members),
          units: members |> Enum.map(& &1.count) |> Enum.sum()
        }
      end)
      |> Enum.sort_by(&{String.downcase(&1.product), &1.batch || ""})

    %{
      shippers: length(rows),
      units: rows |> Enum.map(& &1.count) |> Enum.sum(),
      products: rows |> Enum.map(& &1.product) |> Enum.uniq() |> length(),
      batches: length(lines),
      lines: lines,
      mixed?: length(lines) > 1
    }
  end

  defp po_label(po) do
    case String.trim(po || "") do
      "" -> "No order number"
      value -> value
    end
  end

  defp toggle_detail(id) do
    JS.toggle_class("is-open", to: "#pallet-detail-panel-#{id}")
    |> JS.toggle_class("is-open", to: "#pallet-view-wrap-#{id}")
    |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "#pallet-view-#{id}")
  end

  defp pallet_units(pallet),
    do: pallet.shipper_ssccs |> Enum.map(&(&1.count_of_trade_items || 0)) |> Enum.sum()

  defp pallet_mixed?(pallet),
    do: pallet.shipper_ssccs |> Enum.map(&{&1.gtin, &1.batch}) |> Enum.uniq() |> length() > 1

  defp shipper_product(shipper) do
    case shipper.batches do
      [%{product: %{name: name}} | _] -> name
      _ -> shipper.gtin || "—"
    end
  end

  defp find_pallet_by_code(organization_id, code) do
    organization_id
    |> Manufacturing.list_pallets()
    |> Enum.find(&(&1.code == code))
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

  defp scan_one_shipper(socket, code) do
    case Manufacturing.parse_sscc(code) do
      {:ok, _sscc} ->
        add_shipper(socket, code)

      {:error, _reason} ->
        feedback(socket, :error, "Not a shipper label", "Scan the SSCC barcode on the shipper.")
    end
  end

  defp scan_many_shippers(socket, codes) do
    codes = Enum.uniq_by(codes, &scanned_code/1)

    {socket, failures} =
      Enum.reduce(codes, {socket, []}, fn code, {socket, failures} ->
        socket = scan_one_shipper(socket, code)

        case socket.assigns.feedback do
          %{status: :error} = fb -> {socket, [{scanned_code(code), fb} | failures]}
          _ -> {socket, failures}
        end
      end)

    added = length(codes) - length(failures)

    if failures == [] do
      feedback(
        socket,
        :ok,
        "Added #{number(added)} shippers",
        "Keep scanning or create the pallet."
      )
    else
      detail =
        failures
        |> Enum.reverse()
        |> Enum.group_by(
          fn {_code, fb} ->
            if fb.code == "Not a shipper label", do: fb.code, else: fb.message
          end,
          fn {code, _fb} -> code end
        )
        |> Enum.map_join(" · ", fn {reason, codes} -> "#{reason}: #{Enum.join(codes, ", ")}" end)

      title =
        if added == 0,
          do: "No shippers added",
          else: "Added #{number(added)} of #{number(length(codes))} shippers"

      feedback(socket, :error, title, detail)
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

  defp pluralize(1, noun), do: "1 #{noun}"
  defp pluralize(count, "batch"), do: "#{number(count)} batches"
  defp pluralize(count, noun), do: "#{number(count)} #{noun}s"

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

  defp maybe_select_all(%{assigns: %{auto_selected?: true}} = socket, _all), do: socket

  defp maybe_select_all(socket, "1") do
    rows = visible_shippers(socket.assigns.pick_list, socket.assigns)

    socket
    |> assign(:auto_selected?, true)
    |> claim(Enum.reject(rows, & &1.selected?))
    |> reload_draft()
  end

  defp maybe_select_all(socket, _all), do: assign(socket, :auto_selected?, true)

  defp claim_message(organization_id, reason, code)

  defp claim_message(_organization_id, :unreadable, _code), do: "Could not read that scan."

  defp claim_message(_organization_id, :unknown_shipper, code),
    do: "No shipper with that SSCC #{code}"

  defp claim_message(organization_id, :shipper_in_transit, code),
    do: in_transit_message(organization_id, code)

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

  defp in_transit_message(organization_id, code) do
    info =
      Repo.one(
        from shipper in ShipperSscc,
          left_join: i in ShipmentItem,
          on: i.manufacturer_shipper_sscc_id == shipper.id,
          left_join: shipment in Shipment,
          on: shipment.id == i.manufacturer_shipment_id,
          where: shipper.organization_id == ^organization_id and shipper.code == ^code,
          order_by: [desc_nulls_last: shipment.shipped_at],
          select: %{
            to: shipper.to_company_name,
            order: shipment.order_number,
            shipped_at: shipment.shipped_at
          },
          limit: 1
      ) || %{}

    to = if info[:to] in [nil, ""], do: "", else: " to #{info.to}"
    order = if info[:order] in [nil, ""], do: "", else: " on order #{info.order}"

    date =
      case info[:shipped_at] do
        %NaiveDateTime{} = at -> " on #{Calendar.strftime(at, "%-d %b %Y")}"
        _ -> ""
      end

    "Already dispatched#{to}#{order}#{date}. Shipped shippers can't go on a pallet."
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
    assigns =
      assigns
      |> paginate()
      |> assign(
        :chip_text,
        chip_label(assigns.chip, assigns.ready, String.contains?(assigns.back_path, "/batches/"))
      )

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
          <p class="td-idh-sub">
            Scan or select shippers going to the same place, then close the pallet to get its SSCC and label.
          </p>
        </div>
      </div>

      <div class="td-pad flex flex-col gap-4">
        <section id="pallet-route" class="td-card">
          <div class="flex flex-wrap items-center">
            <.td_route
              id="pallet-parties"
              compact={false}
              class="min-w-0 flex-1 border-t-0 border-b-0"
              from_name={@site.name}
              from_gln={@site.gln}
              to_name={@destination && @destination.name}
              to_gln={@destination && @destination.gln}
              to_fallback="Set by the first shipper"
            />
            <div :if={@destination} class="px-5 pb-4 sm:pb-0">
              <.td_button
                id="pallet-change-destination"
                label="Change"
                phx-click="clear_pallet"
                data-confirm={
                  @scanned != [] &&
                    "Empty this pallet and choose another destination?"
                }
              />
            </div>
          </div>
        </section>

        <nav id="pallet-tabs" class="td-tabs" aria-label="Pallet builder">
          <.td_tab
            id="pallet-tab-scan"
            label="Scan"
            active={@tab == "scan"}
            phx-click="tab"
            phx-value-tab="scan"
          />
          <.td_tab
            id="pallet-tab-ready"
            label="Select"
            count={if(@destination, do: length(@ready), else: nil)}
            active={@tab == "ready"}
            phx-click="tab"
            phx-value-tab="ready"
          />
          <.td_tab
            id="pallet-tab-pallets"
            label="Pallets"
            count={length(@route_pallets)}
            active={@tab == "pallets"}
            phx-click="tab"
            phx-value-tab="pallets"
          />
        </nav>

        <div
          :if={@tab in ["scan", "ready"]}
          class="grid items-start gap-4 min-[1101px]:grid-cols-[minmax(0,1fr)_340px]"
        >
          <section :if={@tab == "scan"} id="pallet-scan" class="td-card">
            <div class="p-4">
              <label class="td-field" for="pallet-scan-input">
                <span class="td-field-label">Scanner</span>
                <input
                  id="pallet-scan-input"
                  type="text"
                  class="td-field-control h-12 font-mono text-base"
                  placeholder="Scan a shipper label…"
                  autocomplete="off"
                  phx-hook="ScanCapture"
                  data-scan-event="scan_shipper"
                  data-scan-global
                  autofocus
                />
              </label>
              <p class="td-note mt-2 text-xs">
                Scans land here wherever the cursor is. Each shipper goes onto this pallet.
              </p>
            </div>

            <.pallet_feedback feedback={@feedback} />

            <div class="border-t border-td-hairline">
              <.td_card_header
                title="Scanned onto this pallet"
                subtitle={pluralize(length(@scanned), "shipper")}
              />
            </div>
            <.td_empty
              :if={@scanned == []}
              id="pallet-scan-empty"
              icon="barcode"
              title="Nothing scanned yet"
              hint="Scan each shipper label as it goes on the pallet."
            />
            <table :if={@scanned != []} id="pallet-scanned" class="td-rows">
              <thead>
                <tr>
                  <th>Shipper SSCC</th>
                  <th class="hidden sm:table-cell">Product · batch</th>
                  <th class="is-num">Units</th>
                  <th class="td-row-actions"><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={shipper <- Enum.reverse(@scanned)}
                  id={"pallet-scanned-#{shipper.id}"}
                  class="transition-colors hover:bg-td-hover"
                >
                  <td>
                    <.shipper_code shipper={shipper} prefix="pallet-scanned-label" />
                  </td>
                  <td class="td-note hidden sm:table-cell">
                    {shipper.product} · {shipper.batch || "—"}
                  </td>
                  <td class="is-num">
                    {pluralize(shipper.count, "unit")}
                  </td>
                  <td class="w-12 td-row-actions">
                    <button
                      id={"pallet-remove-#{shipper.id}"}
                      type="button"
                      class="inline-grid size-7 cursor-pointer place-items-center rounded-md text-td-ink-3 transition-colors hover:bg-td-danger-tint hover:text-td-danger"
                      aria-label={"Remove shipper #{shipper.code}"}
                      title="Remove from pallet"
                      phx-click="remove_shipper"
                      phx-value-id={shipper.id}
                    >
                      <.td_icon name="x" class="size-4" />
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>
          </section>

          <section :if={@tab == "ready" and is_nil(@destination)} id="pallet-pick" class="td-card">
            <.td_card_header
              title="Where is this pallet going?"
              subtitle="Shippers can only share a pallet if they go to the same place."
            />
            <div class="px-4 pb-3">
              <form id="pallet-destination-search-form" phx-change="search" autocomplete="off">
                <label for="pallet-destination-search" class="sr-only">Search destinations</label>
                <input
                  id="pallet-destination-search"
                  type="search"
                  name="q"
                  value={@query}
                  phx-debounce="150"
                  class="h-10 w-full rounded-lg border border-td-field-edge bg-transparent px-3 text-sm text-td-ink outline-none transition-colors focus:border-td-accent"
                  placeholder="Search destination, product, batch or SSCC"
                />
              </form>
            </div>
            <div :if={@chip_text} class="px-4 pb-3">
              <.filter_chip text={@chip_text} />
            </div>
            <div
              :if={@pick_list != []}
              class="flex items-center gap-2 px-4 pb-3"
              id="pallet-destination-views"
            >
              <span class="td-note mr-1 text-xs font-medium uppercase tracking-wide">Browse by</span>
              <button
                type="button"
                id="pallet-destinations-by-customer"
                phx-click="destination_view"
                phx-value-view="customer"
                class={[
                  "rounded-full px-3 py-1.5 text-xs font-semibold transition",
                  if(@destination_view == "customer",
                    do: "bg-thamani-forest text-white shadow-sm",
                    else: "bg-td-raised text-td-ink-2 hover:bg-td-hover"
                  )
                ]}
              >
                Customers
              </button>
              <button
                type="button"
                id="pallet-destinations-by-location"
                phx-click="destination_view"
                phx-value-view="location"
                class={[
                  "rounded-full px-3 py-1.5 text-xs font-semibold transition",
                  if(@destination_view == "location",
                    do: "bg-thamani-forest text-white shadow-sm",
                    else: "bg-td-raised text-td-ink-2 hover:bg-td-hover"
                  )
                ]}
              >
                Locations
              </button>
            </div>
            <.pallet_feedback feedback={@feedback} />
            <.td_empty
              :if={@pick_list == []}
              id="pallet-pick-empty"
              icon="package"
              title="No shippers available"
              hint="Completed shippers packed at this site will appear here."
            />
            <p
              :if={@pick_list != [] and @cards == []}
              id="pallet-search-empty"
              class="td-empty-inline"
            >
              {if @chip_text && @query in [nil, ""],
                do:
                  "No destination has ready shippers for #{@chip_text}. Remove the filter to see all.",
                else: "No destination with ready shippers matches your search."}
            </p>
            <div
              :if={@cards != []}
              id="pallet-destinations"
              class="grid grid-cols-[repeat(auto-fill,minmax(240px,1fr))] gap-3 px-4 pb-4"
            >
              <button
                :for={card <- @cards}
                id={"pallet-destination-#{card.gln}"}
                type="button"
                phx-click="choose_destination"
                phx-value-to={card.gln}
                class="flex flex-col rounded-td-tile border border-td-hairline bg-td-raised p-4 text-left transition-colors hover:border-td-accent hover:bg-td-accent-tint focus-visible:outline-2 focus-visible:outline-td-accent"
              >
                <p class="truncate text-sm font-medium" title={card.name}>
                  <.highlight text={card.name} query={@query} />
                </p>
                <p
                  :if={
                    (@destination_view == "customer" and card.customer_name) &&
                      card.location_name != card.customer_name
                  }
                  class="mt-1 truncate text-xs text-td-ink-3"
                  title={card.location_name}
                >
                  Location: {card.location_name}
                </p>
                <p
                  :if={@destination_view == "location" and card.customer_name}
                  class="mt-1 truncate text-xs font-medium text-thamani-forest"
                >
                  Customer: {card.customer_name}
                </p>
                <p class="td-mono mt-1 text-xs">
                  GLN <.highlight text={card.gln} query={@query} />
                </p>
                <p
                  id={"pallet-destination-#{card.gln}-batches"}
                  class="td-note mt-2 line-clamp-2 text-xs"
                  title={Enum.join(card.batches, ", ")}
                >
                  <.highlight text={batch_preview(card.batches)} query={@query} />
                </p>
                <p
                  :if={card.narrowed?}
                  id={"pallet-destination-match-#{card.gln}"}
                  class="mt-1 text-xs font-medium text-td-accent"
                >
                  {number(card.match_count)} of {number(length(card.rows))} shippers
                </p>
                <dl class="mt-4 grid grid-cols-3 gap-3 border-t border-td-hairline pt-3">
                  <div class="min-w-0">
                    <dt class="td-note truncate text-xs">Shippers</dt>
                    <dd class="mt-1 text-base font-medium tabular-nums">
                      {number(length(card.rows))}
                    </dd>
                  </div>
                  <div class="min-w-0">
                    <dt class="td-note truncate text-xs">Units</dt>
                    <dd class="mt-1 text-base font-medium tabular-nums">{number(card.units)}</dd>
                  </div>
                  <div class="min-w-0">
                    <dt class="td-note truncate text-xs">Products</dt>
                    <dd class="mt-1 text-base font-medium tabular-nums">{card.products}</dd>
                  </div>
                </dl>
              </button>
            </div>
            <.td_pagination
              :if={@page_count > 1}
              id="pallet-destination-pagination"
              from={@page_from}
              to={@page_to}
              total={@card_count}
              noun="destinations"
              current={@current_page}
              pages={@page_count}
              event="dest_page"
            />
          </section>

          <section :if={@tab == "ready" and @destination} id="pallet-ready" class="td-card">
            <div class="px-4 pt-3">
              <form id="pallet-ready-search-form" phx-change="search" autocomplete="off">
                <label for="pallet-ready-search" class="sr-only">Search shippers</label>
                <input
                  id="pallet-ready-search"
                  type="search"
                  name="q"
                  value={@query}
                  phx-debounce="150"
                  class="h-10 w-full rounded-lg border border-td-field-edge bg-transparent px-3 text-sm text-td-ink outline-none transition-colors focus:border-td-accent"
                  placeholder="Search SSCC, product, batch or order"
                />
              </form>
            </div>
            <div class="flex flex-wrap items-center gap-2 px-4 py-3">
              <.filter_chip :if={@chip_text} text={@chip_text} />
              <.td_segmented>
                <.td_segment
                  id="pallet-group-batch"
                  label="By batch"
                  active={@group_by == "batch"}
                  phx-click="group_by"
                  phx-value-by="batch"
                />
                <.td_segment
                  id="pallet-group-order"
                  label="By order"
                  active={@group_by == "order"}
                  phx-click="group_by"
                  phx-value-by="order"
                />
              </.td_segmented>
              <span id="pallet-match-count" class="td-note">
                {if length(@match_rows) == length(@ready),
                  do: pluralize(length(@ready), "shipper"),
                  else: "#{number(length(@match_rows))} of #{number(length(@ready))} shippers"}
              </span>
              <div class="ml-auto flex gap-2">
                <.td_button
                  :if={(visible = Enum.reject(@match_rows, & &1.selected?)) != []}
                  id="pallet-select-all"
                  label={"Select #{number(length(visible))} shown"}
                  phx-click="select_all"
                />
              </div>
            </div>

            <.pallet_feedback feedback={@feedback} />

            <.td_empty
              :if={@ready == []}
              id="pallet-ready-empty"
              icon="package"
              title="Every shipper is on a pallet"
              hint="Open the Pallets tab to print or review the labels."
            />
            <p :if={@ready != [] and @groups == []} id="pallet-search-empty" class="td-empty-inline">
              No shippers match. Clear the search or the filter.
            </p>

            <div
              :for={group <- @groups}
              id={"pallet-group-#{group.dom}"}
              class="border-t border-td-hairline"
            >
              <div class="flex items-center gap-3 bg-td-wash px-4 py-2.5">
                <input
                  id={"pallet-group-check-#{group.dom}"}
                  type="checkbox"
                  class="size-4 cursor-pointer accent-td-accent"
                  checked={group.selected == length(group.rows)}
                  aria-label={"Select all shippers in #{group.title}"}
                  phx-click="toggle_group"
                  phx-value-key={group.key}
                />
                <button
                  id={"pallet-group-toggle-#{group.dom}"}
                  type="button"
                  class="flex min-w-0 flex-1 items-center gap-2 text-left"
                  aria-expanded={to_string(!MapSet.member?(@collapsed, group.key))}
                  phx-click="collapse"
                  phx-value-key={group.key}
                >
                  <.td_icon
                    name="caret-right"
                    class={
                      if(MapSet.member?(@collapsed, group.key),
                        do: "size-3.5 shrink-0 text-td-ink-2 transition-transform",
                        else: "size-3.5 shrink-0 rotate-90 text-td-ink-2 transition-transform"
                      )
                    }
                  />
                  <span class="truncate text-sm font-medium">{group.title}</span>
                  <span :if={group.subtitle} class="td-note truncate">· {group.subtitle}</span>
                </button>
                <span class="td-note whitespace-nowrap">
                  <span :if={group.selected > 0} class="font-medium text-td-accent">
                    {number(group.selected)} of {number(length(group.rows))} ·
                  </span>
                  <span :if={group.selected == 0}>{pluralize(length(group.rows), "shipper")} ·</span>
                  {number(group.units)} units
                </span>
              </div>
              <table :if={!MapSet.member?(@collapsed, group.key)} class="td-rows">
                <tbody>
                  <tr
                    :for={shipper <- group.rows}
                    id={"pallet-row-#{shipper.id}"}
                    class={[
                      "border-t border-td-hairline transition-colors hover:bg-td-hover",
                      shipper.selected? && "bg-td-accent-tint"
                    ]}
                  >
                    <td class="w-11">
                      <input
                        id={"pallet-select-#{shipper.id}"}
                        type="checkbox"
                        class="size-4 cursor-pointer accent-td-accent"
                        checked={shipper.selected?}
                        aria-label={"Select shipper #{shipper.code}"}
                        phx-click="toggle"
                        phx-value-id={shipper.id}
                      />
                    </td>
                    <td>
                      <.shipper_code shipper={shipper} prefix="pallet-shipper-label" />
                    </td>
                    <td class="td-note hidden sm:table-cell">
                      {if(@group_by == "order",
                        do: "#{shipper.product} · #{shipper.batch || "—"}",
                        else: po_label(shipper.order_number)
                      )}
                    </td>
                    <td class="is-num">
                      {pluralize(shipper.count, "unit")}
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>

            <.td_pagination
              :if={@page_count > 1}
              id="pallet-pagination"
              from={@page_from}
              to={@page_to}
              total={@group_count}
              noun={if(@group_by == "order", do: "orders", else: "batches")}
              current={@current_page}
              pages={@page_count}
              event="page"
            />
          </section>

          <aside id="pallet-builder" class="td-card min-[1101px]:sticky min-[1101px]:top-4">
            <div class="flex items-center justify-between gap-3 px-5 pt-4 pb-3">
              <h2 class="text-sm font-medium">This pallet</h2>
              <.td_button
                :if={@scanned != []}
                id="pallet-clear-selection"
                label="Empty"
                phx-click="clear_selection"
                data-confirm="Take every shipper off this pallet?"
              />
            </div>
            <div class="grid grid-cols-2 gap-x-5 gap-y-4 px-5 pb-4">
              <div class="td-kv">
                <span class="td-kv-label">Shippers</span>
                <span id="pallet-builder-shippers" class="td-kv-value">{number(@summary.shippers)}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">Units</span>
                <span id="pallet-builder-units" class="td-kv-value">{number(@summary.units)}</span>
              </div>
            </div>

            <p :if={@scanned == []} id="pallet-builder-empty" class="td-note px-5 pb-5">
              Scan or select shippers. They add up here.
            </p>

            <div :if={@summary.mixed?} id="pallet-builder-mixed" class="td-ban is-warning mx-5 mb-4">
              <span>Mixed pallet · the label shows Content and Batch as MIXED.</span>
            </div>

            <ul
              :if={@scanned != []}
              id="pallet-builder-lines"
              class="border-t border-td-hairline px-5 py-2 text-sm"
            >
              <li
                :for={line <- @summary.lines}
                class="flex items-center justify-between gap-3 border-b border-td-hairline py-3 last:border-b-0"
              >
                <span class="min-w-0 truncate">
                  {line.product} <span class="td-mono">· {line.batch || "—"}</span>
                </span>
                <span class="td-note whitespace-nowrap">
                  {pluralize(line.shippers, "shipper")} · {pluralize(line.units, "unit")}
                </span>
              </li>
            </ul>

            <.form
              for={%{}}
              as={:pallet}
              id="pallet-details-form"
              phx-change="order_change"
              phx-submit="create"
              class="flex flex-col gap-4 border-t border-td-hairline p-5"
            >
              <.td_input
                id="pallet-order-number"
                name="pallet[order_number]"
                value={@order_number}
                label="Order number"
                optional
                placeholder="e.g. PO-2026-0142"
                state={if(@pallet_error, do: "error", else: "default")}
                hint={@pallet_error}
              />
              <.td_button
                id="create-pallet-sscc"
                type="submit"
                variant="primary"
                size="lg"
                disabled={@scanned == []}
                phx-disable-with="Closing pallet…"
                label={
                  if(@scanned == [],
                    do: "Close pallet & print label",
                    else: "Close pallet & print label · #{pluralize(length(@scanned), "shipper")}"
                  )
                }
              />
              <p class="td-note text-xs">
                Gets the pallet's SSCC from GS1 and opens its label. You can start the next pallet straight away.
              </p>
            </.form>
          </aside>
        </div>

        <section :if={@tab == "pallets"} id="pallet-created" class="td-card">
          <.td_card_header title={
            if(@destination, do: "Pallets for #{@destination.name}", else: "Pallets")
          } />
          <.td_empty
            :if={@route_pallets == []}
            id="pallet-created-empty"
            icon="package"
            title="No pallets closed yet"
            hint="Closed pallets appear here with their label."
          />
          <div :if={@route_pallets != []} class="td-table">
            <table id="pallet-created-table">
              <thead>
                <tr>
                  <th>Pallet SSCC</th>
                  <th class="is-num">Shippers</th>
                  <th class="is-num">Units</th>
                  <th>Contents</th>
                  <th class="td-row-actions"><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody :for={pallet <- @route_pallets} id={"pallet-created-#{pallet.id}"}>
                <tr>
                  <td><.sscc code={pallet.code} /></td>
                  <td class="is-num">{number(length(pallet.shipper_ssccs))}</td>
                  <td class="is-num">{number(pallet_units(pallet))}</td>
                  <td>
                    <.td_badge :if={pallet_mixed?(pallet)} tone="warning" label="Mixed" />
                    <.td_badge :if={!pallet_mixed?(pallet)} tone="success" label="Single batch" />
                  </td>
                  <td class="td-row-actions whitespace-nowrap">
                    <span
                      id={"pallet-view-wrap-#{pallet.id}"}
                      class={["td-expand-toggle", @open_pallet == pallet.id && "is-open"]}
                    >
                      <.td_button
                        id={"pallet-view-#{pallet.id}"}
                        variant="secondary"
                        aria-controls={"pallet-detail-panel-#{pallet.id}"}
                        aria-expanded={to_string(@open_pallet == pallet.id)}
                        phx-click={toggle_detail(pallet.id)}
                      >
                        <span class="td-expand-view">View</span>
                        <span class="td-expand-hide">Hide</span>
                      </.td_button>
                    </span>
                    <.td_button
                      id={"pallet-print-#{pallet.id}"}
                      glyph="printer"
                      label="Print label"
                      phx-click="show_label"
                      phx-value-id={pallet.id}
                    />
                  </td>
                </tr>
                <tr id={"pallet-detail-#{pallet.id}"} class="td-expand-row">
                  <td colspan="5">
                    <div
                      id={"pallet-detail-panel-#{pallet.id}"}
                      class={["td-expand", @open_pallet == pallet.id && "is-open"]}
                    >
                      <div>
                        <div class="grid items-start gap-4 bg-td-wash p-4 min-[1101px]:grid-cols-[minmax(0,1fr)_420px]">
                          <div class="td-card">
                            <.td_card_header
                              title="Shippers on this pallet"
                              subtitle={"#{number(length(pallet.shipper_ssccs))} · #{number(pallet_units(pallet))} units"}
                            />
                            <div class="td-table">
                              <table>
                                <thead>
                                  <tr>
                                    <th>Shipper SSCC</th>
                                    <th>Product</th>
                                    <th>Batch</th>
                                    <th class="is-num">Units</th>
                                  </tr>
                                </thead>
                                <tbody>
                                  <tr :for={shipper <- pallet.shipper_ssccs}>
                                    <td><.sscc code={shipper.code} /></td>
                                    <td>{shipper_product(shipper)}</td>
                                    <td class="td-mono">{shipper.batch || "—"}</td>
                                    <td class="is-num">
                                      {number(shipper.count_of_trade_items || 0)}
                                    </td>
                                  </tr>
                                </tbody>
                              </table>
                            </div>
                          </div>
                          <PalletLabel.sheet pallet={pallet} id_prefix="pallet-preview" />
                        </div>
                      </div>
                    </div>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <ThamaniDawaWeb.ManufacturerSsccLive.Label.modal
        :if={@label_shipper}
        sscc={@label_shipper.sscc}
        product_name={@label_shipper.product_name}
        on_cancel={JS.push("close_shipper_label")}
      />

      <PalletLabel.modal
        :if={@label_pallet}
        pallet={@label_pallet}
        on_cancel={JS.push("close_label")}
      />
    </Layouts.manufacturer_shell>
    """
  end

  attr :text, :string, required: true

  defp filter_chip(assigns) do
    ~H"""
    <span
      id="pallet-filter-chip"
      class="inline-flex h-7 items-center gap-1 rounded-full bg-td-accent-tint pr-1 pl-3 text-xs font-medium text-td-accent"
    >
      {@text}
      <button
        id="pallet-filter-chip-remove"
        type="button"
        class="inline-grid size-5 cursor-pointer place-items-center rounded-full transition-colors hover:bg-td-accent-tint"
        aria-label="Remove filter"
        phx-click="remove_chip"
      >
        <.td_icon name="x" class="size-3" />
      </button>
    </span>
    """
  end

  attr :feedback, :map, default: nil

  defp pallet_feedback(assigns) do
    ~H"""
    <div :if={@feedback} id="pallet-selection-feedback" class="px-4 pb-4" role="status">
      <p :if={@feedback.status == :ok} id="pallet-selection-success" class="td-ban is-success">
        <span><span class="td-mono">{@feedback.code}</span> · {@feedback.message}</span>
      </p>
      <p
        :if={@feedback.status == :error}
        id={"pallet-rejection-#{dom_id(@feedback.code)}"}
        class="td-ban is-danger"
      >
        <span><span class="td-mono">{@feedback.code}</span> · {@feedback.message}</span>
      </p>
    </div>
    """
  end

  attr :shipper, :map, required: true
  attr :prefix, :string, required: true

  defp shipper_code(assigns) do
    ~H"""
    <button
      id={"#{@prefix}-#{@shipper.id}"}
      type="button"
      class="cursor-pointer rounded transition-opacity hover:opacity-70"
      title="Preview label"
      aria-label={"Preview label for shipper #{@shipper.code}"}
      phx-click="show_shipper_label"
      phx-value-id={@shipper.id}
    >
      <.sscc code={@shipper.code} />
    </button>
    """
  end
end
