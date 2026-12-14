defmodule ThamaniDawaWeb.DistributorShipmentLive.Index do
  @moduledoc """
  The distributor's shipments, including returns to suppliers, with status
  tabs: Awaiting dispatch (approved, not yet shipped), To approve (submitted),
  Packing (draft), Dispatched and Rejected.
  Search and the date filter work in place. The list refreshes live when the
  mobile app changes a shipment.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Customers
  alias ThamaniDawa.Distributor
  alias ThamaniDawa.Distributor.Shipment
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.DistributorShipmentLive.DispatchModal
  alias ThamaniDawaWeb.{DateRangeFilter, LiveAuthorization, SiteScoping, TimeFormat}

  @statuses ["awaiting_dispatch", "submitted", "draft", "dispatched", "rejected"]
  @filter_keys ["status", "search", "customer", "mobile_user_id", "date", "date_from", "date_to"]

  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    if connected?(socket), do: Distributor.subscribe(organization_id)

    {:ok,
     socket
     |> assign(
       :customers,
       Customers.list_customers(
         organization_id,
         SiteScoping.default_site_id(socket.assigns.current_scope)
       )
     )
     |> assign(:summaries, %{})
     |> assign(:can_dispatch?, LiveAuthorization.can?(socket, :dist_shipment_dispatch))
     |> assign(:epcis_automatic?, Organizations.epcis_submission_automatic?(organization_id))
     |> assign(:dispatching, nil)
     |> stream(:shipments, [])}
  end

  def handle_params(params, _url, socket) do
    filters = %{
      "status" => status_param(params["status"]),
      "search" => params["search"] || "",
      "customer" => params["customer"] || "",
      "mobile_user_id" => params["mobile_user_id"] || "",
      "date" => DateRangeFilter.valid_preset(params["date"]),
      "date_from" => params["date_from"] || "",
      "date_to" => params["date_to"] || ""
    }

    {:noreply,
     socket
     |> assign(:page_title, "Shipments")
     |> assign(:base_path, "/distributor/shipments")
     |> assign(:filters, filters)
     |> assign(:page, page_number(params))
     |> safe_load_shipments()}
  end

  def handle_event("retry_load", _params, socket), do: {:noreply, safe_load_shipments(socket)}

  def handle_event("search", %{"search" => search}, socket),
    do: {:noreply, push_patch(socket, to: filter_path(socket, %{"search" => search}))}

  def handle_event("set_filter", %{"field" => field, "value" => value}, socket)
      when field in ["customer", "mobile_user_id", "status"],
      do: {:noreply, push_patch(socket, to: filter_path(socket, %{field => value}))}

  def handle_event("set_date_preset", %{"value" => value}, socket) do
    changes = %{"date" => value, "date_from" => "", "date_to" => ""}
    {:noreply, push_patch(socket, to: filter_path(socket, changes))}
  end

  def handle_event("apply_date_range", params, socket) do
    from = params["date_from"] || ""
    to = params["date_to"] || ""
    preset = if from == "" and to == "", do: "", else: "custom"
    changes = %{"date" => preset, "date_from" => from, "date_to" => to}
    {:noreply, push_patch(socket, to: filter_path(socket, changes))}
  end

  def handle_event("clear_filters", _params, socket) do
    changes = Map.new(@filter_keys -- ["status"], &{&1, ""})
    {:noreply, push_patch(socket, to: filter_path(socket, changes))}
  end

  def handle_event("open_ship", %{"id" => id}, socket) do
    if socket.assigns.can_dispatch? do
      shipment = Distributor.get_shipment!(socket.assigns.current_scope.organization_id, id)

      if Shipment.awaiting_ship_out?(shipment),
        do: {:noreply, assign(socket, :dispatching, shipment)},
        else: {:noreply, already_dispatched(socket)}
    else
      LiveAuthorization.deny(socket)
    end
  end

  def handle_event("close_ship", _params, socket),
    do: {:noreply, assign(socket, :dispatching, nil)}

  def handle_event("ship", _params, %{assigns: %{dispatching: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("ship", _params, socket) do
    %{current_scope: scope, dispatching: shipment} = socket.assigns
    socket = assign(socket, :dispatching, nil)

    case Distributor.ship_shipment(scope, scope.organization_id, scope.user, shipment.id) do
      {:ok, _shipment} ->
        {:noreply,
         socket
         |> load_shipments()
         |> put_flash(:info, DispatchModal.success_message(socket.assigns.epcis_automatic?))}

      {:error, :already_shipped} ->
        {:noreply, already_dispatched(socket)}

      {:error, :forbidden} ->
        LiveAuthorization.deny(socket)

      {:error, reason} ->
        require Logger
        Logger.warning("Distributor dispatch #{shipment.id} failed: #{inspect(reason)}")
        {:noreply, put_flash(socket, :error, "Shipment could not be dispatched.")}
    end
  end

  def handle_info({:distributor_shipment, _event, _shipment_id}, socket),
    do: {:noreply, load_shipments(socket)}

  defp already_dispatched(socket) do
    socket
    |> load_shipments()
    |> put_flash(:info, "This shipment is no longer waiting for dispatch.")
  end

  # Older links use the raw status for approved shipments.
  defp status_param("approved"), do: "awaiting_dispatch"
  defp status_param(status) when status in @statuses, do: status
  defp status_param(_status), do: ""

  # A dropped database connection shows the "didn't load" state with Try
  # again instead of crashing the LiveView into a reconnect loop.
  defp safe_load_shipments(socket) do
    socket |> load_shipments() |> assign(:load_error, false)
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      require Logger
      Logger.warning("Distributor list failed to load: " <> Exception.message(error))

      socket
      |> assign(:load_error, true)
      |> assign(:counts, Map.new(@statuses, &{&1, 0}))
      |> assign(:summaries, %{})
      |> assign(:page_info, %{total_entries: 0, page_number: 1, page_size: 25, total_pages: 1})
      |> stream(:shipments, [], reset: true)
  end

  defp load_shipments(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    %{filters: filters} = socket.assigns

    {from, to} =
      DateRangeFilter.resolve(filters["date"], filters["date_from"], filters["date_to"])

    status = if filters["status"] == "", do: nil, else: filters["status"]
    date_opts = %{date_from: from, date_to: to}

    result =
      Distributor.list_shipments(
        organization_id,
        Map.merge(date_opts, %{
          status: status,
          search: filters["search"],
          destination_gln: filters["customer"],
          mobile_user_id: parse_id(filters["mobile_user_id"]),
          origin_site_id: SiteScoping.default_site_id(socket.assigns.current_scope),
          page: socket.assigns.page
        })
      )

    counts =
      tab_counts(organization_id, SiteScoping.default_site_id(socket.assigns.current_scope))

    summaries =
      Distributor.destination_summaries(
        organization_id,
        result.entries |> Enum.map(& &1.destination_gln) |> Enum.reject(&is_nil/1)
      )

    socket
    |> assign(:counts, counts)
    |> assign(:summaries, summaries)
    |> assign(:page_info, Map.delete(result, :entries))
    |> stream(:shipments, result.entries, reset: true)
  end

  defp tab_counts(organization_id, site_id) do
    {approved, counts} =
      organization_id |> Distributor.status_counts(site_id) |> Map.pop("approved", 0)

    dispatched = Distributor.dispatched_count(organization_id, site_id)

    Map.merge(counts, %{
      "awaiting_dispatch" => max(approved - dispatched, 0),
      "dispatched" => dispatched
    })
  end

  defp filter_path(socket, changes) do
    query =
      socket.assigns.filters
      |> Map.merge(changes)
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.new()

    "#{socket.assigns.base_path}?#{URI.encode_query(query)}" |> String.trim_trailing("?")
  end

  defp tab_path(base_path, filters, status) do
    query =
      filters
      |> Map.put("status", status)
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
      |> Map.new()

    if query == %{}, do: base_path, else: "#{base_path}?#{URI.encode_query(query)}"
  end

  defp pagination_path(base_path, filters), do: tab_path(base_path, filters, filters["status"])

  defp page_number(params) do
    case Integer.parse(params["page"] || "1") do
      {page, ""} when page > 0 -> page
      _ -> 1
    end
  end

  defp parse_id(value) do
    case Integer.parse(value || "") do
      {id, ""} -> id
      _ -> nil
    end
  end

  defp filtered?(filters),
    do:
      Enum.any?(["search", "customer", "mobile_user_id", "date"], &(filters[&1] not in [nil, ""]))

  defp unit_count(shipment), do: shipment.shippers |> Enum.map(&length(&1.items)) |> Enum.sum()

  defp holder(%{status: "draft", assigned_to: %{name: _} = mobile_user}), do: mobile_user
  defp holder(%{submitted_by: %{name: _} = mobile_user}), do: mobile_user
  defp holder(%{assigned_to: %{name: _} = mobile_user}), do: mobile_user
  defp holder(shipment), do: portal_packer(shipment)

  defp portal_packer(%{events: events}) when is_list(events) do
    events
    |> Enum.filter(&(&1.event == "submitted"))
    |> Enum.sort_by(& &1.id)
    |> List.last()
    |> case do
      %{user: %{name: _} = user} -> user
      _ -> nil
    end
  end

  defp portal_packer(_shipment), do: nil

  defp products(shipment) do
    shipment.shippers
    |> Enum.flat_map(fn shipper ->
      [shipper.product_name | Enum.map(shipper.items, & &1.product_name)]
    end)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.map(&(&1 |> String.split(" ") |> List.first()))
    |> Enum.uniq()
    |> case do
      [] -> "None yet"
      names -> Enum.join(names, ", ")
    end
  end

  defp order_badge(assigns) do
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

  defp status_long(%{status: "draft"}), do: "Draft"
  defp status_long(%{status: "submitted"}), do: "Submitted for approval"
  defp status_long(%{status: "rejected"}), do: "Rejected"
  defp status_long(%{status: "approved", shipped_at: nil}), do: "Approved, awaiting dispatch"
  defp status_long(%{status: "approved"}), do: "Dispatched"
  defp status_long(%{status: other}), do: other

  defp customer_for(customers, gln), do: Enum.find(customers, &(&1.gln == gln))

  defp detail_path(shipment), do: ~p"/distributor/shipments/#{shipment.id}"

  defp short_time(nil), do: "—"
  defp short_time(value), do: TimeFormat.short_datetime(value)

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={@base_path}
      crumb={@page_title}
    >
      <section class="td-recipe td-list-page" id="distributor-shipments-page">
        <.td_page_header
          title="Shipments"
          subtitle="Your mobile team packs drafts; approve them to issue any new SSCCs, then dispatch when they leave."
        >
          <:actions>
            <.td_button
              id="import-distributor-shipments"
              label="Import CSV"
              glyph="arrow-up-tray"
              navigate={~p"/distributor/shipments/import"}
            />
            <.td_button
              id="new-distributor-shipment"
              variant="primary"
              label="New shipment"
              glyph="plus"
              navigate={~p"/distributor/shipments/new"}
            />
          </:actions>
        </.td_page_header>

        <nav class="td-tabs" aria-label={"#{@page_title} status"}>
          <.td_tab
            id="tab-all"
            label="All"
            count={@counts |> Map.values() |> Enum.sum()}
            active={@filters["status"] == ""}
            patch={tab_path(@base_path, @filters, "")}
          />
          <.td_tab
            :for={
              {status, label} <- [
                {"awaiting_dispatch", "Awaiting dispatch"},
                {"submitted", "To approve"},
                {"draft", "Packing"},
                {"dispatched", "Dispatched"},
                {"rejected", "Rejected"}
              ]
            }
            id={"tab-#{status}"}
            label={label}
            count={Map.get(@counts, status, 0)}
            active={@filters["status"] == status}
            patch={tab_path(@base_path, @filters, status)}
          />
        </nav>

        <div class="td-toolbar">
          <form
            id="distributor-shipment-search"
            class="td-search-grow"
            phx-change="search"
            phx-submit="search"
            onsubmit="return false"
          >
            <.td_search
              name="search"
              value={@filters["search"]}
              placeholder="Search shipment, order, customer, SSCC or batch"
              phx-debounce="250"
            />
          </form>
          <.td_date_filter
            id="shipments-date"
            label="Created"
            preset={@filters["date"]}
            date_from={@filters["date_from"]}
            date_to={@filters["date_to"]}
          />
        </div>

        <div :if={@page_info.total_entries == 0} id="shipments-empty" class="td-pad td-empty-wrap">
          <div class="td-card td-empty-card">
            <%= cond do %>
              <% @load_error -> %>
                <p class="td-empty-title" id="list-load-error">
                  Shipments didn't load
                </p>
                <p class="td-note">
                  Thamani couldn't reach the server. Check your connection, then try again.
                </p>
                <.td_button id="retry-load" phx-click="retry_load" label="Try again" />
              <% filtered?(@filters) -> %>
                <p class="td-empty-title">Nothing matches</p>
                <p class="td-note">Try a different search, or clear the filters.</p>
                <.td_button id="clear-filters" phx-click="clear_filters" label="Clear filters" />
              <% true -> %>
                <p class="td-empty-title">No shipments yet</p>
                <p class="td-note">
                  Create a shipment and any mobile user at the warehouse can start packing it.
                </p>
                <.td_button
                  id="empty-new-shipment"
                  navigate={~p"/distributor/shipments/new"}
                  label="New shipment"
                />
            <% end %>
          </div>
        </div>

        <div class="td-list-table" hidden={@page_info.total_entries == 0}>
          <table class="td-rows td-shipments-table" id="distributor-shipments-table">
            <colgroup>
              <col class="td-shipments-col-order" />
              <col class="td-shipments-col-customer" />
              <col class="td-shipments-col-status" />
              <col class="td-shipments-col-units" />
              <col class="td-shipments-col-packer" />
              <col class="td-shipments-col-updated" />
              <col class="td-shipments-col-actions" />
            </colgroup>
            <thead>
              <tr>
                <th>Order</th>
                <th>Customer</th>
                <th>Status</th>
                <th class="is-num">Shippers / units</th>
                <th>Packed by</th>
                <th>Updated (EAT)</th>
                <th class="td-row-actions"><span class="sr-only">Actions</span></th>
              </tr>
            </thead>
            <tbody id="distributor-shipments" phx-update="stream">
              <tr
                :for={{dom_id, shipment} <- @streams.shipments}
                id={dom_id}
                class="is-link"
                phx-click={JS.navigate(detail_path(shipment))}
              >
                <td>
                  <.td_pid id={"#{dom_id}-order"} label={shipment.order_number}>
                    <:peek>
                      <.td_peek
                        kind="Order"
                        title={shipment.order_number}
                        subtitle={
                          Enum.join(
                            Enum.reject(
                              [shipment.destination_company, shipment.destination_address],
                              &is_nil/1
                            ),
                            " · "
                          )
                        }
                      >
                        <:badge>
                          <.order_badge status={shipment.status} shipped_at={shipment.shipped_at} />
                        </:badge>
                        <:row label="Order">{shipment.order_number || shipment.reference}</:row>
                        <:row label="Status">{status_long(shipment)}</:row>
                        <:row label="Shippers / units">
                          {number(length(shipment.shippers))} / {number(unit_count(shipment))}
                        </:row>
                        <:row label="Products">{products(shipment)}</:row>
                        <:row label="Packed by">
                          {(holder(shipment) && holder(shipment).name) || "Not started"}
                        </:row>
                        <:row :if={shipment.submitted_at} label="Submitted">
                          {TimeFormat.datetime(shipment.submitted_at)} EAT
                        </:row>
                        <:action>
                          <.td_button
                            navigate={detail_path(shipment)}
                            label="Open order"
                            glyph="arrow-right"
                          />
                        </:action>
                      </.td_peek>
                    </:peek>
                  </.td_pid>
                  <span :if={shipment.is_return} class="td-sub td-s12">
                    <.td_badge tone="neutral" label="Return" />
                  </span>
                </td>
                <td class="td-shipment-customer">
                  <div
                    class="td-shipment-customer-name"
                    title={shipment.destination_company || "Unknown customer"}
                  >
                    <.td_pid id={"#{dom_id}-customer"} label={shipment.destination_company || "—"}>
                      <:peek>
                        <.customer_peek
                          shipment={shipment}
                          customer={customer_for(@customers, shipment.destination_gln)}
                          summary={Map.get(@summaries, shipment.destination_gln)}
                        />
                      </:peek>
                    </.td_pid>
                  </div>
                  <span
                    class="td-sub td-s12 td-shipment-customer-address"
                    title={shipment.destination_address}
                  >
                    {shipment.destination_address}
                  </span>
                </td>
                <td><.order_badge status={shipment.status} shipped_at={shipment.shipped_at} /></td>
                <td class="is-num">
                  {number(length(shipment.shippers))} / {number(unit_count(shipment))}
                </td>
                <td>
                  <.td_person_cell
                    :if={holder(shipment)}
                    name={holder(shipment).name}
                    seed={holder(shipment).id}
                  />
                  <span :if={!holder(shipment)} class="td-muted">Not started</span>
                </td>
                <td>{short_time(shipment.updated_at)}</td>
                <td class="td-row-actions">
                  <.td_button
                    :if={@can_dispatch? and Shipment.awaiting_ship_out?(shipment)}
                    id={"dispatch-shipment-#{shipment.id}"}
                    label="Dispatch"
                    glyph="truck"
                    phx-click="open_ship"
                    phx-value-id={shipment.id}
                  />
                </td>
              </tr>
            </tbody>
          </table>
          <.td_pagination
            page={@page_info}
            path={pagination_path(@base_path, Map.delete(@filters, "page"))}
            patch
            noun="shipments"
          />
        </div>
      </section>

      <DispatchModal.dispatch_modal
        :if={@dispatching}
        shipment={@dispatching}
        unit_count={unit_count(@dispatching)}
        epcis_automatic?={@epcis_automatic?}
      />
    </Layouts.distributor_shell>
    """
  end

  attr :shipment, :map, required: true
  attr :customer, :any, default: nil
  attr :summary, :any, default: nil

  defp customer_peek(assigns) do
    ~H"""
    <.td_peek
      kind="Customer"
      icon="address-book"
      title={@shipment.destination_company || @shipment.destination_gln}
      subtitle={@shipment.destination_address}
    >
      <:badge>
        <.td_badge :if={@customer} tone="success" label="Saved" />
        <.td_badge :if={!@customer} tone="neutral" label="Not saved" />
      </:badge>
      <:row label="GLN" mono>{@shipment.destination_gln}</:row>
      <:row label="Open orders">{(@summary && @summary.open_orders) || 0}</:row>
      <:row label="Last shipment">
        {if @summary && @summary.last_shipment,
          do:
            "#{@summary.last_shipment.order_number || @summary.last_shipment.reference}, #{TimeFormat.date(@summary.last_shipment.approved_at)}",
          else: "None yet"}
      </:row>
      <:row :if={@customer && @customer.contact_phone} label="Contact">
        {@customer.contact_phone}
      </:row>
    </.td_peek>
    """
  end
end
