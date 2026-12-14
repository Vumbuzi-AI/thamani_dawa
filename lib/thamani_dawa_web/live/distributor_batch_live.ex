defmodule ThamaniDawaWeb.DistributorBatchLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Batches
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Products
  alias ThamaniDawa.Repo
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.SerialLabelComponents

  def mount(%{"id" => id}, _session, socket) do
    batch = load_batch(socket, id)

    {:ok,
     socket
     |> assign(:batch, batch)
     |> assign(:section, "details")
     |> assign(:split_open, false)
     |> assign(:split_step, :size)
     |> assign(:split_size, 1)
     |> assign(:split_cartons, [])
     |> assign(:minted_mini_ssccs, [])
     |> assign(:preview_serial, nil)
     |> assign_case_lines(batch)
     |> load_trail(batch)}
  end

  def handle_params(params, _url, socket) do
    section =
      if params["section"] in ~w(details serials trail), do: params["section"], else: "details"

    {:noreply, assign(socket, :section, section)}
  end

  defp label_product(batch), do: %{name: product_name(batch.product), gtin: batch.gtin || ""}

  defp label_batch(batch),
    do: %{
      batch_no: batch.batch_no,
      production_date: batch.manufacture_date,
      expiry_date: batch.expiry_date
    }

  defp serial_gs1_text(batch, serial),
    do:
      SerialLabelComponents.gs1_text(label_product(batch), label_batch(batch), %{serial: serial})

  defp section_path(batch, section),
    do: ~p"/distributor/batches/#{batch.id}?#{[section: section]}"

  def handle_event("preview_serial", %{"serial" => serial}, socket) do
    preview = if serial in socket.assigns.batch.serials, do: serial
    {:noreply, assign(socket, :preview_serial, preview)}
  end

  def handle_event("close_serial_preview", _params, socket),
    do: {:noreply, assign(socket, :preview_serial, nil)}

  def handle_event("open_split", _params, socket) do
    remaining = socket.assigns.batch.remaining_quantity

    {:noreply,
     socket
     |> assign(:split_open, true)
     |> assign(:split_step, :size)
     |> assign(:split_cartons, [])
     |> assign(:split_size, default_carton_size(remaining))}
  end

  def handle_event("close_split", _params, socket) do
    {:noreply, socket |> assign(:split_open, false) |> assign(:split_cartons, [])}
  end

  def handle_event("set_split_size", %{"size" => size}, socket) do
    remaining = socket.assigns.batch.remaining_quantity
    size = size |> parse_quantity() |> max(1) |> min(max(remaining, 1))
    {:noreply, assign(socket, :split_size, size)}
  end

  def handle_event("split_step", %{"step" => step}, socket) when step in ["size", "confirm"] do
    {:noreply, assign(socket, :split_step, String.to_existing_atom(step))}
  end

  def handle_event("confirm_split", _params, socket) do
    scope = socket.assigns.current_scope
    batch = socket.assigns.batch
    groups = batch |> even_groups(socket.assigns.split_size) |> context_groups(batch)

    case break_batch(scope, batch, groups, scope.user.id) do
      {:ok, children} ->
        reloaded = load_batch(socket, batch.id)
        minted = Enum.map(children, &minted_summary/1)

        {:noreply,
         socket
         |> assign(:batch, reloaded)
         |> assign_case_lines(reloaded)
         |> assign(:split_step, :done)
         |> assign(:split_cartons, minted)
         |> assign(:minted_mini_ssccs, minted)
         |> put_flash(:info, minted_flash(length(children)))}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:split_step, :size)
         |> put_flash(:error, split_error_message(reason))}
    end
  end

  # Cased stock breaks through its logistic unit (one line at a time — the
  # case SSCC is retired only when its last line is broken). Loose stock
  # breaks the batch directly.
  defp break_batch(scope, %{logistic_unit_id: nil} = batch, groups, user_id) do
    Batches.break_into_mini_ssccs(scope, batch, groups, user_id)
  end

  defp break_batch(scope, batch, groups, user_id) do
    case Batches.break_logistic_unit(
           scope,
           batch.logistic_unit,
           [%{batch_id: batch.id, groups: groups}],
           user_id
         ) do
      {:ok, results} -> {:ok, Enum.flat_map(results, & &1.children)}
      other -> other
    end
  end

  defp load_batch(socket, id) do
    socket.assigns.current_scope.organization_id
    |> Batches.get_batch_with_details!(id)
    |> Repo.preload(:logistic_unit)
  end

  defp assign_case_lines(socket, %{logistic_unit_id: nil}) do
    assign(socket, :case_lines, [])
  end

  defp assign_case_lines(socket, batch) do
    organization_id = socket.assigns.current_scope.organization_id
    lines = Batches.list_case_lines(organization_id, batch.logistic_unit_id)
    assign(socket, :case_lines, lines)
  end

  defp load_trail(socket, batch) do
    organization_id = socket.assigns.current_scope.organization_id

    socket
    |> assign(:batch, batch)
    |> assign(:trail_shipments, Batches.list_shipments_from_batch(batch))
    |> assign(:trail_events, Outbox.list_events_for_source(organization_id, "batch", batch.id))
  end

  defp count_phrase(1, word), do: "1 #{word}"
  defp count_phrase(count, word), do: "#{number(count)} #{word}s"

  defp humanize_step(nil), do: "—"

  defp humanize_step(step) when is_binary(step) do
    step
    |> String.replace_prefix("urn:epcglobal:cbv:bizstep:", "")
    |> String.replace_prefix("urn:epcglobal:cbv:disp:", "")
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp humanize_step(step), do: Phoenix.Naming.humanize(step)

  defp minted_summary(child) do
    %{
      id: child.id,
      sscc: child.sscc,
      batch_no: child.batch_no,
      quantity: child.quantity,
      serials: child.serials
    }
  end

  defp minted_flash(1), do: "Split into 1 carton. Print its label."
  defp minted_flash(count), do: "Split into #{number(count)} cartons. Print a label for each."

  @split_presets [2, 4, 6, 12]

  defp default_carton_size(remaining) when remaining <= 1, do: 1

  defp default_carton_size(remaining) do
    @split_presets |> Enum.filter(&(&1 < remaining)) |> List.last() || remaining
  end

  defp split_step_state(current, step) do
    order = [:size, :confirm, :done]
    ci = Enum.find_index(order, &(&1 == current))
    si = Enum.find_index(order, &(&1 == step))

    cond do
      si < ci -> "done"
      si == ci -> "current"
      true -> "upcoming"
    end
  end

  defp split_title(:size), do: "Split into cartons"
  defp split_title(:confirm), do: "Confirm the split"
  defp split_title(:done), do: "Split done"

  defp split_subtitle(:size), do: "Each carton gets its own SSCC label so it can ship on its own."
  defp split_subtitle(:confirm), do: "This can't be undone."
  defp split_subtitle(:done), do: "Print the labels and stick one on each carton."

  defp split_presets(remaining), do: Enum.filter(@split_presets, &(&1 < remaining))

  defp carton_plan(remaining, size), do: chunk_counts(remaining, max(size, 1))

  defp plan_summary(plan) do
    groups =
      plan
      |> Enum.frequencies()
      |> Enum.sort_by(fn {quantity, _count} -> -quantity end)
      |> Enum.map_join(" + ", fn {quantity, count} -> "#{number(count)} × #{number(quantity)}" end)

    "#{count_phrase(length(plan), "carton")} · #{groups}"
  end

  defp split_source_title(%{logistic_unit: %{sscc: sscc}}) when is_binary(sscc),
    do: "Case #{sscc}"

  defp split_source_title(%{sscc: sscc}) when is_binary(sscc), do: "Case #{sscc}"
  defp split_source_title(batch), do: "Batch #{batch.batch_no}"

  defp source_sscc(%{logistic_unit: %{sscc: sscc}}) when is_binary(sscc), do: sscc
  defp source_sscc(%{sscc: sscc}), do: sscc

  # Pre-fills the split form with cartons of `size`. A serialized batch chunks
  # its serials so each carton's count matches; a quantity-only batch chunks
  # the count. The final carton holds the smaller remainder.
  defp even_groups(batch, size) do
    if batch.serials == [] do
      batch.remaining_quantity
      |> chunk_counts(size)
      |> Enum.with_index(1)
      |> Enum.map(fn {quantity, key} ->
        %{key: key, quantity: Integer.to_string(quantity), serials: []}
      end)
    else
      batch.serials
      |> Enum.chunk_every(size)
      |> Enum.with_index(1)
      |> Enum.map(fn {serials, key} ->
        %{key: key, quantity: Integer.to_string(length(serials)), serials: serials}
      end)
    end
  end

  defp chunk_counts(total, size) do
    full = div(total, size)
    rest = rem(total, size)
    List.duplicate(size, full) ++ if(rest > 0, do: [rest], else: [])
  end

  defp context_groups(groups, batch) do
    Enum.map(groups, fn group ->
      serials = if batch.serials == [], do: [], else: group.serials
      %{quantity: parse_quantity(group.quantity), serials: serials}
    end)
  end

  defp parse_quantity(quantity) when is_integer(quantity), do: quantity

  defp parse_quantity(quantity) when is_binary(quantity) do
    case Integer.parse(String.trim(quantity)) do
      {number, ""} -> number
      _other -> 0
    end
  end

  defp parse_quantity(_quantity), do: 0

  defp split_error_message(:not_found), do: "That batch could not be found."
  defp split_error_message(:no_groups), do: "Add at least one mini-SSCC group."

  defp split_error_message(:invalid_group_quantity),
    do: "Each group needs a quantity greater than zero."

  defp split_error_message(:insufficient_quantity),
    do: "The split quantity exceeds the stock on hand."

  defp split_error_message(:not_breakable),
    do: "This batch can't be broken — it has no stock on hand or is already disaggregated."

  defp split_error_message(:invalid_serials),
    do:
      "Each group's serials must match its quantity and come from this batch's remaining serials, with no duplicates."

  defp split_error_message(:missing_gs1_company_prefix),
    do: "Set a GS1 company prefix before minting SSCCs."

  defp split_error_message({:gs1, :unconfigured}),
    do: "SSCC issuing is not configured. Contact your platform administrator."

  defp split_error_message({:gs1, :unauthorized}),
    do: "GS1 rejected the API credentials. Contact your platform administrator."

  defp split_error_message({:gs1, :forbidden}),
    do: "This account is not allowed to issue SSCCs at GS1."

  defp split_error_message({:gs1, :unavailable}),
    do: "GS1 could not issue an SSCC just now. Try again in a moment."

  defp split_error_message({:gs1, {:invalid, message}}) when is_binary(message),
    do: "GS1 rejected the SSCC: #{message}"

  defp split_error_message({:gs1, _reason}),
    do: "GS1 could not issue an SSCC just now. Try again in a moment."

  defp split_error_message(%Ecto.Changeset{} = changeset) do
    summary =
      changeset
      |> Ecto.Changeset.traverse_errors(&translate_error/1)
      |> Enum.map_join("; ", fn {field, messages} ->
        "#{field} #{Enum.join(messages, ", ")}"
      end)

    "Couldn't break that batch: #{summary}"
  end

  defp split_error_message(_reason), do: "Couldn't break that batch into mini-SSCCs."

  defp product_name(product), do: product.generic_name || product.brand_name || "Unknown product"
  defp date_or_dash(nil), do: "—"
  defp date_or_dash(date), do: ThamaniDawaWeb.TimeFormat.date(date)

  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :last?, :boolean, default: false
  slot :inner_block, required: true

  defp trail_step(assigns) do
    ~H"""
    <li class="flex gap-3">
      <div class="flex w-8 shrink-0 flex-col items-center">
        <span class="flex size-8 items-center justify-center rounded-full bg-td-accent-tint text-thamani-forest">
          <.icon name={@icon} class="size-4" />
        </span>
        <span :if={!@last?} class="mt-1 w-px flex-1 bg-thamani-stone"></span>
      </div>

      <div class={["min-w-0 pt-1", !@last? && "pb-5"]}>
        <p class="text-sm font-medium text-thamani-forest">{@title}</p>

        <div class="mt-1 text-sm text-thamani-pewter">
          {render_slot(@inner_block)}
        </div>
      </div>
    </li>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/products"}
    >
      <.td_detail_page
        title={@batch.batch_no}
        subtitle={"#{product_name(@batch.product)} batch details and receiving record."}
      >
        <:actions>
          <.button
            :if={@batch.remaining_quantity > 0 and is_nil(@batch.logistic_unit_id)}
            id="break-bulk-button"
            variant="primary"
            type="button"
            phx-click="open_split"
          >
            <.icon name="hero-square-2-stack" class="size-4" /> Break bulk
          </.button>

          <.button variant="ghost" navigate={~p"/distributor/inventory"}>
            <.icon name="hero-arrow-left" class="size-4" /> All batches
          </.button>
        </:actions>

        <:body>
          <nav
            id="distributor-batch-sections"
            class="td-tabs overflow-x-auto"
            aria-label="Batch sections"
          >
            <.td_tab
              :for={
                {section, label} <- [
                  {"details", "Batch details"},
                  {"serials", "Serials"},
                  {"trail", "Trail"}
                ]
              }
              id={"distributor-batch-tab-#{section}"}
              label={label}
              count={if section == "serials", do: length(@batch.serials), else: 0}
              active={@section == section}
              aria-current={@section == section && "page"}
              aria-controls={
                if section == "details",
                  do: "distributor-batch-details-panel distributor-batch-summary",
                  else: "distributor-batch-#{section}-panel"
              }
              patch={section_path(@batch, section)}
            />
          </nav>

          <div
            id="distributor-batch-details-panel"
            hidden={@section != "details"}
            class={[@section != "details" && "hidden"]}
          >
            <section
              :if={@batch.logistic_unit && length(@case_lines) > 1}
              id="case-contents"
              class="mt-5 rounded-2xl border border-thamani-stone bg-td-surface p-5 sm:p-6"
            >
              <div class="flex flex-wrap items-baseline justify-between gap-2">
                <h2 class="text-sm font-semibold text-thamani-forest">Case contents</h2>

                <p class="font-mono text-xs text-thamani-subtle">SSCC {@batch.logistic_unit.sscc}</p>
              </div>

              <p class="mt-1 text-sm text-thamani-subtle">
                This case holds {count_phrase(length(@case_lines), "product")}.
                <.link
                  navigate={~p"/distributor/cases/#{@batch.logistic_unit_id}"}
                  class="font-semibold text-thamani-forest hover:underline"
                >
                  Break the whole case
                </.link>
                to split every line into mini-SSCCs at once and retire its SSCC.
              </p>

              <ul class="mt-4 divide-y divide-thamani-stone">
                <li
                  :for={line <- @case_lines}
                  class="flex items-center justify-between gap-3 py-2.5 text-sm"
                >
                  <span class={[line.id == @batch.id && "font-semibold text-thamani-forest"]}>
                    {product_name(line.product)}
                    <span class="text-thamani-subtle">· {line.batch_no}</span>
                  </span>

                  <.link
                    :if={line.id != @batch.id}
                    navigate={~p"/distributor/batches/#{line.id}"}
                    class="shrink-0 font-semibold text-thamani-forest hover:underline"
                  >
                    Open
                  </.link>

                  <span :if={line.id == @batch.id} class="shrink-0 text-xs text-thamani-subtle">
                    Viewing
                  </span>
                </li>
              </ul>
            </section>
          </div>

          <section
            :if={@minted_mini_ssccs != []}
            id="minted-mini-ssccs"
            class="mt-5 rounded-2xl border border-thamani-forest/20 bg-thamani-canvas p-5 sm:p-6"
          >
            <h2 class="text-sm font-semibold text-thamani-forest">New mini-SSCCs</h2>

            <p class="mt-1 text-sm text-thamani-subtle">
              Print each code on the physical carton. These units are in storage and can be shipped or split again.
            </p>

            <ul class="mt-4 grid gap-3 sm:grid-cols-2">
              <li
                :for={child <- @minted_mini_ssccs}
                class="rounded-xl border border-thamani-stone bg-td-surface p-4"
              >
                <p class="font-mono text-sm font-semibold tracking-wide text-thamani-ink">
                  {child.sscc}
                </p>

                <p class="mt-1 text-sm text-thamani-subtle">
                  {child.batch_no} · {Products.format_unit_count(child.quantity)}
                </p>

                <.link
                  navigate={~p"/distributor/batches/#{child.id}"}
                  class="mt-3 inline-flex text-sm font-semibold text-thamani-forest hover:underline"
                >
                  Open mini-SSCC
                </.link>
              </li>
            </ul>
          </section>

          <.td_modal
            :if={@split_open}
            id="split-case-modal"
            show
            width={560}
            title={split_title(@split_step)}
            subtitle={split_subtitle(@split_step)}
            on_cancel={JS.push("close_split")}
          >
            <:body>
              <% plan = carton_plan(@batch.remaining_quantity, @split_size) %>
              <div class="td-steps td-split-steps" id="split-steps">
                <.td_step number={1} label="Split" state={split_step_state(@split_step, :size)} />
                <.td_step number={2} label="Confirm" state={split_step_state(@split_step, :confirm)} />
                <.td_step number={3} label="Labels" state={split_step_state(@split_step, :done)} />
              </div>

              <div :if={@split_step == :size} class="td-split-body" id="split-size-step">
                <div class="td-split-source">
                  <span class="td-receive-party-icon"><.td_icon name="package" /></span>
                  <div class="td-split-source-text">
                    <strong>{split_source_title(@batch)}</strong>
                    <span>
                      {product_name(@batch.product)} · batch {@batch.batch_no} · exp {date_or_dash(
                        @batch.expiry_date
                      )}
                    </span>
                  </div>

                  <div class="td-split-source-total">
                    <strong>{number(@batch.remaining_quantity)}</strong> <span>units</span>
                  </div>
                </div>

                <div>
                  <p class="td-field-label">Units per carton</p>

                  <div class="td-split-size-row">
                    <div :if={split_presets(@batch.remaining_quantity) != []} class="td-segmented">
                      <button
                        :for={preset <- split_presets(@batch.remaining_quantity)}
                        type="button"
                        id={"split-preset-#{preset}"}
                        class={["td-segment", preset == @split_size && "is-active"]}
                        phx-click="set_split_size"
                        phx-value-size={preset}
                      >
                        {preset}
                      </button>
                    </div>

                    <div class="td-split-stepper">
                      <button
                        type="button"
                        id="split-size-down"
                        aria-label="Fewer units per carton"
                        phx-click="set_split_size"
                        phx-value-size={@split_size - 1}
                      >
                        <.td_icon name="minus" />
                      </button>

                      <form
                        id="split-size-form"
                        phx-change="set_split_size"
                        phx-submit="set_split_size"
                      >
                        <input
                          id="split-size"
                          name="size"
                          type="number"
                          inputmode="numeric"
                          min="1"
                          max={@batch.remaining_quantity}
                          value={@split_size}
                          aria-label="Units per carton"
                          phx-debounce="250"
                        />
                      </form>

                      <button
                        type="button"
                        id="split-size-up"
                        aria-label="More units per carton"
                        phx-click="set_split_size"
                        phx-value-size={@split_size + 1}
                      >
                        <.td_icon name="plus" />
                      </button>
                    </div>
                  </div>
                </div>

                <div class="td-split-preview" id="split-preview">
                  <p class="td-split-preview-head">{plan_summary(plan)}</p>

                  <div class="td-split-cartons">
                    <div
                      :for={{quantity, index} <- Enum.with_index(plan, 1)}
                      id={"split-carton-#{index}"}
                      class={["td-split-carton", quantity < @split_size && "is-part"]}
                    >
                      <span>Carton {index}{if quantity < @split_size, do: " · part"}</span>
                      <strong>{number(quantity)} {if quantity == 1, do: "unit", else: "units"}</strong>
                      <span :if={quantity <= 48} class="td-split-dots" aria-hidden="true">
                        <i :for={_ <- 1..quantity}></i>
                      </span>
                    </div>
                  </div>
                </div>

                <p class="td-split-note">
                  <.td_icon name="info" />
                  <span>
                    {if List.last(plan) < @split_size,
                      do:
                        "The last carton holds the #{List.last(plan)} left over, so nothing is lost.",
                      else: "Every carton is full."}
                  </span>
                </p>
              </div>

              <div :if={@split_step == :confirm} class="td-split-body" id="split-confirm-step">
                <dl class="td-kv-list">
                  <div>
                    <dt>From</dt>

                    <dd>{split_source_title(@batch)} · {number(@batch.remaining_quantity)} units</dd>
                  </div>

                  <div>
                    <dt>Into</dt>

                    <dd>{plan_summary(plan)}</dd>
                  </div>

                  <div>
                    <dt>New SSCC labels</dt>

                    <dd>{number(length(plan))}</dd>
                  </div>
                </dl>

                <div class="td-ban is-warning" id="split-warning">
                  <.td_icon name="warning" />
                  <span :if={source_sscc(@batch)}>
                    The case SSCC <span class="td-mono">{source_sscc(@batch)}</span>
                    stops being valid. Remove or cover its label.
                  </span>

                  <span :if={!source_sscc(@batch)}>
                    Batch {@batch.batch_no} will only ship as these cartons from now on.
                  </span>
                </div>
              </div>

              <div :if={@split_step == :done} class="td-split-body" id="split-done-step">
                <ul class="td-split-done" id="split-new-cartons">
                  <li :for={{carton, index} <- Enum.with_index(@split_cartons, 1)}>
                    <span>
                      <span class="td-mono">{carton.sscc}</span>
                      <span class="td-split-muted">· carton {index}</span>
                    </span>
                    <span>{Products.format_unit_count(carton.quantity)}</span>
                  </li>
                </ul>

                <div id="split-labels" class="td-split-labels" aria-hidden="true">
                  <div
                    :for={carton <- @split_cartons}
                    id={"split-label-#{carton.id}"}
                    class="printable-sscc-label td-split-label"
                  >
                    <canvas
                      id={"split-label-dm-#{carton.id}"}
                      phx-hook="DataMatrix"
                      phx-update="ignore"
                      data-gs1-text={"(00)#{carton.sscc}"}
                    ></canvas>
                    <div>
                      <strong>{product_name(@batch.product)}</strong> <span>SSCC {carton.sscc}</span>
                      <span>GTIN {@batch.gtin} · Batch {carton.batch_no}</span>
                      <span>Exp {date_or_dash(@batch.expiry_date)} · {number(carton.quantity)} units</span>
                    </div>
                  </div>
                </div>
              </div>
            </:body>

            <:footer>
              <%= case @split_step do %>
                <% :size -> %>
                  <.td_button id="split-cancel" label="Cancel" phx-click="close_split" />
                  <.td_button
                    id="split-continue"
                    variant="primary"
                    label="Continue"
                    phx-click="split_step"
                    phx-value-step="confirm"
                  />
                <% :confirm -> %>
                  <.td_button
                    id="split-back"
                    label="Back"
                    glyph="arrow-left"
                    phx-click="split_step"
                    phx-value-step="size"
                  />
                  <.td_button
                    id="confirm-split"
                    variant="primary"
                    label="Split and create labels"
                    phx-click="confirm_split"
                    phx-disable-with="Splitting…"
                  />
                <% :done -> %>
                  <.td_button id="split-done" label="Done" phx-click="close_split" />
                  <.td_button
                    id="split-print-labels"
                    variant="primary"
                    glyph="printer"
                    label={"Print #{number(length(@split_cartons))} #{if length(@split_cartons) == 1, do: "label", else: "labels"}"}
                    phx-hook="PrintAllLabels"
                    data-print-container="#split-labels"
                    data-label-size="100mm auto"
                  />
              <% end %>
            </:footer>
          </.td_modal>

          <section
            id="distributor-batch-summary"
            hidden={@section != "details"}
            class={[
              "mt-5 rounded-2xl border border-thamani-stone bg-td-surface p-5 sm:p-6",
              @section != "details" && "hidden"
            ]}
          >
            <dl class="grid gap-x-8 gap-y-5 sm:grid-cols-2 lg:grid-cols-4">
              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">GTIN</dt>

                <dd class="mt-1 text-sm text-thamani-ink">{@batch.gtin}</dd>
              </div>

              <div :if={@batch.sscc}>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">SSCC</dt>

                <dd id="batch-sscc" class="mt-1 text-sm text-thamani-ink">{@batch.sscc}</dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  Manufacturer
                </dt>

                <dd class="mt-1 text-sm text-thamani-ink">
                  {@batch.manufacturer || @batch.product.manufacturer || "—"}
                </dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  Manufactured
                </dt>

                <dd class="mt-1 text-sm text-thamani-ink">{date_or_dash(@batch.manufacture_date)}</dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  Expiry
                </dt>

                <dd class="mt-1 text-sm text-thamani-ink">{date_or_dash(@batch.expiry_date)}</dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  Warehouse
                </dt>

                <dd class="mt-1 text-sm text-thamani-ink">{@batch.site.name}</dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  Received
                </dt>

                <dd class="mt-1 text-sm text-thamani-ink">
                  {Products.format_unit_count(@batch.quantity)}
                </dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  On hand
                </dt>

                <dd id="batch-on-hand" class="mt-1 text-sm text-thamani-ink">
                  {Products.format_unit_count(@batch.remaining_quantity)}
                </dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  Goods receipt
                </dt>

                <dd class="mt-1 text-sm text-thamani-ink">
                  <.link
                    :if={@batch.goods_receipt}
                    navigate={~p"/distributor/receiving/#{@batch.goods_receipt.id}"}
                    class="font-mono font-semibold text-thamani-forest hover:underline"
                  >
                    {@batch.goods_receipt.number}
                  </.link>
                  <span :if={is_nil(@batch.goods_receipt)} id="distributor-batch-no-receipt">
                    No receipt (imported stock)
                  </span>
                </dd>
              </div>

              <div>
                <dt class="text-xs font-medium uppercase tracking-wide text-thamani-subtle">
                  Serials
                </dt>

                <dd class="mt-1 text-sm text-thamani-ink">
                  <.link
                    :if={@batch.serials != []}
                    patch={section_path(@batch, "serials")}
                    class="td-table-link"
                  >
                    {number(length(@batch.serials))}
                  </.link>
                  <span :if={@batch.serials == []} id="distributor-batch-no-serials">
                    None recorded
                    <span class="block text-xs text-thamani-subtle">
                      Received by quantity only. Serial numbers weren't captured for this stock.
                    </span>
                  </span>
                </dd>
              </div>
            </dl>
          </section>

          <section
            id="distributor-batch-serials-panel"
            hidden={@section != "serials"}
            class={["td-card", @section != "serials" && "hidden"]}
            aria-label="Serials"
          >
            <.td_card_header
              title="Serials"
              subtitle={"#{number(length(@batch.serials))} serials recorded for this batch"}
            />
            <.td_empty
              :if={@batch.serials == []}
              title="No serials recorded"
              hint="This stock was received by quantity only, so no serial numbers were captured."
            />
            <div :if={@section == "serials" and @batch.serials != []} class="td-table">
              <table id="distributor-batch-serials-table">
                <thead>
                  <tr>
                    <th scope="col">Serial</th>
                    <th scope="col">GS1 element string</th>
                    <th scope="col"></th>
                  </tr>
                </thead>

                <tbody>
                  <tr
                    :for={serial <- @batch.serials}
                    id={"batch-serial-#{SerialLabelComponents.dom_key(serial)}"}
                  >
                    <td class="font-mono break-all">{serial}</td>
                    <td class="font-mono break-all text-thamani-subtle">
                      {serial_gs1_text(@batch, serial)}
                    </td>
                    <td class="td-row-actions">
                      <.td_button
                        id={"view-serial-#{SerialLabelComponents.dom_key(serial)}"}
                        label="DataMatrix"
                        phx-click="preview_serial"
                        phx-value-serial={serial}
                      />
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
          </section>

          <.td_drawer
            :if={@preview_serial}
            id="serial-preview-drawer"
            title={"Serial #{@preview_serial}"}
            subtitle={"#{product_name(@batch.product)} · Batch #{@batch.batch_no}"}
            on_close="close_serial_preview"
          >
            <div id="serial-preview-label" class="td-serial-preview">
              <SerialLabelComponents.serial_label
                id={"serial-preview-label-#{SerialLabelComponents.dom_key(@preview_serial)}"}
                product={label_product(@batch)}
                batch={label_batch(@batch)}
                serial={%{serial: @preview_serial}}
              />
            </div>
            <div class="td-kv-list">
              <div class="td-kv">
                <span class="td-kv-label">GS1 element string</span>
                <span id="serial-preview-gs1" class="td-kv-value is-mono break-all">
                  {serial_gs1_text(@batch, @preview_serial)}
                </span>
              </div>
            </div>
          </.td_drawer>

          <div
            id="distributor-batch-trail-panel"
            hidden={@section != "trail"}
            class={[@section != "trail" && "hidden"]}
          >
            <section
              id="batch-trail"
              class="mt-5 rounded-2xl border border-thamani-stone bg-td-surface p-5 sm:p-6"
            >
              <h2 class="text-base font-medium tracking-tight text-thamani-forest">Trail</h2>

              <ol class="mt-4">
                <.trail_step icon="hero-arrow-down-tray" title="Received">
                  <%= if receipt = @batch.goods_receipt do %>
                    <p class="font-medium text-thamani-evergreen">
                      {receipt.origin_company || "Unknown origin"}
                    </p>

                    <p :if={receipt.origin_gln} class="mt-0.5 tracking-tight tabular-nums">
                      GLN {receipt.origin_gln}
                    </p>

                    <p class="mt-0.5">{ThamaniDawaWeb.TimeFormat.date(receipt.received_at)}</p>

                    <.link
                      navigate={~p"/distributor/receiving/#{receipt.id}"}
                      class="mt-1 inline-flex font-medium text-thamani-forest hover:underline"
                    >
                      {receipt.number}
                    </.link>
                  <% else %>
                    No goods receipt on record for this batch.
                  <% end %>
                </.trail_step>

                <.trail_step icon="hero-truck" title="Shipped">
                  <p :if={@trail_shipments == []}>This batch hasn't been shipped onward.</p>

                  <ul :if={@trail_shipments != []} class="space-y-3">
                    <li :for={%{shipment: shipment, unit_count: unit_count} <- @trail_shipments}>
                      <.link
                        navigate={~p"/distributor/shipments/#{shipment.id}"}
                        class="font-medium text-thamani-forest hover:underline"
                      >
                        {shipment.destination_company || "Unknown destination"}
                      </.link>

                      <p class="mt-0.5">
                        {count_phrase(unit_count, "unit")} · {Phoenix.Naming.humanize(shipment.status)}
                      </p>

                      <p :if={shipment.destination_gln} class="mt-0.5 tracking-tight tabular-nums">
                        GLN {shipment.destination_gln}
                      </p>
                    </li>
                  </ul>
                </.trail_step>

                <.trail_step icon="hero-clock" title="Status" last?={true}>
                  <p :if={@trail_events == []}>No status changes recorded yet.</p>

                  <ul :if={@trail_events != []} class="space-y-3">
                    <li :for={event <- @trail_events}>
                      <p class="font-medium text-thamani-evergreen">
                        {humanize_step(event.payload["bizStep"])}
                      </p>

                      <p class="mt-0.5">
                        {humanize_step(event.payload["disposition"])} · {ThamaniDawaWeb.TimeFormat.date(
                          event.occurred_at
                        )}
                      </p>
                    </li>
                  </ul>
                </.trail_step>
              </ol>
            </section>
          </div>
        </:body>
      </.td_detail_page>
    </Layouts.distributor_shell>
    """
  end
end
