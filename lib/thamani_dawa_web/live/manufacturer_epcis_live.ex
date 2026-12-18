defmodule ThamaniDawaWeb.ManufacturerEpcisLive do
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.EpcisReporting,
    only: [manufacturer_epcis_body: 1]

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Epcis.Client
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.SubmissionWorker
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.EpcisReporting
  alias ThamaniDawaWeb.LiveAuthorization

  @page_size 10

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    epcis_portal =
      if Scope.admin?(scope) and is_nil(scope.current_site_id),
        do: :organization,
        else: :manufacturer

    # This page is only reached from the manufacturer sidebar, so it keeps
    # that sidebar; an org admin still gets the all-sites filter.
    epcis_path = ~p"/manufacturer/epcis"

    {:ok,
     socket
     |> assign(:epcis_portal, epcis_portal)
     |> assign(:epcis_path, epcis_path)
     |> assign(:page_title, "TNT reporting")
     |> assign(:inspecting_event, nil)
     |> assign(:inspection_tab, :overview)
     |> assign(:search_query, "")
     |> assign(:selected_status, "all")
     |> assign(:page, 1)
     |> assign(:site_filter, "")
     |> assign(:site_gln, current_site_gln(socket.assigns.current_scope))
     |> assign(:confirm_action, nil)
     |> stream_configure(:batches, dom_id: fn batch -> "epcis-batch-#{batch.id}" end)
     |> reload()}
  end

  def handle_event("refresh", _params, socket), do: {:noreply, reload(socket)}

  def handle_event("filter_status", %{"status" => status}, socket) do
    if EpcisReporting.status_group?(status),
      do: {:noreply, socket |> assign(selected_status: status, page: 1) |> reload()},
      else: {:noreply, socket}
  end

  def handle_event("search", %{"search" => query}, socket) do
    {:noreply, socket |> assign(search_query: query, page: 1) |> reload()}
  end

  def handle_event("set_site", _params, %{assigns: %{site_gln: site_gln}} = socket)
      when is_binary(site_gln),
      do: {:noreply, socket}

  def handle_event("set_site", %{"value" => gln}, socket) do
    {:noreply, socket |> assign(:site_filter, gln) |> assign(:page, 1) |> reload()}
  end

  def handle_event("page", %{"to" => page}, socket) do
    {:noreply, socket |> assign(:page, parse_page(page)) |> reload()}
  end

  def handle_event("inspect_payload", %{"id" => id} = params, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    event = Outbox.get_event!(organization_id, id)

    tab = if params["tab"] == "diagnostics", do: :issues, else: :overview

    {:noreply, socket |> assign(:inspecting_event, event) |> assign(:inspection_tab, tab)}
  end

  def handle_event("close_inspect", _params, socket) do
    {:noreply, assign(socket, :inspecting_event, nil)}
  end

  def handle_event("select_inspection_tab", %{"tab" => tab}, socket)
      when tab in ["overview", "issues", "delivery", "request", "response"] do
    {:noreply, assign(socket, :inspection_tab, String.to_existing_atom(tab))}
  end

  def handle_event("prompt_send_batch", %{"id" => id}, socket) do
    case Map.fetch(socket.assigns.batch_index, id) do
      {:ok, batch_no} ->
        {:noreply, assign(socket, :confirm_action, {:send_batch, id, batch_no})}

      :error ->
        {:noreply, put_flash(socket, :error, "That batch could not be found.")}
    end
  end

  def handle_event("send_batch", %{"id" => id}, socket) do
    if LiveAuthorization.can?(socket, :integrations_retry),
      do: do_send_batch(id, socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("cancel_confirm", _params, socket),
    do: {:noreply, assign(socket, :confirm_action, nil)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp do_send_batch(id, socket) do
    organization = socket.assigns.organization

    cond do
      not Organizations.epcis_api_key_configured?(organization, "manufacturer") ->
        {:noreply, put_flash(socket, :error, missing_key_message())}

      Organizations.epcis_tier_paused?(organization, "manufacturer") ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Reporting is paused. Update the PPB API key to resume sending."
         )}

      true ->
        send_pending_batch(socket, organization, id)
    end
  end

  defp send_pending_batch(socket, organization, id) do
    case Map.fetch(socket.assigns.batch_pending_counts, id) do
      {:ok, count} when is_integer(count) and count > 0 ->
        enqueue_send(organization.id, id)

        {:noreply,
         socket
         |> reload()
         |> assign(:confirm_action, nil)
         |> put_flash(
           :info,
           "Sending #{number(count)} pending event#{if count == 1, do: "", else: "s"} for this batch to TNT now."
         )}

      _other ->
        {:noreply, put_flash(socket, :error, "This batch has no pending events to send.")}
    end
  end

  defp enqueue_send(organization_id, "unbatched"),
    do: SubmissionWorker.enqueue_now_unbatched(organization_id)

  defp enqueue_send(organization_id, id),
    do: SubmissionWorker.enqueue_now_for_batch(organization_id, String.to_integer(id))

  defp missing_key_message, do: "Add your PPB TNT API key before sending EPCIS events."

  defp tnt_keys_missing?(organization),
    do: not Organizations.epcis_api_key_configured?(organization, "manufacturer")

  defp api_keys_path(%{assigns: %{epcis_portal: :organization}}),
    do: ~p"/org/settings?tab=integrations&section=tnt"

  defp api_keys_path(_socket), do: ~p"/manufacturer/settings?tab=integrations&section=tnt"

  defp reload(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    organization = Organizations.get_organization!(organization_id)
    site_names = site_names_by_gln(organization_id)

    scope_gln = scope_gln(socket)

    events =
      organization_id
      |> Outbox.list_events(limit: 1000, tier: "manufacturer")
      |> filter_site(scope_gln)

    events = Enum.sort_by(events, &{DateTime.to_unix(&1.occurred_at), &1.id})

    links = Outbox.batch_ids_by_event(Enum.map(events, & &1.id))

    events_by_batch =
      events
      |> Enum.flat_map(fn event -> Enum.map(Map.get(links, event.id, []), &{&1, event}) end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    batch_ids = Map.keys(events_by_batch)

    unbatched_events = Enum.reject(events, &Map.has_key?(links, &1.id))

    batch_rows = Manufacturing.list_batches_for_epcis(organization_id, batch_ids)
    batch_nos = Map.new(batch_rows, &{&1.id, &1.batch_no})

    batches =
      batch_rows
      |> filter_batches_by_search(socket.assigns.search_query)
      |> Enum.map(fn row ->
        all_events = Map.get(events_by_batch, row.id, [])

        batch_events =
          Enum.filter(
            all_events,
            &EpcisReporting.in_status_group?(&1.status, socket.assigns.selected_status)
          )

        %{
          id: row.id,
          batch_no: row.batch_no,
          product_name: row.product_name,
          gtin: row.gtin,
          events: batch_events,
          also_in: also_in(batch_events, row.id, links, batch_nos),
          pending_count: Enum.count(all_events, &(&1.status == "pending"))
        }
      end)
      |> Enum.reject(&(&1.events == []))

    unbatched_group = unbatched_group(unbatched_events, socket.assigns)

    total_batches = length(batches)
    total_pages = max(ceil(total_batches / @page_size), 1)
    page = min(max(socket.assigns.page, 1), total_pages)
    page_batches = Enum.slice(batches, (page - 1) * @page_size, @page_size)

    visible_batches =
      if page == 1 and unbatched_group, do: [unbatched_group | page_batches], else: page_batches

    page_from = if total_batches == 0, do: 0, else: (page - 1) * @page_size + 1
    page_to = min(page * @page_size, total_batches)

    socket
    |> assign(:organization, organization)
    |> assign(:tnt_keys_missing?, tnt_keys_missing?(organization))
    |> assign(:paused?, Organizations.epcis_tier_paused?(organization, "manufacturer"))
    |> assign(:api_keys_path, api_keys_path(socket))
    |> assign(:submission_enabled?, Client.enabled?())
    |> assign(:paused_tiers, paused_tiers(organization, ["manufacturer"]))
    |> assign(:page, page)
    |> assign(:pagination, %{
      from: page_from,
      to: page_to,
      total: total_batches,
      current: page,
      pages: total_pages
    })
    |> assign(:batch_index, Map.new(visible_batches, &{to_string(&1.id), &1.batch_no}))
    |> assign(
      :batch_pending_counts,
      Map.new(visible_batches, &{to_string(&1.id), &1.pending_count})
    )
    |> assign(:status_counts, status_counts(organization_id, events, scope_gln))
    |> assign(:site_names, site_names)
    |> assign(
      :site_options,
      if(socket.assigns.site_gln,
        do: [],
        else: site_options(socket.assigns.epcis_portal, site_names)
      )
    )
    |> assign(
      :show_location?,
      socket.assigns.epcis_portal == :organization and is_nil(scope_gln) and
        map_size(site_names) > 1
    )
    |> stream(:batches, visible_batches, reset: true)
  end

  defp also_in(events, batch_id, links, batch_nos) do
    Map.new(events, fn event ->
      others =
        links
        |> Map.get(event.id, [])
        |> Enum.reject(&(&1 == batch_id))
        |> Enum.map(&Map.get(batch_nos, &1))
        |> Enum.reject(&is_nil/1)
        |> Enum.sort()

      {event.id, others}
    end)
  end

  defp unbatched_group(events, assigns) do
    shown =
      Enum.filter(events, &EpcisReporting.in_status_group?(&1.status, assigns.selected_status))

    if shown == [] or String.trim(assigns.search_query) != "" do
      nil
    else
      %{
        id: "unbatched",
        batch_no: nil,
        product_name: "Events that could not be traced to a batch",
        gtin: nil,
        events: shown,
        also_in: %{},
        pending_count: Enum.count(events, &(&1.status == "pending"))
      }
    end
  end

  defp parse_page(page) when is_integer(page), do: max(page, 1)

  defp parse_page(page) when is_binary(page) do
    case Integer.parse(page) do
      {value, ""} -> max(value, 1)
      _error -> 1
    end
  end

  defp parse_page(_page), do: 1

  defp paused_tiers(organization, tiers),
    do: Enum.filter(tiers, &Organizations.epcis_tier_paused?(organization, &1))

  defp site_names_by_gln(organization_id) do
    organization_id
    |> Sites.list_sites()
    |> Map.new(&{&1.gln, &1.name})
  end

  defp filter_batches_by_search(batches, query) when is_binary(query) do
    query = query |> String.trim() |> String.downcase()

    if query == "" do
      batches
    else
      Enum.filter(batches, fn batch ->
        String.contains?(String.downcase(batch.batch_no || ""), query)
      end)
    end
  end

  defp filter_site(events, nil), do: events
  defp filter_site(events, gln), do: Enum.filter(events, &(EpcisReporting.event_gln(&1) == gln))

  defp scope_gln(%{assigns: %{site_gln: site_gln}}) when is_binary(site_gln), do: site_gln
  defp scope_gln(%{assigns: %{epcis_portal: :organization, site_filter: ""}}), do: nil
  defp scope_gln(%{assigns: %{epcis_portal: :organization, site_filter: gln}}), do: gln
  defp scope_gln(_socket), do: nil

  defp current_site_gln(scope) do
    with site_id when not is_nil(site_id) <- scope.current_site_id,
         %{gln: gln} <- Sites.get_site!(scope.organization_id, site_id) do
      gln
    else
      _ -> nil
    end
  end

  defp site_options(:organization, site_names) do
    sites = Enum.sort_by(site_names, fn {_gln, name} -> name end)
    [{"", "All sites"} | sites]
  end

  defp site_options(_portal, _site_names), do: []

  defp status_counts(organization_id, events, scope_gln) do
    counts =
      if is_nil(scope_gln),
        do: Outbox.count_by_status(organization_id, tier: "manufacturer"),
        else: Enum.frequencies_by(events, & &1.status)

    counts
    |> Map.take(["pending", "blocked", "accepted", "warning", "rejected", "dead"])
    |> then(
      &Map.merge(
        %{
          "pending" => 0,
          "blocked" => 0,
          "accepted" => 0,
          "warning" => 0,
          "rejected" => 0,
          "dead" => 0
        },
        &1
      )
    )
  end

  def render(%{epcis_portal: :organization} = assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@epcis_path}
    >
      <.manufacturer_epcis_body
        empty_copy="Generate serials or complete a batch and its events will appear here."
        status_counts={@status_counts}
        selected_status={@selected_status}
        automatic?={@organization.manufacturer_epcis_mode == :automatic}
        submission_enabled?={@submission_enabled?}
        paused_tiers={@paused_tiers}
        paused?={@paused?}
        tnt_keys_missing?={@tnt_keys_missing?}
        api_keys_path={@api_keys_path}
        batches={@streams.batches}
        site_names={@site_names}
        show_location?={@show_location?}
        site_options={@site_options}
        site_filter={@site_filter}
        inspecting_event={@inspecting_event}
        inspection_tab={@inspection_tab}
        confirm_action={@confirm_action}
        search_query={@search_query}
        pagination={@pagination}
      />
    </Layouts.manufacturer_shell>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={@epcis_path}
    >
      <.manufacturer_epcis_body
        empty_copy="Generate serials or complete a batch and their events will appear here."
        status_counts={@status_counts}
        selected_status={@selected_status}
        automatic?={@organization.manufacturer_epcis_mode == :automatic}
        submission_enabled?={@submission_enabled?}
        paused_tiers={@paused_tiers}
        paused?={@paused?}
        tnt_keys_missing?={@tnt_keys_missing?}
        api_keys_path={@api_keys_path}
        batches={@streams.batches}
        site_names={@site_names}
        show_location?={@show_location?}
        inspecting_event={@inspecting_event}
        inspection_tab={@inspection_tab}
        confirm_action={@confirm_action}
        search_query={@search_query}
        pagination={@pagination}
      />
    </Layouts.manufacturer_shell>
    """
  end
end
