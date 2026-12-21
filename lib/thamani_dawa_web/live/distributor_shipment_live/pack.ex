defmodule ThamaniDawaWeb.DistributorShipmentLive.Pack do
  @moduledoc """
  Packing a draft shipment on the portal, in two tabs. Pick says what goes:
  one field takes a product
  name (listing matching products with free stock; choosing one shows its stock
  at the origin site by batch (pallets, shippers, loose packs) to add whole
  or add packs from), a GTIN, a pallet or shipper SSCC (added whole) or a
  pack's DataMatrix (added to the break-bulk shipper). Pack says how it
  travels: shippers as they are or on new pallets, and loose packs split
  across break-bulk shippers. Every unit gets a new SSCC on approval.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Packing
  alias ThamaniDawa.GS1Decoder
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.TimeFormat

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    if connected?(socket), do: Distributor.subscribe(socket.assigns.current_scope.organization_id)

    {:ok,
     socket
     |> assign(:find_error, nil)
     |> assign(:pick_check, nil)
     |> assign(:remove_offer, nil)
     |> assign(:serial_hit, nil)
     |> assign(:search_form, to_form(%{"q" => ""}, as: :search))
     |> assign(:results, [])
     |> assign(:product, nil)
     |> assign(:stock, [])
     |> assign(:tab, "pick")
     |> assign(:mode, "whole")
     |> assign(:unit_filter, "")
     |> assign(:selected, MapSet.new())
     |> assign(:selected_packs, MapSet.new())
     |> assign(:open_shippers, MapSet.new())
     |> assign(:open_groups, MapSet.new())
     |> load(id)}
  end

  @impl true
  def handle_params(params, _url, socket) do
    tab = if params["tab"] == "pack", do: "pack", else: "pick"
    {:noreply, assign(socket, :tab, tab)}
  end

  @impl true
  def handle_info({:distributor_shipment, :deleted, id}, socket)
      when id == socket.assigns.shipment.id do
    {:noreply,
     socket
     |> put_flash(:info, "This shipment was deleted.")
     |> push_navigate(to: ~p"/distributor/shipments")}
  end

  def handle_info({:distributor_shipment, _event, id}, socket)
      when id == socket.assigns.shipment.id,
      do: {:noreply, load(socket, id)}

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("find", %{"q" => q}, socket),
    do: handle_event("find", %{"search" => %{"q" => q}}, socket)

  def handle_event("find", %{"search" => %{"q" => q}}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_find(socket, String.trim(q)),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("search", %{"search" => %{"q" => q}}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_search(socket, q),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("select_product", %{"id" => product_id}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_select_product(socket, product_id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("set_mode", %{"mode" => mode}, socket) when mode in ["whole", "break_bulk"] do
    {:noreply,
     socket
     |> clear_find()
     |> assign(:mode, mode)
     |> assign(:product, nil)
     |> assign(:results, [])
     |> assign(:stock, [])}
  end

  def handle_event("break_unit", %{"id" => unit_id}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_break_unit(socket, unit_id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("find_unit", %{"units" => %{"q" => q}}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_find_unit(socket, String.trim(q)),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("filter_units", %{"units" => %{"q" => q}}, socket),
    do:
      {:noreply,
       socket
       |> assign(:unit_filter, q)
       |> assign(:find_error, nil)
       |> assign(:remove_offer, nil)}

  def handle_event("change_product", _params, socket),
    do: {:noreply, socket |> assign(:product, nil) |> assign(:stock, [])}

  def handle_event("add_unit", %{"sscc" => sscc}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_add_unit(socket, sscc),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("take_packs", %{"take" => take}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_take_packs(socket, take),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("tab", %{"tab" => tab}, socket) when tab in ["pick", "pack"] do
    {:noreply,
     push_patch(socket,
       to: ~p"/distributor/shipments/#{socket.assigns.shipment.id}/pack?#{%{tab: tab}}"
     )}
  end

  def handle_event("toggle_select", %{"id" => id}, socket),
    do: {:noreply, update(socket, :selected, &toggle(&1, String.to_integer(id)))}

  def handle_event("select_all_shippers", _params, socket) do
    ids = socket.assigns.shipment.shippers |> Enum.filter(&movable?/1) |> MapSet.new(& &1.id)
    selected = if MapSet.subset?(ids, socket.assigns.selected), do: MapSet.new(), else: ids
    {:noreply, assign(socket, :selected, selected)}
  end

  def handle_event("select_all_packs", %{"id" => id}, socket) do
    id = String.to_integer(id)

    ids =
      socket.assigns.shipment.shippers
      |> Enum.find(%{items: []}, &(&1.id == id))
      |> Map.get(:items)
      |> MapSet.new(& &1.id)

    selected =
      if MapSet.subset?(ids, socket.assigns.selected_packs),
        do: MapSet.difference(socket.assigns.selected_packs, ids),
        else: MapSet.union(socket.assigns.selected_packs, ids)

    {:noreply, assign(socket, :selected_packs, selected)}
  end

  def handle_event("toggle_pack", %{"id" => id}, socket),
    do: {:noreply, update(socket, :selected_packs, &toggle(&1, String.to_integer(id)))}

  def handle_event("toggle_open", %{"id" => id}, socket),
    do: {:noreply, update(socket, :open_shippers, &toggle(&1, String.to_integer(id)))}

  def handle_event("to_pallet", %{"target" => target}, socket) do
    if LiveAuthorization.can?(socket, :dist_aggregate_pallet),
      do: do_to_pallet(socket, target),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("take_off", %{"id" => shipper_id}, socket) do
    if LiveAuthorization.can?(socket, :dist_aggregate_pallet),
      do: do_take_off(socket, shipper_id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("move_packs", %{"target" => target}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_move_packs(socket, target),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("unwrap", %{"id" => pallet_id}, socket) do
    if LiveAuthorization.can?(socket, :dist_aggregate_pallet),
      do: do_unwrap(socket, pallet_id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("remove_packs", %{"ids" => ids}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_remove_packs(socket, String.split(ids, ",", trim: true)),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("toggle_group", %{"key" => key}, socket),
    do: {:noreply, update(socket, :open_groups, &toggle(&1, key))}

  def handle_event("remove", %{"id" => shipper_id}, socket) do
    if LiveAuthorization.can?(socket, :dist_pack_shipper),
      do: do_remove(socket, shipper_id),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("submit", _params, socket) do
    if LiveAuthorization.can?(socket, :dist_shipment_dispatch),
      do: do_submit(socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp do_search(socket, q) do
    scope = socket.assigns.current_scope
    term = String.trim(q)

    results =
      if String.length(term) < 2 or match?({kind, _} when kind != :name, classify(term)) do
        []
      else
        {:ok, results} =
          Distributor.search_pack_products(
            scope,
            scope.organization_id,
            socket.assigns.shipment.id,
            term
          )

        results
      end

    serial_hit =
      if results == [] and String.length(term) >= 2 and match?({:name, _}, classify(term)) do
        case Distributor.find_pack_by_serial(
               scope,
               scope.organization_id,
               socket.assigns.shipment.id,
               term
             ) do
          {:ok, pack} -> pack
          _none -> nil
        end
      end

    {:noreply,
     socket
     |> assign(:search_form, to_form(%{"q" => q}, as: :search))
     |> assign(:serial_hit, serial_hit)
     |> assign(:results, results)
     |> assign(:find_error, nil)
     |> assign(:remove_offer, nil)
     |> assign(:product, nil)
     |> assign(:stock, [])}
  end

  defp classify(code) do
    digits? = Regex.match?(~r/^\d+$/, code)

    cond do
      code == "" ->
        {:name, code}

      match?({:ok, _}, GS1Decoder.extract_sscc(code)) ->
        {:ok, sscc} = GS1Decoder.extract_sscc(code)
        {:sscc, sscc}

      digits? and String.length(code) == 18 ->
        :invalid_sscc

      digits? and String.length(code) in [8, 12, 13, 14] ->
        {:gtin, String.pad_leading(code, 14, "0")}

      digits? and String.length(code) == 16 and String.starts_with?(code, "01") ->
        {:gtin, String.slice(code, 2, 14)}

      true ->
        case GS1Decoder.parse(code) do
          {:ok, %{gtin: gtin, serial: serial}} when is_binary(gtin) and is_binary(serial) ->
            {:pack, code}

          {:ok, %{gtin: gtin}} when is_binary(gtin) ->
            {:gtin, gtin}

          _ ->
            {:name, code}
        end
    end
  end

  defp do_find(socket, ""), do: {:noreply, socket}

  defp do_find(socket, code) do
    case classify(code) do
      {:sscc, sscc} ->
        socket |> clear_find() |> do_add_unit(sscc)

      {:gtin, gtin} ->
        find_by_gtin(socket, gtin)

      {:pack, raw} ->
        add_scanned_pack(socket, raw)

      {:name, _term} ->
        find_by_name(socket, code)

      :invalid_sscc ->
        {:noreply,
         assign(socket, :find_error, "That SSCC's check digit is wrong. Scan it again.")}
    end
  end

  # The field over the received units filters as you type; Enter (or a scanner)
  # adds the unit when the text is a full SSCC.
  defp do_find_unit(socket, code) do
    case classify(code) do
      {:sscc, sscc} ->
        socket |> clear_find() |> do_add_unit(sscc)

      {kind, _code} when kind in [:gtin, :pack] ->
        {:noreply,
         assign(
           socket,
           :find_error,
           "That is a product or pack code, not an SSCC. Use Break bulk to pick single packs."
         )}

      {:name, _term} ->
        {:noreply, assign(socket, :unit_filter, code)}
    end
  end

  # Opens break bulk on what the unit holds, so its product is not searched again.
  defp do_break_unit(socket, unit_id) do
    scope = socket.assigns.current_scope
    unit = Enum.find(socket.assigns.received_units, &(to_string(&1.id) == unit_id))

    products =
      for gtin <- (unit && unit.gtins) || [],
          {:ok, product} <- [
            Distributor.find_pack_product_by_gtin(
              scope,
              scope.organization_id,
              socket.assigns.shipment.id,
              gtin
            )
          ],
          do: product

    product = if match?([_], products), do: hd(products)

    {:noreply,
     socket
     |> clear_find()
     |> assign(:mode, "break_bulk")
     |> assign(:results, products)
     |> assign(:product, product)
     |> load_stock()}
  end

  defp clear_find(socket) do
    socket
    |> assign(:unit_filter, "")
    |> assign(:search_form, to_form(%{"q" => ""}, as: :search))
    |> assign(:find_error, nil)
    |> assign(:remove_offer, nil)
    |> assign(:serial_hit, nil)
  end

  defp find_by_gtin(socket, gtin) do
    scope = socket.assigns.current_scope

    case Distributor.find_pack_product_by_gtin(
           scope,
           scope.organization_id,
           socket.assigns.shipment.id,
           gtin
         ) do
      {:ok, product} ->
        {:noreply,
         socket
         |> clear_find()
         |> assign(:results, [product])
         |> assign(:product, product)
         |> load_stock()}

      {:error, reason} ->
        {:noreply, assign(socket, :find_error, error_message(reason))}
    end
  end

  defp find_by_name(socket, term) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.find_pack_by_serial(scope, scope.organization_id, shipment.id, term) do
      {:ok, pack} ->
        add_scanned_pack(socket, "01" <> pack.gtin <> "21" <> pack.serial)

      {:error, :ambiguous_serial} ->
        {:noreply,
         assign(
           socket,
           :find_error,
           "More than one product has serial #{term}. Scan the pack's barcode instead."
         )}

      {:error, _not_a_serial} ->
        case socket.assigns.results do
          [product] -> {:noreply, socket |> assign(:product, product) |> load_stock()}
          _many -> do_search(socket, term)
        end
    end
  end

  defp add_scanned_pack(socket, raw) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.add_scanned_pack(scope, scope.organization_id, shipment.id, raw, :latest) do
      {:ok, %{serial: serial}} ->
        {:noreply,
         socket
         |> clear_find()
         |> load(shipment.id)
         |> load_stock()
         |> put_flash(:info, "Pack #{serial.serial} added to the break-bulk shipper.")}

      {:error, :already_in_shipment} ->
        {:noreply, pack_already_in(socket, raw)}

      {:error, reason} ->
        {:noreply, assign(socket, :find_error, error_message(reason))}
    end
  end

  defp unit_offer(socket, sscc) do
    case Enum.find(socket.assigns.shipment.shippers, &(&1.name =~ sscc)) do
      nil -> nil
      shipper -> {:unit, shipper.id}
    end
  end

  defp pack_already_in(socket, raw) do
    with {:ok, %{gtin: gtin, serial: serial}} <- GS1Decoder.parse(raw),
         {shipper, item} <- find_item(socket.assigns.shipment, gtin, serial) do
      if shipper.kind == "new_shipper" do
        socket
        |> assign(:find_error, "Pack #{serial} is already in #{unit_title(shipper)}.")
        |> assign(:remove_offer, {:pack, item.id})
      else
        socket
        |> assign(
          :find_error,
          "Pack #{serial} is inside #{unit_title(shipper)}, which is already in this shipment."
        )
        |> assign(:remove_offer, nil)
      end
    else
      _ -> assign(socket, :find_error, "That pack is already in this shipment.")
    end
  end

  defp find_item(shipment, gtin, serial) do
    Enum.find_value(shipment.shippers, fn shipper ->
      case Enum.find(shipper.items, &(&1.gtin == gtin and &1.serial == serial)) do
        nil -> nil
        item -> {shipper, item}
      end
    end)
  end

  defp do_select_product(socket, product_id) do
    case Enum.find(socket.assigns.results, &(to_string(&1.id) == product_id)) do
      nil -> {:noreply, socket}
      product -> {:noreply, socket |> assign(:product, product) |> load_stock()}
    end
  end

  defp load_stock(%{assigns: %{product: nil}} = socket), do: assign(socket, :stock, [])

  defp load_stock(socket) do
    scope = socket.assigns.current_scope

    {:ok, stock} =
      Distributor.pack_product_stock(
        scope,
        scope.organization_id,
        socket.assigns.shipment.id,
        socket.assigns.product.id
      )

    assign(socket, :stock, stock)
  end

  defp do_add_unit(socket, sscc) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.pack_unit(scope, scope.organization_id, shipment.id, sscc, "as_received") do
      {:ok, _shipper} ->
        {:noreply,
         socket
         |> load(shipment.id)
         |> load_stock()
         |> put_flash(:info, "#{sscc} added.")}

      {:error, :already_in_shipment} ->
        {:noreply,
         socket
         |> load_stock()
         |> assign(
           :find_error,
           "#{unit_label(socket, sscc)} #{sscc} is already in this shipment."
         )
         |> assign(:remove_offer, unit_offer(socket, sscc))}

      {:error, reason} ->
        {:noreply, socket |> load_stock() |> assign(:find_error, error_message(reason))}
    end
  end

  defp unit_label(socket, sscc) do
    socket.assigns.shipment.shippers
    |> Enum.find(&(&1.name =~ sscc))
    |> case do
      %{kind: "existing_pallet"} -> "Pallet"
      %{kind: "existing_shipper"} -> "Shipper"
      _other -> "This unit, or the pallet or shipper it belongs to,"
    end
  end

  defp do_take_packs(socket, take) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    with {count, ""} when count > 0 <- Integer.parse(Map.get(take, "count", "")),
         {:ok, source} <- take_source(socket.assigns.stock, take),
         {:ok, _shipper} <-
           Distributor.add_packs(
             scope,
             scope.organization_id,
             shipment.id,
             source,
             count,
             :latest
           ) do
      {:noreply,
       socket
       |> load(shipment.id)
       |> load_stock()
       |> put_flash(
         :info,
         "#{number(count)} #{if count == 1, do: "pack", else: "packs"} added to the break-bulk shipper."
       )}
    else
      {:error, reason} ->
        {:noreply, socket |> load_stock() |> put_flash(:error, error_message(reason))}

      _invalid ->
        {:noreply, put_flash(socket, :error, "Enter how many packs to take.")}
    end
  end

  defp take_source(stock, %{"batch_id" => batch_id} = take) do
    unit_id = Map.get(take, "unit_id", "")

    case Enum.find(stock, &(to_string(&1.batch_id) == batch_id)) do
      nil ->
        {:error, :not_enough_packs}

      batch ->
        if unit_id == "" do
          {:ok, %{batch_id: batch.batch_id, logistic_unit_id: nil}}
        else
          batch
          |> batch_units()
          |> Enum.find(&(to_string(&1.id) == unit_id))
          |> case do
            nil -> {:error, :not_enough_packs}
            unit -> {:ok, %{batch_id: batch.batch_id, logistic_unit_id: unit.id}}
          end
        end
    end
  end

  defp take_source(_stock, _take), do: {:error, :not_enough_packs}

  defp batch_units(batch),
    do:
      Enum.flat_map(batch.pallets, & &1.shippers) ++
        batch.shippers ++ Enum.filter(batch.pallets, &(&1.shippers == []))

  defp addable?(%{status: :active, in_shipment?: false}), do: true
  defp addable?(_unit), do: false

  defp filter_units(units, filter) do
    term = String.trim(filter)

    case classify(term) do
      {_kind, ""} ->
        units

      {:sscc, sscc} ->
        Enum.filter(units, &(&1.sscc == sscc))

      _text ->
        term = String.downcase(term)

        Enum.filter(units, fn unit ->
          [unit.sscc | unit.products ++ unit.batches]
          |> Enum.any?(&String.contains?(String.downcase(&1 || ""), term))
        end)
    end
  end

  # Units that can still ship whole, and those only break bulk can pick from.
  defp unit_groups(units) do
    {ready, broken} = Enum.split_with(units, &(not &1.in_shipment? and not &1.opened?))

    Enum.reject(
      [
        {"ready", "Ready to ship whole", nil, ready},
        {"opened", "Already opened", "Break bulk to pick what is left inside", broken}
      ],
      fn {_key, _title, _hint, units} -> units == [] end
    )
  end

  defp unit_kind_label(%{kind: :pallet}), do: "Pallet"
  defp unit_kind_label(_unit), do: "Shipper"

  defp product_label(product) do
    [product.name, product.strength]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
  end

  defp toggle(set, id),
    do: if(MapSet.member?(set, id), do: MapSet.delete(set, id), else: MapSet.put(set, id))

  defp parse_target("new"), do: :new
  defp parse_target(id), do: String.to_integer(id)

  defp do_to_pallet(socket, target) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment
    ids = MapSet.to_list(socket.assigns.selected)

    case Distributor.move_shippers_to_pallet(
           scope,
           scope.organization_id,
           shipment.id,
           ids,
           parse_target(target)
         ) do
      {:ok, pallet} ->
        {:noreply,
         socket
         |> assign(:selected, MapSet.new())
         |> load(shipment.id)
         |> put_flash(:info, "#{plural(length(ids), "shipper")} put on #{pallet.name}.")}

      {:error, reason} ->
        {:noreply, socket |> load(shipment.id) |> put_flash(:error, error_message(reason))}
    end
  end

  defp do_take_off(socket, shipper_id) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.take_off_pallet(scope, scope.organization_id, shipment.id, shipper_id) do
      {:ok, _shipper} -> {:noreply, load(socket, shipment.id)}
      {:error, reason} -> {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp do_move_packs(socket, target) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment
    ids = MapSet.to_list(socket.assigns.selected_packs)

    case Distributor.move_packs(
           scope,
           scope.organization_id,
           shipment.id,
           ids,
           parse_target(target)
         ) do
      {:ok, shipper} ->
        {:noreply,
         socket
         |> assign(:selected_packs, MapSet.new())
         |> update(:open_shippers, &MapSet.put(&1, shipper.id))
         |> load(shipment.id)
         |> put_flash(:info, "#{plural(length(ids), "pack")} moved to #{shipper.name}.")}

      {:error, reason} ->
        {:noreply, socket |> load(shipment.id) |> put_flash(:error, error_message(reason))}
    end
  end

  defp plural(1, word), do: "1 #{word}"
  defp plural(n, word), do: "#{n} #{word}s"

  defp do_unwrap(socket, pallet_id) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.unwrap_shipment_pallet(scope, scope.organization_id, shipment.id, pallet_id) do
      {:ok, _pallet} ->
        {:noreply,
         socket
         |> load(shipment.id)
         |> put_flash(:info, "Pallet unpacked. Its shippers stay in the shipment.")}

      {:error, reason} ->
        {:noreply, socket |> load(shipment.id) |> put_flash(:error, error_message(reason))}
    end
  end

  defp do_remove(socket, shipper_id) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.remove_packed_unit(scope, scope.organization_id, shipment.id, shipper_id) do
      {:ok, shipper} ->
        {:noreply,
         socket
         |> clear_find()
         |> load(shipment.id)
         |> load_stock()
         |> put_flash(:info, "#{unit_title(shipper)} removed from the shipment.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp do_remove_packs(socket, item_ids) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.remove_packs(scope, scope.organization_id, shipment.id, item_ids) do
      {:ok, count} ->
        {:noreply,
         socket
         |> clear_find()
         |> load(shipment.id)
         |> load_stock()
         |> put_flash(:info, "#{plural(count, "pack")} removed from the shipment.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp do_submit(socket) do
    scope = socket.assigns.current_scope
    shipment = socket.assigns.shipment

    case Distributor.submit_packed_shipment(scope, scope.organization_id, scope.user, shipment.id) do
      {:ok, _shipment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Submitted for approval.")
         |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")}

      {:error, {:invalid, problems}} ->
        {:noreply,
         put_flash(socket, :error, "Fix the shipment first: #{problem_text(problems)}.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, error_message(reason))}
    end
  end

  defp load(socket, id) do
    shipment = Distributor.get_shipment!(socket.assigns.current_scope.organization_id, id)

    if shipment.status == "draft" and is_nil(shipment.assigned_mobile_user_id) do
      top = Enum.filter(shipment.shippers, &is_nil(&1.parent_shipper_id))
      shipper_ids = shipment.shippers |> Enum.filter(&movable?/1) |> MapSet.new(& &1.id)

      item_ids =
        shipment.shippers
        |> Enum.filter(&(&1.kind == "new_shipper"))
        |> Enum.flat_map(& &1.items)
        |> MapSet.new(& &1.id)

      socket
      |> assign(:shipment, shipment)
      |> assign(:page_title, "Pack #{shipment.reference}")
      |> assign(:top_units, top)
      |> assign(:pallets, Enum.filter(shipment.shippers, &(&1.kind == "new_pallet")))
      |> assign(:bulk_shippers, Enum.filter(shipment.shippers, &(&1.kind == "new_shipper")))
      |> assign(:selected, MapSet.intersection(socket.assigns.selected, shipper_ids))
      |> assign(:movable_ids, MapSet.to_list(shipper_ids))
      |> assign(
        :picked_units,
        Enum.filter(shipment.shippers, &(&1.kind in ["existing_shipper", "existing_pallet"]))
      )
      |> assign(:loose_groups, Packing.loose_pack_sources(shipment))
      |> assign(:selected_packs, MapSet.intersection(socket.assigns.selected_packs, item_ids))
      |> assign(:unit_count, shipment.shippers |> Enum.map(&length(&1.items)) |> Enum.sum())
      |> assign(:sscc_count, outgoing_count(shipment))
      |> assign(:received_units, Packing.received_units(shipment))
      |> assign(:pick_check, Distributor.pick_list_check(shipment))
    else
      socket
      |> assign(:shipment, shipment)
      |> put_flash(:error, "This shipment can no longer be packed here.")
      |> push_navigate(to: ~p"/distributor/shipments/#{shipment.id}")
    end
  end

  defp movable?(%{kind: kind, parent_shipper_id: nil}),
    do: kind in ["new_shipper", "existing_shipper"]

  defp movable?(_shipper), do: false

  defp outgoing_count(shipment), do: length(shipment.shippers)

  defp children(shipment, pallet),
    do: Enum.filter(shipment.shippers, &(&1.parent_shipper_id == pallet.id))

  defp unit_total(shipment, %{kind: "new_pallet"} = pallet),
    do: shipment |> children(pallet) |> Enum.map(&length(&1.items)) |> Enum.sum()

  defp unit_total(_shipment, shipper), do: length(shipper.items)

  defp contents_line(shipper) do
    products =
      shipper.items |> Enum.map(& &1.product_name) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    batches = shipper.items |> Enum.map(& &1.batch) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    product =
      case products do
        [] -> "—"
        [one] -> one
        many -> "#{number(length(many))} products"
      end

    case batches do
      [] -> product
      [one] -> "#{product} · #{one}"
      many -> "#{product} · #{number(length(many))} batches"
    end
  end

  defp picked_summary(packs, units, groups) do
    loose = groups |> Enum.map(&length(&1.items)) |> Enum.sum()

    parts =
      [
        units != [] && "#{plural(length(units), "unit")} whole",
        loose > 0 && "#{plural(loose, "loose pack")}"
      ]
      |> Enum.filter(& &1)
      |> Enum.join(", ")

    "#{plural(packs, "pack")}: #{parts}"
  end

  defp unit_title(%{kind: "existing_shipper", name: "Shipper from " <> sscc}),
    do: "Shipper #{sscc}"

  defp unit_title(%{kind: "existing_pallet", name: "Pallet from " <> sscc}), do: "Pallet #{sscc}"
  defp unit_title(shipper), do: shipper.name

  defp kind_note("new_shipper"), do: "New shipper of loose packs"
  defp kind_note("new_pallet"), do: "New pallet"
  defp kind_note(_kind), do: "As received"

  defp outgoing_phrase(shipment) do
    top = Enum.filter(shipment.shippers, &is_nil(&1.parent_shipper_id))
    pallets = Enum.count(top, &(&1.kind in ["new_pallet", "existing_pallet"]))
    shippers = length(top) - pallets

    [pallets > 0 && plural(pallets, "pallet"), shippers > 0 && plural(shippers, "loose shipper")]
    |> Enum.filter(& &1)
    |> Enum.join(" and ")
  end

  defp problem_text(problems) when is_list(problems),
    do: problems |> Enum.map(&problem_message/1) |> Enum.join(" ")

  defp problem_text(problem), do: inspect(problem)

  defp problem_message(%{message: message}), do: message
  defp problem_message(problem), do: inspect(problem)

  defp error_message(:unit_not_found), do: "That SSCC is not in stock at this shipment's site."
  defp error_message(:unit_opened), do: "That unit has been opened. Break bulk to ship its packs."
  defp error_message(:unit_shipped), do: "That unit has already shipped."
  defp error_message(:unit_empty), do: "That unit has nothing left in it."

  defp error_message(:unit_short),
    do: "This shipper was short at receiving. Open it and scan each pack."

  defp error_message(:already_in_shipment), do: "That unit is already in this shipment."
  defp error_message(:duplicate_scan), do: "Some of its packs are already in this shipment."
  defp error_message(:serial_already_shipped), do: "Some of its packs are in another shipment."
  defp error_message(:pallet_has_no_shippers), do: "This pallet has no shippers to move."
  defp error_message(:product_not_in_stock), do: "No free stock of that GTIN at this site."
  defp error_message(:not_in_stock), do: "That pack is not in stock at this site."
  defp error_message({:invalid_scan, _reason}), do: "That code could not be read. Scan it again."
  defp error_message(:no_shippers), do: "Tick the shippers to put on a pallet first."
  defp error_message(:no_packs), do: "Tick the packs to move first."
  defp error_message(:invalid_shipper), do: "That shipper can't be moved."
  defp error_message(:invalid_pack), do: "Only packs in break-bulk shippers can be moved."
  defp error_message(:invalid_target), do: "That pallet or shipper is no longer in the shipment."

  defp error_message(:not_enough_packs), do: "There are not that many free packs left there."
  defp error_message(:held_by_mobile), do: "A mobile user is packing this shipment."
  defp error_message({:invalid_state, _status}), do: "This shipment is no longer a draft."

  defp error_message({:batch_not_accepted, batches}),
    do:
      "GS1 Kenya won't issue SSCC labels for batch #{Enum.join(batches, ", ")}: batch numbers can only use letters and digits. Pick another batch."

  defp error_message(_reason), do: "That did not work. Try again."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/shipments"
      crumb_parent="Shipments"
      crumb={"Pack #{@shipment.reference}"}
    >
      <div class="td-recipe td-list-page td-detail-page !overflow-clip" id="distributor-pack-page">
        <.td_back_link
          id="pack-back"
          to={~p"/distributor/shipments/#{@shipment.id}"}
          label="Back to shipment"
        />
        <.td_page_header
          title={"Pack #{@shipment.reference}"}
          subtitle={"To #{@shipment.destination_company || @shipment.destination_gln || "—"} · from #{@shipment.origin_company || "—"}"}
        >
          <:actions>
            <.td_button
              id="submit-packed-shipment"
              variant={if @tab == "pack", do: "primary", else: "secondary"}
              label="Submit for approval"
              phx-click="submit"
              disabled={@top_units == []}
            />
          </:actions>
        </.td_page_header>

        <nav class="td-tabs overflow-x-auto" id="pack-tabs" aria-label="Packing steps">
          <.td_tab
            id="pack-tab-pick"
            label="Pick"
            active={@tab == "pick"}
            patch={~p"/distributor/shipments/#{@shipment.id}/pack?#{%{tab: "pick"}}"}
          />
          <.td_tab
            id="pack-tab-pack"
            label="Pack"
            count={@unit_count}
            active={@tab == "pack"}
            patch={~p"/distributor/shipments/#{@shipment.id}/pack?#{%{tab: "pack"}}"}
          />
        </nav>

        <div class="td-pad td-stack">
          <.pick_list_progress :if={@pick_check} id="pack-pick-list" check={@pick_check} />
          <div
            :if={@tab == "pick"}
            class="grid items-start gap-4 xl:grid-cols-[minmax(0,1fr)_18rem] 2xl:grid-cols-[minmax(0,1fr)_22rem]"
            id="pack-pick"
          >
            <section class="td-card min-w-0" id="pack-add-stock">
              <div class="flex flex-wrap items-center justify-between gap-3 border-b border-td-hairline px-5 py-3">
                <div>
                  <h2 class="text-sm font-medium">Add stock</h2>
                  <p class="td-note mt-1" id="pack-mode-hint">
                    {if @mode == "whole",
                      do: "Send a pallet or shipper out exactly as it was received.",
                      else: "Pick single packs. They go into a new shipper."}
                  </p>
                </div>
                <div
                  class="td-segmented"
                  role="group"
                  aria-label="How to add stock"
                  id="pack-mode-choice"
                >
                  <button
                    :for={{mode, label} <- [{"whole", "Whole units"}, {"break_bulk", "Break bulk"}]}
                    type="button"
                    id={"pack-mode-#{mode}"}
                    class={["td-segment", @mode == mode && "is-active"]}
                    aria-pressed={to_string(@mode == mode)}
                    phx-click="set_mode"
                    phx-value-mode={mode}
                  >
                    {label}
                  </button>
                </div>
              </div>

              <div :if={@mode == "whole"} id="pack-whole">
                <.form
                  for={%{}}
                  as={:units}
                  id="pack-sscc-form"
                  class="px-5 py-4"
                  phx-change="filter_units"
                  phx-submit="find_unit"
                >
                  <.td_search
                    id="pack-sscc"
                    class="is-wide"
                    name="units[q]"
                    value={@unit_filter}
                    placeholder="Scan an SSCC to add it, or filter by product or batch"
                    aria-label="Scan an SSCC to add it, or filter by product or batch"
                    phx-debounce="150"
                    autocomplete="off"
                    autofocus
                  />
                  <div
                    :if={@find_error}
                    class="flex flex-wrap items-center gap-3 pt-2"
                    role="alert"
                  >
                    <p id="pack-sscc-error" class="td-field-error">{@find_error}</p>
                    <.td_button
                      :if={match?({:unit, _}, @remove_offer)}
                      id="pack-sscc-remove-offered"
                      label="Remove it from the shipment"
                      phx-click="remove"
                      phx-value-id={elem(@remove_offer, 1)}
                    />
                  </div>
                </.form>

                <% units = filter_units(@received_units, @unit_filter) %>
                <.td_empty
                  :if={units == []}
                  id="pack-units-empty"
                  icon="cube"
                  title={
                    if @received_units == [],
                      do: "No pallets or shippers left to add",
                      else: "Nothing matches that search"
                  }
                  hint={
                    if @received_units == [],
                      do: "Use Break bulk to pick loose packs instead.",
                      else: "Check the SSCC, product or batch."
                  }
                />
                <div :if={units != []} class="overflow-x-auto border-t border-td-hairline">
                  <table class="td-rows" id="pack-units">
                    <thead>
                      <tr>
                        <th>Product</th>
                        <th>Batch</th>
                        <th class="is-num">Packs</th>
                        <th><span class="sr-only">Actions</span></th>
                      </tr>
                    </thead>
                    <tbody
                      :for={{key, title, hint, group} <- unit_groups(units)}
                      id={"pack-units-#{key}"}
                    >
                      <tr class="bg-td-wash">
                        <td colspan="4">
                          <span class="font-medium">{title}</span>
                          <span class="td-note">
                            · {number(length(group))}{if hint, do: " · #{hint}"}
                          </span>
                        </td>
                      </tr>
                      <tr :for={unit <- group} id={"pack-unit-#{unit.id}"}>
                        <td>
                          {Enum.join(unit.products, ", ")}
                          <.td_badge
                            :if={unit.in_shipment?}
                            tone="success"
                            label="Partly in this shipment"
                          />
                          <span class="td-sub">
                            {unit_kind_label(unit)} <span class="td-mono">{unit.sscc}</span>
                          </span>
                        </td>
                        <td>
                          {Enum.join(unit.batches, ", ")}
                          <span :if={unit.expiry_date} class="td-sub">
                            Expires {TimeFormat.date(unit.expiry_date)}
                          </span>
                        </td>
                        <td class="is-num">
                          {number(unit.packs)}
                          <span :if={unit.shippers > 0} class="td-sub">
                            {plural(unit.shippers, "shipper")}
                          </span>
                        </td>
                        <td class="td-row-actions sticky right-0 bg-td-surface">
                          <.td_button
                            :if={key == "ready"}
                            id={"pack-unit-add-#{unit.id}"}
                            glyph="plus"
                            label="Add"
                            aria-label={"Add #{unit_kind_label(unit)} #{unit.sscc}"}
                            phx-click="add_unit"
                            phx-value-sscc={unit.sscc}
                          />
                          <.td_button
                            :if={key == "opened"}
                            id={"pack-unit-bulk-#{unit.id}"}
                            label="Break bulk"
                            aria-label={"Break bulk from #{unit_kind_label(unit)} #{unit.sscc}"}
                            phx-click="break_unit"
                            phx-value-id={unit.id}
                          />
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </div>

              <div
                :if={@mode == "break_bulk"}
                class="td-pad td-stack"
                id="pack-break-bulk"
              >
                <.form for={@search_form} id="pack-search-form" phx-change="search" phx-submit="find">
                  <.td_search
                    id="pack-search"
                    class="is-wide"
                    name={@search_form[:q].name}
                    value={@search_form[:q].value}
                    placeholder="Scan a pack barcode, or type a serial, GTIN or product name"
                    phx-debounce="250"
                    autocomplete="off"
                    autofocus
                  />
                  <div :if={@find_error} class="flex flex-wrap items-center gap-3 pt-2">
                    <p id="pack-find-error" class="td-field-error">{@find_error}</p>
                    <.td_button
                      :if={match?({:unit, _}, @remove_offer)}
                      id="pack-remove-offered"
                      label="Remove it from the shipment"
                      phx-click="remove"
                      phx-value-id={elem(@remove_offer, 1)}
                    />
                    <.td_button
                      :if={match?({:pack, _}, @remove_offer)}
                      id="pack-remove-offered"
                      label="Remove it from the shipment"
                      phx-click="remove_packs"
                      phx-value-ids={elem(@remove_offer, 1)}
                    />
                  </div>
                </.form>

                <%= cond do %>
                  <% @serial_hit -> %>
                    <div
                      class="flex flex-wrap items-center justify-between gap-3"
                      id="pack-serial-hit"
                    >
                      <div>
                        <div class="font-medium">
                          Pack <span class="font-mono">{@serial_hit.serial}</span>
                        </div>
                        <div class="td-note">
                          {@serial_hit.product_name} · {@serial_hit.batch_no}{if @serial_hit.source_sscc,
                            do: " · in shipper #{@serial_hit.source_sscc}"}
                        </div>
                      </div>
                      <.td_button
                        id="pack-add-serial"
                        variant="primary"
                        label="Add pack (Enter)"
                        phx-click="find"
                        phx-value-q={@serial_hit.serial}
                      />
                    </div>
                  <% @product -> %>
                    <div class="flex items-center justify-between gap-3" id="pack-product">
                      <div>
                        <div class="font-medium">{product_label(@product)}</div>
                        <div class="td-note">{plural(@product.packs, "pack")} free</div>
                      </div>
                      <.td_button id="pack-change-product" label="Change" phx-click="change_product" />
                    </div>
                  <% @results != [] -> %>
                    <div class="td-stack" id="pack-results">
                      <button
                        :for={product <- @results}
                        type="button"
                        id={"pack-result-#{product.id}"}
                        class="td-option"
                        phx-click="select_product"
                        phx-value-id={product.id}
                      >
                        <span class="td-option-title">{product_label(product)}</span>
                        <span class="td-note">
                          {if product.brand_name, do: "#{product.brand_name} · "}{product.packs} packs free
                        </span>
                      </button>
                    </div>
                  <% @find_error == nil and String.length(String.trim(@search_form[:q].value || "")) >= 2 and match?({:name, _}, classify(String.trim(@search_form[:q].value))) -> %>
                    <p class="td-note" id="pack-no-results">No free stock matches that name.</p>
                  <% true -> %>
                <% end %>
              </div>

              <div :if={@mode == "break_bulk" and @product} class="overflow-x-auto" id="pack-stock">
                <table class="td-rows">
                  <thead>
                    <tr>
                      <th>Stock</th>
                      <th class="is-num">Packs</th>
                      <th>Ship whole</th>
                      <th>Pick packs</th>
                    </tr>
                  </thead>
                  <%= for batch <- @stock do %>
                    <tbody id={"pack-batch-#{batch.batch_id}"}>
                      <tr class="bg-td-wash">
                        <td colspan="4">
                          <span class="font-medium">Batch {batch.batch_no}</span>
                          <span class="td-note">
                            · expires {TimeFormat.date(batch.expiry_date)} · {plural(
                              batch.packs,
                              "pack"
                            )} free
                          </span>
                          <span :if={batch.in_shipment > 0} class="td-note">
                            · {batch.in_shipment} already in this shipment
                          </span>
                          <span
                            :if={not batch.sscc_ok?}
                            class="block td-field-error"
                            id={"pack-batch-blocked-#{batch.batch_id}"}
                          >
                            Can't ship: GS1 Kenya only issues SSCC labels for batch numbers made of letters and digits.
                          </span>
                        </td>
                      </tr>
                      <%= for pallet <- batch.pallets do %>
                        <.stock_row
                          unit={pallet}
                          batch={batch}
                          label="Pallet"
                          detail={plural(length(pallet.shippers), "shipper")}
                          take?={pallet.shippers == []}
                        />
                        <.stock_row
                          :for={shipper <- pallet.shippers}
                          unit={shipper}
                          batch={batch}
                          label="↳ Shipper"
                          indent
                          take?
                          whole?={not pallet.in_shipment?}
                        />
                      <% end %>
                      <.stock_row
                        :for={shipper <- batch.shippers}
                        unit={shipper}
                        batch={batch}
                        label="Shipper"
                        take?
                      />
                      <tr :if={batch.loose > 0} id={"pack-loose-#{batch.batch_id}"}>
                        <td>Loose packs</td>
                        <td class="is-num">{number(batch.loose)}</td>
                        <td></td>
                        <td>
                          <.take_form :if={batch.sscc_ok?} batch={batch} unit_id="" max={batch.loose} />
                        </td>
                      </tr>
                    </tbody>
                  <% end %>
                  <tbody :if={@stock == []}>
                    <tr>
                      <td colspan="4" class="td-note">No free stock left for this product.</td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </section>

            <aside class="min-w-0 xl:sticky xl:top-4" aria-label="In this shipment">
              <section :if={@top_units == []} class="td-card" id="pack-picked-empty">
                <.td_card_header title="In this shipment" />
                <.td_empty
                  icon="cube"
                  title="Nothing added yet"
                  hint="Stock you add shows up here."
                />
              </section>

              <section :if={@top_units != []} class="td-card" id="pack-picked">
                <.td_card_header
                  title="In this shipment"
                  subtitle={picked_summary(@unit_count, @picked_units, @loose_groups)}
                />
                <ul
                  class="divide-y divide-td-hairline overflow-y-auto xl:max-h-[calc(100vh-20rem)]"
                  id="pack-picked-units"
                >
                  <li
                    :for={unit <- @picked_units}
                    id={"picked-unit-#{unit.id}"}
                    class="flex items-start gap-3 px-5 py-3"
                  >
                    <div class="min-w-0 flex-1">
                      <p class="truncate text-sm font-medium" title={contents_line(unit)}>
                        {contents_line(unit)}
                      </p>
                      <p class="td-note mt-1 break-words">{unit_title(unit)}</p>
                      <p class="td-note mt-1 tabular-nums">
                        {plural(length(unit.items), "pack")}, whole
                      </p>
                    </div>
                    <button
                      type="button"
                      id={"remove-packed-unit-#{unit.id}"}
                      class="td-icon-btn shrink-0"
                      aria-label={"Remove #{unit_title(unit)}"}
                      title="Remove"
                      phx-click="remove"
                      phx-value-id={unit.id}
                    >
                      <.td_icon name="x" />
                    </button>
                  </li>
                  <li
                    :for={group <- @loose_groups}
                    id={"picked-group-#{group.key}"}
                    class="px-5 py-3"
                  >
                    <% open? = MapSet.member?(@open_groups, group.key) %>
                    <div class="flex items-start gap-3">
                      <div class="min-w-0 flex-1">
                        <p
                          class="truncate text-sm font-medium"
                          title={"#{group.product_name} · #{group.batch}"}
                        >
                          {group.product_name} · {group.batch}
                        </p>
                        <p class="td-note mt-1 break-words">
                          Loose packs{if group.source_sscc, do: " from shipper #{group.source_sscc}"}
                        </p>
                        <button
                          type="button"
                          id={"toggle-group-#{group.key}"}
                          class="td-note mt-1 inline-flex items-center gap-1 tabular-nums underline decoration-dotted underline-offset-4"
                          aria-expanded={to_string(open?)}
                          phx-click="toggle_group"
                          phx-value-key={group.key}
                        >
                          {plural(length(group.items), "pack")}, {if open?,
                            do: "hide serials",
                            else: "show serials"}
                          <.td_icon name={if open?, do: "caret-up", else: "caret-down"} />
                        </button>
                      </div>
                      <button
                        type="button"
                        id={"remove-group-#{group.key}"}
                        class="td-icon-btn shrink-0"
                        aria-label={"Remove #{plural(length(group.items), "loose pack")} of #{group.product_name}"}
                        title="Remove"
                        phx-click="remove_packs"
                        phx-value-ids={Enum.map_join(group.items, ",", & &1.id)}
                      >
                        <.td_icon name="x" />
                      </button>
                    </div>
                    <ul :if={open?} class="mt-2 border-l border-td-hairline pl-3">
                      <li
                        :for={item <- group.items}
                        id={"picked-item-#{item.id}"}
                        class="flex items-center justify-between gap-3"
                      >
                        <span class="min-w-0 truncate font-mono text-td-12" title={item.serial}>
                          {item.serial}
                        </span>
                        <button
                          type="button"
                          id={"remove-item-#{item.id}"}
                          class="td-icon-btn shrink-0"
                          aria-label={"Remove pack #{item.serial}"}
                          title="Remove"
                          phx-click="remove_packs"
                          phx-value-ids={item.id}
                        >
                          <.td_icon name="x" />
                        </button>
                      </li>
                    </ul>
                  </li>
                </ul>
                <div class="grid border-t border-td-hairline px-5 py-4">
                  <.td_button
                    id="pack-go-pack"
                    variant="primary"
                    label="Continue to Pack"
                    patch={~p"/distributor/shipments/#{@shipment.id}/pack?#{%{tab: "pack"}}"}
                  />
                </div>
              </section>
            </aside>
          </div>

          <section :if={@tab == "pack"} class="td-card" id="pack-contents">
            <.td_card_header
              title="How it travels"
              subtitle={"#{plural(@unit_count, "pack")} leave as #{outgoing_phrase(@shipment)}. Each gets a new SSCC label on approval."}
            />

            <div :if={@top_units == []} class="td-pad td-note" id="pack-empty">
              Nothing picked yet. Add stock on the Pick tab.
            </div>

            <p
              :if={
                @top_units != [] and MapSet.size(@selected) == 0 and MapSet.size(@selected_packs) == 0
              }
              class="td-pad td-note border-b border-td-hairline"
              id="pack-hint"
            >
              Shippers travel as they are. Tick loose shippers to put them on a pallet, or open a
              loose-pack shipper's count to move its packs.
            </p>

            <div
              :if={MapSet.size(@selected) > 0}
              class="flex flex-row flex-wrap items-center justify-start gap-2 px-4 py-3 border-b border-td-hairline"
              id="pack-pallet-bar"
            >
              <span class="td-note">Put {plural(MapSet.size(@selected), "shipper")} on</span>
              <.td_button
                :for={pallet <- @pallets}
                id={"pack-to-pallet-#{pallet.id}"}
                label={pallet.name}
                phx-click="to_pallet"
                phx-value-target={pallet.id}
              />
              <.td_button
                id="pack-to-new-pallet"
                variant="primary"
                label="New pallet"
                phx-click="to_pallet"
                phx-value-target="new"
              />
            </div>

            <div
              :if={MapSet.size(@selected_packs) > 0}
              class="flex flex-row flex-wrap items-center justify-start gap-2 px-4 py-3 border-b border-td-hairline"
              id="pack-move-bar"
            >
              <span class="td-note">Move {plural(MapSet.size(@selected_packs), "pack")} to</span>
              <.td_button
                :for={shipper <- @bulk_shippers}
                id={"pack-move-to-#{shipper.id}"}
                label={shipper.name}
                phx-click="move_packs"
                phx-value-target={shipper.id}
              />
              <.td_button
                id="pack-move-to-new"
                variant="primary"
                label="New shipper"
                phx-click="move_packs"
                phx-value-target="new"
              />
            </div>

            <div :if={@top_units != []} class="overflow-x-auto">
              <table class="td-rows" id="pack-units">
                <thead>
                  <tr>
                    <th class="w-8">
                      <label
                        :if={@movable_ids != []}
                        class="td-check"
                        for="pack-select-all"
                      >
                        <input
                          type="checkbox"
                          id="pack-select-all"
                          aria-label="Select all loose shippers"
                          title="Select all loose shippers"
                          checked={Enum.all?(@movable_ids, &MapSet.member?(@selected, &1))}
                          phx-click="select_all_shippers"
                        />
                      </label>
                    </th>
                    <th>Unit</th>
                    <th>Product · batch</th>
                    <th class="is-num">Packs</th>
                    <th></th>
                  </tr>
                </thead>
                <%= for unit <- @top_units do %>
                  <tbody id={"packed-group-#{unit.id}"}>
                    <%= if unit.kind == "new_pallet" do %>
                      <tr id={"packed-unit-#{unit.id}"} class="bg-td-wash">
                        <td></td>
                        <td>
                          <span class="font-medium">{unit.name}</span>
                          <span class="block td-note text-td-12">New pallet</span>
                        </td>
                        <td class="td-note">
                          {plural(length(children(@shipment, unit)), "shipper")}
                        </td>
                        <td class="is-num">{number(unit_total(@shipment, unit))}</td>
                        <td class="td-row-actions">
                          <.td_button
                            id={"unwrap-pallet-#{unit.id}"}
                            label="Unpack"
                            tip="Take every shipper off; they stay in the shipment"
                            phx-click="unwrap"
                            phx-value-id={unit.id}
                          />
                        </td>
                      </tr>
                      <.shipper_rows
                        :for={child <- children(@shipment, unit)}
                        shipper={child}
                        on_pallet
                        selected={@selected}
                        selected_packs={@selected_packs}
                        open={MapSet.member?(@open_shippers, child.id)}
                      />
                    <% else %>
                      <.shipper_rows
                        shipper={unit}
                        selected={@selected}
                        selected_packs={@selected_packs}
                        open={MapSet.member?(@open_shippers, unit.id)}
                      />
                    <% end %>
                  </tbody>
                <% end %>
              </table>
            </div>
          </section>
        </div>
      </div>
    </Layouts.distributor_shell>
    """
  end

  attr :shipper, :map, required: true
  attr :on_pallet, :boolean, default: false
  attr :selected, :any, required: true
  attr :selected_packs, :any, required: true
  attr :open, :boolean, default: false

  defp shipper_rows(assigns) do
    ~H"""
    <tr id={"packed-unit-#{@shipper.id}"}>
      <td>
        <label
          :if={movable?(@shipper)}
          class="td-check"
          for={"pack-select-#{@shipper.id}"}
        >
          <input
            type="checkbox"
            id={"pack-select-#{@shipper.id}"}
            aria-label={"Select #{@shipper.name}"}
            checked={MapSet.member?(@selected, @shipper.id)}
            phx-click="toggle_select"
            phx-value-id={@shipper.id}
          />
        </label>
      </td>
      <td class={[@on_pallet && "pl-8"]}>
        <span :if={@on_pallet} class="td-note">↳</span>
        <span class="font-medium">{unit_title(@shipper)}</span>
        <span class={["block td-note text-td-12", @on_pallet && "pl-4"]}>
          {kind_note(@shipper.kind)}
        </span>
      </td>
      <td class="max-w-[28rem] truncate" title={contents_line(@shipper)}>
        {contents_line(@shipper)}
      </td>
      <td class="is-num">
        <button
          :if={@shipper.kind == "new_shipper"}
          type="button"
          id={"toggle-packs-#{@shipper.id}"}
          class="inline-flex items-center gap-1 underline decoration-dotted underline-offset-4"
          aria-expanded={to_string(@open)}
          title={if @open, do: "Hide packs", else: "Show packs"}
          phx-click="toggle_open"
          phx-value-id={@shipper.id}
        >
          {number(length(@shipper.items))}
          <.td_icon name={if @open, do: "caret-up", else: "caret-down"} />
        </button>
        <span :if={@shipper.kind != "new_shipper"}>{number(length(@shipper.items))}</span>
      </td>
      <td class="td-row-actions">
        <.td_button
          :if={@on_pallet}
          id={"take-off-#{@shipper.id}"}
          label="Take off pallet"
          phx-click="take_off"
          phx-value-id={@shipper.id}
        />
      </td>
    </tr>
    <tr :if={@open and @shipper.kind == "new_shipper"} id={"packed-items-all-#{@shipper.id}"}>
      <td></td>
      <td colspan="4" class={[@on_pallet && "pl-12", !@on_pallet && "pl-8"]}>
        <label class="td-check" for={"pack-items-all-#{@shipper.id}"}>
          <input
            type="checkbox"
            id={"pack-items-all-#{@shipper.id}"}
            checked={
              @shipper.items != [] and
                Enum.all?(@shipper.items, &MapSet.member?(@selected_packs, &1.id))
            }
            phx-click="select_all_packs"
            phx-value-id={@shipper.id}
          />
          <span class="td-note">Select all {number(length(@shipper.items))} packs</span>
        </label>
      </td>
    </tr>
    <tr
      :for={item <- @shipper.items}
      :if={@open and @shipper.kind == "new_shipper"}
      id={"packed-item-#{item.id}"}
    >
      <td></td>
      <td colspan="4" class={[@on_pallet && "pl-12", !@on_pallet && "pl-8"]}>
        <label class="td-check" for={"pack-item-#{item.id}"}>
          <input
            type="checkbox"
            id={"pack-item-#{item.id}"}
            checked={MapSet.member?(@selected_packs, item.id)}
            phx-click="toggle_pack"
            phx-value-id={item.id}
          />
          <span>
            <span class="font-mono text-td-12">{item.serial}</span>
            <span class="td-note">· {item.product_name} · {item.batch}</span>
          </span>
        </label>
      </td>
    </tr>
    """
  end

  attr :unit, :map, required: true
  attr :batch, :map, required: true
  attr :label, :string, required: true
  attr :detail, :string, default: nil
  attr :indent, :boolean, default: false
  attr :take?, :boolean, default: false
  attr :whole?, :boolean, default: true

  defp stock_row(assigns) do
    ~H"""
    <tr id={"pack-unit-#{@batch.batch_id}-#{@unit.id}"}>
      <td class={[@indent && "pl-8"]}>
        {@label}
        <span class="ml-2 inline-flex gap-2 align-middle">
          <.td_badge :if={@unit.status == :disaggregated} tone="warning" label="Opened" />
          <.td_badge :if={@unit.in_shipment?} tone="success" label="In shipment" />
        </span>
        <span class="td-sub">
          <span class="td-mono">{@unit.sscc}</span>{if @detail, do: " · #{@detail}"}
        </span>
      </td>
      <td class="is-num">{@unit.packs}</td>
      <td>
        <.td_button
          :if={@whole? and @batch.sscc_ok? and addable?(@unit)}
          id={"pack-add-#{@batch.batch_id}-#{@unit.id}"}
          label={"Add #{if @unit[:shippers], do: "pallet", else: "shipper"}"}
          phx-click="add_unit"
          phx-value-sscc={@unit.sscc}
        />
      </td>
      <td>
        <.take_form
          :if={@take? and @batch.sscc_ok? and not @unit.in_shipment?}
          batch={@batch}
          unit_id={@unit.id}
          max={@unit.packs}
        />
      </td>
    </tr>
    """
  end

  attr :batch, :map, required: true
  attr :unit_id, :any, required: true
  attr :max, :integer, required: true

  defp take_form(assigns) do
    ~H"""
    <form
      id={"pack-take-#{@batch.batch_id}-#{@unit_id}"}
      phx-submit="take_packs"
      class="inline-flex items-center gap-2"
    >
      <input type="hidden" name="take[batch_id]" value={@batch.batch_id} />
      <input type="hidden" name="take[unit_id]" value={@unit_id} />
      <input
        type="number"
        name="take[count]"
        min="1"
        max={@max}
        placeholder="Qty"
        aria-label="Packs to add"
        class="td-field-control !w-20 shrink-0"
      />
      <.td_button type="submit" label="Add" aria-label="Add packs" />
    </form>
    """
  end
end
