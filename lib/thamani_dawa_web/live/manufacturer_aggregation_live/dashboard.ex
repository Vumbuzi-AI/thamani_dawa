defmodule ThamaniDawaWeb.ManufacturerAggregationLive.Dashboard do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Authorization
  alias ThamaniDawa.Manufacturing.Operations
  alias ThamaniDawa.Manufacturing.PalletPacking
  alias ThamaniDawa.Manufacturing.PalletSite

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    open_batches = Operations.list_shipper_aggregation_batches(organization_id)

    {active_batches, packed_open} =
      Enum.split_with(open_batches, &(batch_progress(&1) != :packed))

    packed_batch_count =
      length(packed_open) +
        Operations.count_completed_shipper_aggregation_batches(organization_id)

    {:ok,
     socket
     |> assign(:page_title, "Aggregation")
     |> assign(:pallet_site, PalletSite.current(socket.assigns.current_scope))
     |> assign(:tab, "shippers")
     |> assign(:batches, active_batches)
     |> assign(:packed_batch_count, packed_batch_count)
     |> assign(:picker_open?, false)
     |> assign(:picker_query, "")
     |> assign_drafts()}
  end

  def handle_event("open_batch_picker", _params, socket),
    do: {:noreply, assign(socket, picker_open?: true, picker_query: "")}

  def handle_event("close_batch_picker", _params, socket),
    do: {:noreply, assign(socket, :picker_open?, false)}

  def handle_event("search_batches", %{"q" => query}, socket),
    do: {:noreply, assign(socket, :picker_query, query)}

  def handle_event("discard_draft", %{"id" => id}, socket) do
    scope = socket.assigns.current_scope

    with :ok <- Authorization.authorize(scope, :mfg_aggregate_pallet),
         :ok <- PalletPacking.discard_draft(scope.organization_id, id, {:user, scope.user}) do
      {:noreply,
       socket
       |> put_flash(:info, "Unfinished pallet discarded. Its shippers are free to use again.")
       |> assign_drafts()}
    else
      _error -> {:noreply, put_flash(socket, :error, "That pallet draft could not be discarded.")}
    end
  end

  def handle_event("search", %{"search" => search}, socket) do
    {:noreply, push_patch(socket, to: list_path(socket.assigns.tab, search), replace: true)}
  end

  defp assign_drafts(socket) do
    scope = socket.assigns.current_scope

    drafts =
      if socket.assigns.pallet_site,
        do: PalletPacking.list_drafts(scope.organization_id, {:user, scope.user}),
        else: []

    assign(socket, :drafts, drafts)
  end

  @picker_limit 50

  defp picker_batches(batches, query) do
    batches |> picker_matches(query) |> Enum.take(@picker_limit)
  end

  defp picker_total(batches, query), do: batches |> picker_matches(query) |> length()

  defp picker_matches(batches, query) do
    query = query |> to_string() |> String.trim() |> String.downcase()

    batches
    |> Enum.reject(&(batch_progress(&1) == :packed))
    |> Enum.filter(fn row ->
      query == "" or
        Enum.any?(
          [row.batch.batch_no, row.product.name, row.product.description, row.product.gtin],
          &String.contains?(String.downcase(&1 || ""), query)
        )
    end)
  end

  def handle_params(params, _url, socket) do
    tab = if params["tab"] == "pallets", do: "pallets", else: "shippers"

    {:noreply, assign(socket, tab: tab, search: params["search"] || "")}
  end

  defp list_path(tab, ""), do: ~p"/manufacturer/aggregations?#{%{tab: tab}}"

  defp list_path(tab, search), do: ~p"/manufacturer/aggregations?#{%{tab: tab, search: search}}"

  defp matches?(fields, query) do
    query == "" or
      Enum.any?(fields, fn value ->
        value |> to_string() |> String.downcase() |> String.contains?(query)
      end)
  end

  def render(assigns) do
    query = assigns.search |> String.trim() |> String.downcase()

    assigns =
      assign(
        assigns,
        :matching_batches,
        Enum.filter(assigns.batches, &matches?([&1.batch.batch_no, &1.product.name], query))
      )

    ~H"""
    <Layouts.manufacturer_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/aggregations"}
    >
      <.td_page_header
        title="Aggregation"
        subtitle="Pack serialized units into shippers, then group completed shippers onto pallets."
      >
        <:actions>
          <div
            id="start-aggregation-menu"
            class="td-chip-wrap"
            phx-click-away={JS.hide(to: "#start-aggregation-options")}
          >
            <.td_button
              id="start-aggregation"
              variant="primary"
              label="Start aggregation"
              glyph="plus"
              phx-click={JS.toggle(to: "#start-aggregation-options")}
              aria-haspopup="menu"
            />
            <div id="start-aggregation-options" class="td-popover td-start-menu hidden" role="menu">
              <p class="td-popover-label">Choose an operation</p>
              <button
                id="start-shipper-aggregation"
                type="button"
                phx-click={JS.hide(to: "#start-aggregation-options") |> JS.push("open_batch_picker")}
                class="td-menu-item td-menu-item-rich"
                role="menuitem"
              >
                <span><.td_icon name="package" /></span>
                <span>
                  <strong>Build shippers</strong>
                  <span class="td-note">Pack a serialized batch into shippers.</span>
                </span>
              </button>
              <.link
                :if={@pallet_site}
                id="start-pallet-aggregation"
                navigate={~p"/manufacturer/aggregations/pallets/new"}
                class="td-menu-item td-menu-item-rich"
                role="menuitem"
              >
                <span><.td_icon name="squares-plus" /></span>
                <span>
                  <strong>Build a pallet</strong>
                  <span class="td-note">Scan completed shipper SSCCs onto a pallet.</span>
                </span>
              </.link>
            </div>
          </div>
        </:actions>
      </.td_page_header>

      <nav id="aggregation-tabs" class="td-tabs" aria-label="Aggregation type">
        <.td_tab
          id="aggregation-shippers-tab"
          label="Shippers"
          count={length(@batches)}
          active={@tab == "shippers"}
          patch={list_path("shippers", @search)}
        />
        <.td_tab
          id="aggregation-pallets-tab"
          label="Pallets"
          count={length(@drafts)}
          active={@tab == "pallets"}
          patch={list_path("pallets", @search)}
        />
      </nav>

      <div :if={@tab == "shippers"} id="aggregation-shippers-panel" class="space-y-4 pt-4">
        <section id="aggregation-active-batches" class="td-card">
          <.td_card_header
            title="Batches to pack"
            subtitle="Batches with units not yet packed into shippers. Start or continue packing one."
          />
          <div class="td-toolbar">
            <.td_table_search
              id="aggregation-batch-search"
              value={@search}
              placeholder="Search by batch or product"
              class="is-full"
            />
          </div>

          <p :if={@batches != [] and @matching_batches == []} class="td-empty-card">
            No shipper batches match this search.
          </p>

          <div :if={@batches == []} id="aggregation-batches-empty" class="td-empty-card">
            <%= if @packed_batch_count > 0 do %>
              <p class="td-empty-title">All shippers are packed</p>

              <p class="td-note">
                Start another shipper from a serialized batch, or use the Pallets tab to group packed shippers.
              </p>

              <.td_button
                id="build-shipper-from-batches"
                variant="primary"
                label="Build a shipper"
                navigate={~p"/manufacturer/inventory?tab=batches"}
              />
            <% else %>
              <p class="td-empty-title">No shipper batches yet</p>

              <p class="td-note">
                Batches prepared from Create shippers will appear here while they are ready for or in packing.
              </p>

              <.td_button
                id="view-aggregation-batches"
                variant="secondary"
                label="View batch inventory"
                navigate={~p"/manufacturer/inventory?tab=batches"}
              />
            <% end %>
          </div>

          <div :if={@matching_batches != []} id="aggregation-active-batches-table" class="td-table">
            <table class="min-w-[960px]">
              <thead>
                <tr>
                  <th>Batch</th>
                  <th>Created</th>
                  <th>Product</th>
                  <th>GTIN</th>
                  <th>Packing progress</th>
                  <th>Status</th>
                  <th class="td-row-actions"><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={row <- @matching_batches} id={"aggregation-batch-#{row.batch.id}"}>
                  <td>
                    <.link
                      id={"aggregation-batch-link-#{row.batch.id}"}
                      class="td-table-link font-medium"
                      navigate={~p"/manufacturer/batches/#{row.batch.id}"}
                    >
                      {row.batch.batch_no}
                    </.link>
                  </td>
                  <td id={"aggregation-batch-created-#{row.batch.id}"}>
                    {ThamaniDawaWeb.TimeFormat.date(row.batch.inserted_at)}
                  </td>
                  <td>{row.product.name}</td>
                  <td id={"aggregation-batch-gtin-#{row.batch.id}"} class="td-mono">
                    {row.product.gtin}
                  </td>
                  <td id={"aggregation-batch-progress-#{row.batch.id}"}>
                    <span class="font-medium">{number(row.packed_count)} of {number(
                      row.generated_count
                    )} packed</span>
                    <span class="td-note ml-1">· {number(left_count(row))} left</span>
                  </td>
                  <td><.td_badge tone={batch_tone(row)} label={batch_status(row)} /></td>
                  <td class="td-row-actions">
                    <.td_button
                      id={"prepare-shippers-#{row.batch.id}"}
                      variant="primary"
                      label={batch_action_label(row)}
                      navigate={
                        ~p"/manufacturer/aggregations/batches/#{row.batch.id}/prepare?#{%{return_to: ~p"/manufacturer/aggregations?tab=shippers"}}"
                      }
                    />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <div :if={@tab == "pallets"} id="aggregation-pallets-panel" class="space-y-4 pt-4">
        <section id="aggregation-pallet-drafts" class="td-card">
          <.td_card_header
            title="Unfinished pallets"
            subtitle="Pallets you started but haven't saved. Resume one to keep adding shippers."
          />
          <div :if={@drafts != []} class="td-table">
            <table>
              <thead>
                <tr>
                  <th>Customer</th>
                  <th>Location</th>
                  <th class="is-num">Shippers</th>
                  <th>Last changed</th>
                  <th>Status</th>
                  <th class="td-row-actions"><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={draft <- @drafts} id={"aggregation-draft-#{draft.id}"}>
                  <td>{draft.customer_name || "Not linked yet"}</td>
                  <td>
                    <span class="block">{draft.to_name || "Not chosen yet"}</span>
                    <span :if={draft.to_gln} class="td-note td-mono">{draft.to_gln}</span>
                  </td>
                  <td class="is-num">{number(draft.shipper_count)}</td>
                  <td>{ThamaniDawaWeb.TimeFormat.datetime(draft.updated_at)}</td>
                  <td><.td_badge tone="warning" label="Draft" /></td>
                  <td class="td-row-actions">
                    <.td_button
                      id={"resume-draft-#{draft.id}"}
                      variant="primary"
                      label="Resume"
                      navigate={~p"/manufacturer/aggregations/pallets/drafts/#{draft.id}"}
                    />
                    <.td_button
                      id={"discard-draft-#{draft.id}"}
                      label="Discard"
                      phx-click="discard_draft"
                      phx-value-id={draft.id}
                      data-confirm="Discard this unfinished pallet? Its shippers will be released."
                    />
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <div :if={@drafts == []} id="aggregation-pallet-drafts-empty" class="td-empty-card">
            <p class="td-empty-title">No unfinished pallets</p>
            <p class="td-note">
              Completed pallet SSCCs are available in Inventory.
            </p>
            <.td_button
              id="view-pallet-inventory"
              variant="secondary"
              label="View pallet inventory"
              navigate={~p"/manufacturer/inventory?tab=pallets"}
            />
          </div>
        </section>
      </div>
      <.td_modal
        :if={@picker_open?}
        id="batch-picker-modal"
        show
        title="Build shippers"
        subtitle="Choose a batch that is ready to pack or still being packed into shippers."
        on_cancel={JS.push("close_batch_picker")}
      >
        <:body>
          <form id="batch-picker-search" phx-change="search_batches" phx-submit="search_batches">
            <.td_search
              id="batch-picker-search-input"
              name="q"
              placeholder="Search batch number or product"
              value={@picker_query}
              phx-debounce="150"
              autocomplete="off"
            />
          </form>
          <ul id="batch-picker-list" class="td-picker-list">
            <li
              :for={row <- picker_batches(@batches, @picker_query)}
              id={"batch-picker-#{row.batch.id}"}
            >
              <.link
                navigate={
                  ~p"/manufacturer/aggregations/batches/#{row.batch.id}/prepare?#{%{return_to: ~p"/manufacturer/aggregations?tab=shippers"}}"
                }
                class="td-picker-item"
              >
                <span>
                  <b class="td-mono">{row.batch.batch_no}</b>
                  <span class="td-note">{row.product.name}</span>
                </span>
                <.td_badge tone={batch_tone(row)} label={batch_status(row)} />
              </.link>
            </li>
          </ul>
          <p
            :if={picker_batches(@batches, @picker_query) == []}
            id="batch-picker-empty"
            class="td-note"
          >
            No batches match. Batches appear here once their serials are generated.
          </p>
          <p
            :if={
              picker_total(@batches, @picker_query) > length(picker_batches(@batches, @picker_query))
            }
            id="batch-picker-truncated"
            class="td-note"
          >
            Showing {number(length(picker_batches(@batches, @picker_query)))} of {number(
              picker_total(
                @batches,
                @picker_query
              )
            )} batches. Type a batch number or product name to find others.
          </p>
        </:body>
      </.td_modal>
    </Layouts.manufacturer_shell>
    """
  end

  defp batch_status(row) do
    case batch_progress(row) do
      :packed -> "Packed"
      :packing_in_progress -> "Packing in progress"
      :ready_to_pack -> "Ready to pack"
    end
  end

  defp batch_tone(row) do
    case batch_progress(row) do
      :packed -> "success"
      :packing_in_progress -> "warning"
      :ready_to_pack -> "info"
    end
  end

  defp batch_action_label(row) do
    case batch_progress(row) do
      :packed -> "View shippers"
      :packing_in_progress -> "Continue packing"
      :ready_to_pack -> "Create shippers"
    end
  end

  defp batch_progress(row) do
    cond do
      row.batch.status == "completed" -> :packed
      row.generated_count > 0 and left_count(row) == 0 -> :packed
      row.packed_count > 0 or row.batch.status == "aggregating" -> :packing_in_progress
      true -> :ready_to_pack
    end
  end

  defp left_count(row),
    do: max(row.generated_count - row.packed_count - Map.get(row, :written_off_count, 0), 0)
end
