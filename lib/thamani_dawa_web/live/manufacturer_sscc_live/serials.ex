defmodule ThamaniDawaWeb.ManufacturerSsccLive.Serials do
  @moduledoc """
  Shipper detail. Verified local aggregation contents take precedence over
  GS1 contents until the future aggregation-synchronization API exists.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.PalletSite
  alias ThamaniDawa.Manufacturing.Product
  alias ThamaniDawa.Repo

  @per_page 8
  @declare_kinds ~w(damaged unused)

  def mount(%{"id" => id}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    sscc =
      organization_id
      |> Manufacturing.get_sscc_group!(id)
      |> then(&Manufacturing.ensure_shipper_parties(organization_id, &1))

    product =
      if sscc.gtin, do: Repo.get_by(Product, organization_id: organization_id, gtin: sscc.gtin)

    shipper_navigation = batch_shipper_navigation(organization_id, sscc)

    batch_count =
      if sscc.gtin && sscc.batch do
        {shippers, _} = Manufacturing.list_batch_shippers(organization_id, sscc.gtin, sscc.batch)
        max(length(shippers), 1)
      else
        1
      end

    {:ok,
     socket
     |> assign(:page_title, "Shipper SSCC")
     |> assign(:sscc, sscc)
     |> assign(:at_pallet_site?, at_pallet_site?(socket.assigns.current_scope, sscc))
     |> assign(:product, product)
     |> assign(:previous_shipper, shipper_navigation.previous)
     |> assign(:next_shipper, shipper_navigation.next)
     |> assign(:shipper_position, shipper_navigation.position)
     |> assign(:shipper_count, shipper_navigation.count)
     |> assign(:batch_count, batch_count)
     |> assign(:serials, [])
     |> assign(:page, 1)
     |> assign(:per_page, @per_page)
     |> assign(:selected_serials, MapSet.new())
     |> assign(:declare_kind, nil)
     |> assign(:declare_errors, [])
     |> assign(:declare_form, to_form(%{"note" => ""}, as: :declaration))
     |> assign(:label_stale?, false)
     |> load_serials()}
  end

  defp at_pallet_site?(scope, sscc) do
    case PalletSite.current(scope) do
      nil -> false
      site -> String.trim(sscc.from_gln || "") == site.gln
    end
  end

  def handle_params(params, _url, socket) do
    fallback =
      if gtin = socket.assigns.sscc.gtin,
        do: ~p"/manufacturer/products/#{gtin}/ssccs",
        else: ~p"/manufacturer/products"

    {:noreply,
     socket
     |> assign(:back_path, ThamaniDawaWeb.ReturnTo.path(params, fallback))
     |> assign(:label_open?, socket.assigns.live_action == :label)}
  end

  defp load_serials(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    sscc = socket.assigns.sscc
    local = Manufacturing.list_verified_shipper_serials(organization_id, sscc.id)

    assign_async(socket, :remote_serials, fn ->
      load_serials_result(organization_id, sscc, local)
    end)
  end

  defp batch_shipper_navigation(_organization_id, %{gtin: gtin, batch: batch})
       when gtin in [nil, ""] or batch in [nil, ""],
       do: %{previous: nil, next: nil, position: 1, count: 1}

  defp batch_shipper_navigation(organization_id, sscc) do
    {shippers, _by_serial} =
      Manufacturing.list_batch_shippers(organization_id, sscc.gtin, sscc.batch)

    index = Enum.find_index(shippers, &(&1.id == sscc.id)) || 0

    %{
      previous: if(index > 0, do: Enum.at(shippers, index - 1)),
      next: Enum.at(shippers, index + 1),
      position: index + 1,
      count: max(length(shippers), 1)
    }
  end

  defp load_serials_result(_organization_id, sscc, local) when local != [] do
    serials =
      Enum.map(
        local,
        &%{
          gtin: sscc.gtin,
          batch: sscc.batch,
          serial: &1.serial,
          production_date: sscc.production_date,
          expiry_date: sscc.expiry_date
        }
      )

    {:ok, %{remote_serials: serials}}
  end

  defp load_serials_result(_organization_id, sscc, _local)
       when sscc.status in ["available", "awaiting_verification"],
       do: {:ok, %{remote_serials: []}}

  defp load_serials_result(organization_id, sscc, _local) do
    case Manufacturing.fetch_sscc_serials(organization_id, sscc.code) do
      {:ok, serials} -> {:ok, %{remote_serials: serials}}
      {:error, reason} -> {:error, reason}
    end
  end

  def handle_event("retry", _params, socket) do
    {:noreply, socket |> assign(:page, 1) |> load_serials()}
  end

  def handle_event("next_page", _params, socket) do
    {:noreply, assign(socket, :page, socket.assigns.page + 1)}
  end

  def handle_event("prev_page", _params, socket) do
    {:noreply, assign(socket, :page, max(socket.assigns.page - 1, 1))}
  end

  def handle_event("toggle_serial", %{"serial" => serial}, socket) do
    selected = socket.assigns.selected_serials

    selected =
      if MapSet.member?(selected, serial),
        do: MapSet.delete(selected, serial),
        else: MapSet.put(selected, serial)

    {:noreply, assign(socket, :selected_serials, selected)}
  end

  def handle_event("clear_selection", _params, socket),
    do: {:noreply, assign(socket, :selected_serials, MapSet.new())}

  def handle_event("open_declare", %{"mode" => kind}, socket) when kind in @declare_kinds do
    if declarable?(socket.assigns.sscc) and MapSet.size(socket.assigns.selected_serials) > 0 do
      {:noreply,
       socket
       |> assign(:declare_kind, kind)
       |> assign(:declare_errors, [])
       |> assign(:declare_form, to_form(%{"note" => ""}, as: :declaration))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("open_declare", _params, socket), do: {:noreply, socket}

  def handle_event("set_declare_kind", %{"mode" => kind}, socket)
      when kind in @declare_kinds and is_binary(socket.assigns.declare_kind),
      do: {:noreply, assign(socket, :declare_kind, kind)}

  def handle_event("set_declare_kind", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_declare", _params, socket),
    do: {:noreply, socket |> assign(:declare_kind, nil) |> assign(:declare_errors, [])}

  def handle_event("declare_note", %{"declaration" => params}, socket),
    do: {:noreply, assign(socket, :declare_form, to_form(params, as: :declaration))}

  def handle_event("declare_note", _params, socket), do: {:noreply, socket}

  def handle_event("confirm_declare", params, %{assigns: %{declare_kind: kind}} = socket)
      when kind in @declare_kinds do
    %{current_scope: scope, sscc: sscc} = socket.assigns
    serials = socket.assigns.selected_serials |> MapSet.to_list() |> Enum.sort()
    note = get_in(params, ["declaration", "note"]) || ""

    case Manufacturing.declare_shipper_serials(
           scope,
           scope.organization_id,
           sscc.id,
           kind,
           serials,
           note: note
         ) do
      {:ok, _declaration} ->
        {:noreply,
         socket
         |> assign(:declare_kind, nil)
         |> assign(:declare_errors, [])
         |> assign(:selected_serials, MapSet.new())
         |> assign(:label_stale?, true)
         |> reload_shipper()
         |> put_flash(
           :info,
           "#{plural(length(serials))} declared #{kind} and removed from this shipper."
         )}

      {:error, {:invalid_serials, invalid}} ->
        errors = Enum.map(invalid, &"#{&1.serial}: #{declare_error(&1.reason)}")
        {:noreply, assign(socket, :declare_errors, errors)}

      {:error, reason} ->
        {:noreply, assign(socket, :declare_errors, [declare_error(reason)])}
    end
  end

  def handle_event("confirm_declare", _params, socket), do: {:noreply, socket}

  def handle_event("open_label", _params, socket),
    do: {:noreply, assign(socket, :label_open?, true)}

  def handle_event("close_label", _params, socket),
    do: {:noreply, assign(socket, :label_open?, false)}

  defp reload_shipper(socket) do
    organization_id = socket.assigns.current_scope.organization_id

    sscc =
      organization_id
      |> Manufacturing.get_sscc_group!(socket.assigns.sscc.id)
      |> then(&Manufacturing.ensure_shipper_parties(organization_id, &1))

    socket
    |> assign(:sscc, sscc)
    |> assign(:page, 1)
    |> load_serials()
  end

  defp declarable?(%{status: "awaiting_packing", pallet: nil}), do: true
  defp declarable?(_sscc), do: false

  defp plural(1), do: "1 serial"
  defp plural(count), do: "#{number(count)} serials"

  defp declare_error(:unknown), do: "not found in this batch."
  defp declare_error(:not_in_shipper), do: "is not in this shipper."
  defp declare_error(:other_batch), do: "belongs to another batch."
  defp declare_error(:already_declared), do: "already declared."

  defp declare_error(:shipper_locked),
    do: "Packing is done for this shipper, so its contents are locked."

  defp declare_error(:batch_completed), do: "This batch is already complete."
  defp declare_error(:unauthorized), do: "You don't have permission to declare serials."

  defp declare_error({:epcis_unbuildable, _reason}),
    do: "The EPCIS event could not be built. Check the batch's origin GLN, then try again."

  defp declare_error(_reason), do: "The serials could not be declared. Try again."

  defp declare_help("damaged"),
    do:
      "Physically spoiled packs. They leave this shipper and are reported to TNT as decommissioned."

  defp declare_help("unused"),
    do: "Codes printed for this shipper but never applied to a pack. They leave this shipper."

  defp page_slice(serials, page) do
    serials |> Enum.drop((page - 1) * @per_page) |> Enum.take(@per_page)
  end

  defp gtin14(serial), do: String.pad_leading(serial.gtin || "", 14, "0")

  defp dom_key(serial),
    do:
      "#{gtin14(serial)}-#{serial.batch}-#{serial.serial}"
      |> String.replace(~r/[^A-Za-z0-9_-]/, "_")

  defp error_message(:not_found), do: "GS1 has no record of this SSCC yet."

  defp error_message(:unconfigured),
    do: "Add your GS1 API key in organization settings to load serials."

  defp error_message(reason) when reason in [:unauthorized, :forbidden],
    do: "GS1 rejected your API key."

  defp error_message(_reason), do: "Couldn't reach GS1 to load serials. Try again shortly."

  defp long_date(nil), do: "—"
  defp long_date(date), do: ThamaniDawaWeb.TimeFormat.date(date)

  defp unit_gs1_text(serial) do
    production = serial.production_date && Calendar.strftime(serial.production_date, "%y%m%d")
    expiry = serial.expiry_date && Calendar.strftime(serial.expiry_date, "%y%m%d")
    batch = serial.batch

    [
      "(01)#{gtin14(serial)}",
      batch && "(10)#{batch}",
      production && "(11)#{production}",
      expiry && "(17)#{expiry}",
      "(21)#{serial.serial}"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join()
  end

  defp packed_at_label(%{status: "awaiting_packing"}), do: "Not yet"

  defp packed_at_label(sscc) do
    "#{ThamaniDawaWeb.TimeFormat.datetime(sscc.packed_at || sscc.completed_at || sscc.inserted_at)} EAT"
  end

  defp shipper_status("available"), do: {"info", "Label ready"}
  defp shipper_status("awaiting_verification"), do: {"warning", "Awaiting label scan"}
  defp shipper_status("awaiting_packing"), do: {"warning", "Awaiting packing"}
  defp shipper_status("completed"), do: {"success", "Packed"}
  defp shipper_status("in_transit"), do: {"success", "In transit"}
  defp shipper_status(status), do: {"neutral", Phoenix.Naming.humanize(status || "unknown")}

  def render(assigns) do
    serials = if assigns.remote_serials.ok?, do: assigns.remote_serials.result, else: []
    pages = max(ceil(length(serials) / @per_page), 1)
    page = min(assigns.page, pages)
    page_serials = page_slice(serials, page)
    from_index = if serials == [], do: 0, else: (page - 1) * @per_page + 1
    to_index = min(page * @per_page, length(serials))
    product_name = (assigns.product && assigns.product.name) || assigns.sscc.gtin
    {status_tone, status_label} = shipper_status(assigns.sscc.status)

    assigns =
      assigns
      |> assign(:serials, serials)
      |> assign(:page, page)
      |> assign(:pages, pages)
      |> assign(:page_serials, page_serials)
      |> assign(:from_index, from_index)
      |> assign(:to_index, to_index)
      |> assign(:product_name, product_name)
      |> assign(:status_tone, status_tone)
      |> assign(:status_label, status_label)

    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/products"}
      crumb="Shipper SSCC"
      crumb_parent={@product_name}
    >
      <.td_back_link
        id="sscc-serials-back"
        to={@back_path}
        label={ThamaniDawaWeb.ReturnTo.label(@back_path, "Back to shipper SSCCs")}
      />
      <div class="td-idh">
        <div>
          <h1 class="td-idh-title font-mono">
            {@sscc.code}
            <.td_badge :if={@sscc.pallet} tone="success" label="On pallet" />
            <.td_badge :if={!@sscc.pallet} tone={@status_tone} label={@status_label} />
          </h1>
          <p class="td-idh-sub">
            Shipper SSCC · {@product_name}<span :if={@sscc.batch}> · batch <span class="font-mono">{@sscc.batch}</span></span>
          </p>
        </div>
        <div class="td-idh-actions">
          <nav
            :if={@shipper_count > 1}
            id="batch-shipper-navigation"
            class="flex items-center gap-2"
            aria-label="Shippers in this batch"
          >
            <span id="batch-shipper-position" class="td-note whitespace-nowrap">
              {number(@shipper_position)} of {number(@shipper_count)}
            </span>
            <.td_button
              :if={@previous_shipper}
              id="previous-batch-shipper"
              glyph="caret-left"
              label="Previous"
              navigate={
                ~p"/manufacturer/sscc/#{@previous_shipper.id}/serials?#{%{return_to: @back_path}}"
              }
            />
            <.td_button
              :if={@next_shipper}
              id="next-batch-shipper"
              glyph="caret-right"
              label="Next"
              navigate={
                ~p"/manufacturer/sscc/#{@next_shipper.id}/serials?#{%{return_to: @back_path}}"
              }
            />
          </nav>
          <.td_button
            id="sscc-export"
            glyph="download-simple"
            label="Export serials"
            tip="Download this shipper's serials as GS1 element strings (XLSX)."
            tip_align="end"
            href={~p"/manufacturer/sscc/#{@sscc.id}/export"}
          />
          <.td_button
            id="sscc-serials-print-label"
            variant="primary"
            glyph="printer"
            label="Print label"
            phx-click="open_label"
            tip="Print the 100 × 150 mm shipper label with the GS1 DataMatrix for this SSCC."
            tip_align="end"
          />
        </div>
      </div>

      <div class="td-pack is-wide-side">
        <div>
          <div class="td-card">
            <div class="td-kv-grid is-pad">
              <div class="td-kv">
                <span class="td-kv-label">SSCC</span><span class="td-kv-value is-mono">{@sscc.code}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">Units</span><span class="td-kv-value">{number(
                  @sscc.count_of_trade_items
                )}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">Batch</span><span class="td-kv-value is-mono">{@sscc.batch}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">GTIN</span><span class="td-kv-value is-mono">{@sscc.gtin}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">Destination</span><span class="td-kv-value">{@sscc.to_company_name ||
                  @sscc.to_gln}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">Order</span><span class="td-kv-value">{@sscc.order_number}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">Packed</span><span
                  id="sscc-packed-at"
                  class="td-kv-value"
                >{packed_at_label(@sscc)}</span>
              </div>
              <div class="td-kv">
                <span class="td-kv-label">Pallet</span>
                <span class="td-kv-value is-mono">{if @sscc.pallet,
                  do: @sscc.pallet.code,
                  else: "Not on a pallet"}</span>
              </div>
            </div>
          </div>

          <div class="td-card">
            <div class="td-pad">
              <h2 class="td-idh-title">Serials in this shipper</h2>
              <p class="td-note">
                {number(length(@serials))} units<span :if={declarable?(@sscc)}> · select packs to declare damaged or unused</span>
              </p>
            </div>
            <div
              :if={@label_stale? and declarable?(@sscc)}
              id="sscc-label-stale"
              class="td-bnr is-warning td-pad"
            >
              <.td_icon name="warning-circle" />
              <span>
                This shipper now holds {number(length(@serials))} packs. Reprint the shipper label and replace
                the one on the box.
              </span>
              <.td_button
                id="sscc-reprint-label"
                glyph="printer"
                label="Reprint label"
                phx-click="open_label"
              />
            </div>
            <div
              :if={MapSet.size(@selected_serials) > 0}
              id="sscc-selection-bar"
              class="td-batch-toolbar td-batch-selection"
              role="region"
              aria-label="Selected serials"
            >
              <span class="td-batch-selection-count">
                <b id="sscc-selection-count">{number(MapSet.size(@selected_serials))} selected</b>
              </span>
              <span class="td-batch-selection-actions">
                <.td_button id="sscc-selection-clear" label="Clear" phx-click="clear_selection" />
                <.td_button
                  id="sscc-mark-unused"
                  label="Mark unused…"
                  phx-click="open_declare"
                  phx-value-mode="unused"
                />
                <.td_button
                  id="sscc-mark-damaged"
                  variant="danger"
                  label="Mark damaged…"
                  phx-click="open_declare"
                  phx-value-mode="damaged"
                />
              </span>
            </div>
            <div :if={@remote_serials.loading} id="sscc-serials-loading" class="td-note td-pad">
              Loading serials from GS1…
            </div>
            <div :if={@remote_serials.failed} id="sscc-serials-error" class="td-ban is-danger td-pad">
              <span>{error_message(elem(@remote_serials.failed, 1))}</span>
              <.td_button id="retry-sscc-serials" label="Retry" phx-click="retry" />
            </div>
            <p
              :if={@remote_serials.ok? and @serials == []}
              id="sscc-serials-empty"
              class="td-note td-pad"
            >
              <%= if @sscc.status == "completed" do %>
                No verified serials are recorded under this SSCC.
              <% else %>
                Ready for mobile packing. Serial contents will appear here after the applied SSCC
                label is scanned and verified.
              <% end %>
            </p>
            <table
              :if={@remote_serials.ok? and @serials != []}
              id="sscc-serials"
              class="td-rows is-static"
            >
              <thead>
                <tr>
                  <th :if={declarable?(@sscc)} class="td-batch-check-col">
                    <span class="sr-only">Select</span>
                  </th>
                  <th>#</th><th>Code</th><th>Serial</th><th>Batch</th><th>Expires</th><th>
                    State
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={{serial, index} <- Enum.with_index(@page_serials, @from_index)}
                  id={"sscc-primary-#{dom_key(serial)}"}
                  class={[MapSet.member?(@selected_serials, serial.serial) && "is-selected"]}
                >
                  <td :if={declarable?(@sscc)} class="td-batch-check-col">
                    <label class="td-cb">
                      <input
                        id={"sscc-select-#{dom_key(serial)}"}
                        type="checkbox"
                        checked={MapSet.member?(@selected_serials, serial.serial)}
                        phx-click="toggle_serial"
                        phx-value-serial={serial.serial}
                        aria-label={"Select #{serial.serial}"}
                      />
                    </label>
                  </td>
                  <td>{index}</td>
                  <td>
                    <div class="flex items-center gap-3">
                      <canvas
                        id={"sscc-dm-#{dom_key(serial)}"}
                        phx-hook="DataMatrix"
                        phx-update="ignore"
                        data-gs1-text={unit_gs1_text(serial)}
                        class="td-serial-dm"
                      ></canvas>
                      <.gs1_hri text={unit_gs1_text(serial)} class="is-compact" />
                    </div>
                  </td>
                  <td class="font-mono">{serial.serial}</td>
                  <td class="font-mono">{serial.batch}</td>
                  <td>{long_date(serial.expiry_date)}</td>
                  <td>
                    <.td_badge
                      :if={@sscc.status == "awaiting_packing"}
                      tone="neutral"
                      label="Planned"
                    />
                    <.td_badge :if={@sscc.status != "awaiting_packing"} tone="success" label="Packed" />
                  </td>
                </tr>
              </tbody>
            </table>
            <div
              :if={@remote_serials.ok? and @serials != []}
              class="td-pad"
              style="display:flex;justify-content:space-between;align-items:center;"
            >
              <span class="td-note">Showing {number(@from_index)} to {number(@to_index)} of {number(
                length(@serials)
              )}</span>
              <div style="display:flex;gap:8px;">
                <.td_button
                  id="sscc-page-prev"
                  label="Previous"
                  disabled={@page <= 1}
                  phx-click="prev_page"
                />
                <.td_button
                  id="sscc-page-next"
                  label="Next"
                  disabled={@page >= @pages}
                  phx-click="next_page"
                />
              </div>
            </div>
          </div>
        </div>

        <aside class="td-pack-side">
          <div class="td-card">
            <.td_card_header
              title="Shipper label"
              subtitle="The exact label artwork used for printing."
            />
            <div class="overflow-x-auto p-4">
              <div class="w-fit">
                <ThamaniDawaWeb.ManufacturerSsccLive.Label.sheet
                  sscc={@sscc}
                  product_name={@product_name}
                  id_prefix="sscc-preview"
                />
              </div>
            </div>
          </div>
          <div :if={@sscc.pallet} class="td-card td-pad" id="sscc-on-pallet">
            <h2 class="td-idh-title">On pallet {@sscc.pallet.code}</h2>
            <p class="td-note">Packed with other shippers for {@sscc.to_company_name}.</p>
            <.td_button
              id="open-pallet"
              label="Open pallet"
              navigate={
                ThamaniDawaWeb.ReturnTo.with_query(
                  ~p"/manufacturer/aggregations/pallets/#{@sscc.pallet.id}",
                  ~p"/manufacturer/sscc/#{@sscc.id}/serials"
                )
              }
            />
          </div>
          <div
            :if={!@sscc.pallet and @sscc.status == "completed" and @at_pallet_site?}
            class="td-card td-pad"
            id="sscc-next-pallet"
          >
            <h2 class="td-idh-title">Next: build a pallet</h2>
            <p class="td-note">
              Scan this shipper and the others from {@sscc.batch} onto one pallet SSCC, then ship the pallet.
            </p>
            <.td_button
              id="build-pallet"
              label="Build a pallet"
              glyph="stack"
              navigate={
                ~p"/manufacturer/aggregations/pallets/new?#{%{sscc: @sscc.id, return_to: ~p"/manufacturer/sscc/#{@sscc.id}/serials"}}"
              }
            />
          </div>
          <div
            :if={!@sscc.pallet and @sscc.status == "awaiting_packing"}
            class="td-card td-pad"
            id="sscc-next-packing"
          >
            <h2 class="td-idh-title">Next: pack, then mark packing done</h2>
            <p class="td-note">
              Print this shipper's serial labels, pack them with the shipper label, then mark packing
              done on batch {@sscc.batch}. That records the packing with EPCIS and locks this
              shipper's contents.
            </p>
          </div>
          <div
            :if={!@sscc.pallet and @sscc.status not in ["completed", "awaiting_packing"]}
            class="td-card td-pad"
            id="sscc-next-mobile"
          >
            <h2 class="td-idh-title">Next: pack with the mobile app</h2>
            <p class="td-note">
              Claim this SSCC for batch {@sscc.batch}, scan the product serials, apply this label,
              then scan the label to verify the parent relationship.
            </p>
          </div>
        </aside>
      </div>

      <.td_modal
        :if={@declare_kind}
        id="sscc-declare-modal"
        show
        title={"Write off #{plural(MapSet.size(@selected_serials))}"}
        subtitle={"Shipper #{@sscc.code} · #{@sscc.batch}"}
        on_cancel={JS.push("cancel_declare")}
      >
        <:body>
          <.form
            for={@declare_form}
            id="sscc-declare-form"
            class="td-stack"
            phx-change="declare_note"
            phx-submit="confirm_declare"
          >
            <div class="td-stack">
              <span class="td-field-label">Declare as</span>
              <.td_segmented>
                <.td_segment
                  :for={kind <- ~w(damaged unused)}
                  id={"sscc-declare-kind-#{kind}"}
                  label={String.capitalize(kind)}
                  active={@declare_kind == kind}
                  aria-pressed={to_string(@declare_kind == kind)}
                  phx-click="set_declare_kind"
                  phx-value-mode={kind}
                />
              </.td_segmented>
              <p id="sscc-declare-help" class="td-note">{declare_help(@declare_kind)}</p>
            </div>
            <div id="sscc-declare-serials" class="td-batch-declare-list">
              <span
                :for={serial <- @selected_serials |> Enum.sort() |> Enum.take(4)}
                class="td-batch-code"
              >
                {serial}
              </span>
              <span :if={MapSet.size(@selected_serials) > 4} class="td-note">
                and {number(MapSet.size(@selected_serials) - 4)} more
              </span>
            </div>
            <.td_textarea
              field={@declare_form[:note]}
              id="sscc-declare-note"
              label="Note"
              optional
              rows="3"
              placeholder="What happened?"
            />
            <p
              :for={{message, index} <- Enum.with_index(@declare_errors, 1)}
              id={"sscc-declare-error-#{index}"}
              class="td-bnr is-warning"
            >
              <.td_icon name="warning-circle" /> <span>{message}</span>
            </p>
          </.form>
        </:body>
        <:footer>
          <.td_button id="sscc-declare-cancel" label="Cancel" phx-click="cancel_declare" />
          <.td_button
            id="sscc-declare-confirm"
            type="submit"
            form="sscc-declare-form"
            variant={if(@declare_kind == "damaged", do: "danger", else: "primary")}
            label={"Declare #{number(MapSet.size(@selected_serials))} #{@declare_kind}"}
            phx-disable-with="Declaring…"
          />
        </:footer>
      </.td_modal>

      <ThamaniDawaWeb.ManufacturerSsccLive.Label.modal
        :if={@label_open?}
        sscc={@sscc}
        product_name={@product_name}
        batch_count={@batch_count}
        on_cancel={JS.push("close_label")}
      />
    </Layouts.manufacturer_shell>
    """
  end
end
