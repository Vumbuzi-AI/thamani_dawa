defmodule ThamaniDawaWeb.DistributorEpcisLive do
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.EpcisReporting, only: [epcis_body: 1]

  alias ThamaniDawaWeb.EpcisReporting

  alias ThamaniDawa.Accounts.Scope
  alias ThamaniDawa.Epcis.Client
  alias ThamaniDawa.Epcis.EventBatches
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Epcis.SubmissionWorker
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Sites
  alias ThamaniDawaWeb.LiveAuthorization

  def handle_params(_params, url, socket) do
    socket =
      case URI.parse(url).path do
        "/distributor/epcis" ->
          assign(socket, epcis_portal: :distributor, epcis_path: ~p"/distributor/epcis")

        "/org/epcis" ->
          assign(socket, epcis_portal: :organization, epcis_path: ~p"/org/epcis")

        _path ->
          socket
      end

    {:noreply, reload(socket)}
  end

  @page_size 10

  def mount(_params, _session, socket) do
    epcis_portal =
      if Scope.admin?(socket.assigns.current_scope), do: :organization, else: :distributor

    epcis_path =
      if epcis_portal == :organization, do: ~p"/org/epcis", else: ~p"/distributor/epcis"

    {:ok,
     socket
     |> assign(:epcis_portal, epcis_portal)
     |> assign(:epcis_path, epcis_path)
     |> assign(:page_title, "TNT reporting")
     |> assign(:inspecting_event, nil)
     |> assign(:inspection_tab, :overview)
     |> assign(:selected_status, "all")
     |> assign(:search_query, "")
     |> assign(:page, 1)
     |> assign(:site_filter, "")
     |> assign(:confirm_action, nil)
     |> stream_configure(:events, dom_id: fn event -> "epcis-events-#{event.id}" end)
     |> stream_configure(:batches, dom_id: fn batch -> "epcis-batch-#{batch.id}" end)
     |> stream(:events, [])
     |> stream(:batches, [])}
  end

  def handle_event("refresh", _params, socket) do
    {:noreply, reload(socket)}
  end

  def handle_event("filter_status", %{"status" => status}, socket) do
    if EpcisReporting.status_group?(status),
      do: {:noreply, socket |> assign(:selected_status, status) |> assign(:page, 1) |> reload()},
      else: {:noreply, socket}
  end

  def handle_event("filter_status", _params, socket), do: {:noreply, socket}

  def handle_event("search", %{"search" => query}, socket) do
    {:noreply, socket |> assign(:search_query, query) |> assign(:page, 1) |> reload()}
  end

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

  def handle_event("resubmit", %{"id" => id}, socket) do
    if LiveAuthorization.can?(socket, :integrations_retry),
      do: do_resubmit(id, socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("discard", %{"id" => id}, socket) do
    if LiveAuthorization.can?(socket, :integrations_retry),
      do: do_discard(id, socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("send_event", %{"id" => id}, socket) do
    if LiveAuthorization.can?(socket, :integrations_retry),
      do: do_send_event(id, socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("set_submission_mode", %{"mode" => mode} = params, socket)
      when mode in ["automatic", "manual"] do
    if LiveAuthorization.can?(socket, :integrations_manage),
      do: do_set_submission_mode(params, socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("send_now", _params, socket) do
    if LiveAuthorization.can?(socket, :integrations_retry),
      do: do_send_now(socket),
      else: LiveAuthorization.deny(socket)
  end

  def handle_event("prompt_send_now", _params, socket),
    do: {:noreply, assign(socket, :confirm_action, :send_now)}

  def handle_event("prompt_send_event", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :confirm_action, {:send_event, id})}

  def handle_event("prompt_resubmit", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :confirm_action, {:resubmit, id})}

  def handle_event("prompt_discard", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :confirm_action, {:discard, id})}

  def handle_event("cancel_confirm", _params, socket),
    do: {:noreply, assign(socket, :confirm_action, nil)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp do_resubmit(id, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    event = Outbox.get_event!(organization_id, id)

    case Outbox.resubmit(event) do
      %OutboxEvent{status: "pending"} ->
        socket = assign(reload(socket), :confirm_action, nil)

        {:noreply,
         put_flash(
           socket,
           :info,
           "Event #{short_id(event.event_id)} requeued. It will be resubmitted with the same eventID."
         )}

      _ ->
        {:noreply, put_flash(socket, :error, "Only rejected or dead events can be resubmitted.")}
    end
  end

  defp do_discard(id, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    event = Outbox.get_event!(organization_id, id)

    case Outbox.discard(event) do
      {:ok, _event} ->
        {:noreply,
         socket
         |> reload()
         |> assign(:confirm_action, nil)
         |> put_flash(
           :info,
           "Event #{short_id(event.event_id)} discarded. Pending events can send again."
         )}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Only rejected events can be discarded.")}
    end
  end

  defp do_send_event(id, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    event = Outbox.get_event!(organization_id, id)

    cond do
      not Organizations.epcis_api_key_configured?(
        socket.assigns.organization,
        event.participant_tier
      ) ->
        {:noreply, put_flash(socket, :error, missing_key_message())}

      event.status == "pending" ->
        {kind, message} = submission_feedback(SubmissionWorker.submit_now(event), event)

        {:noreply,
         socket
         |> reload()
         |> assign(:confirm_action, nil)
         |> put_flash(kind, message)}

      true ->
        {:noreply, put_flash(socket, :error, "Only pending events can be sent individually.")}
    end
  end

  defp do_set_submission_mode(%{"mode" => mode}, socket) do
    organization = socket.assigns.organization

    case Organizations.update_epcis_submission_mode(organization, mode) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> assign(:organization, updated)
         |> put_flash(
           :info,
           if(mode == "automatic",
             do: "Events will now be sent to TNT automatically as they're queued.",
             else: "Events will now wait here until you send them manually."
           )
         )}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Couldn't update the submission mode.")}
    end
  end

  defp do_send_now(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    pending = socket.assigns.status_counts["pending"]

    cond do
      socket.assigns.tnt_keys_missing? ->
        {:noreply, put_flash(socket, :error, missing_key_message())}

      pending > 0 ->
        SubmissionWorker.enqueue_now(organization_id)

        {:noreply,
         socket
         |> reload()
         |> assign(:confirm_action, nil)
         |> put_flash(
           :info,
           "Sending #{number(pending)} pending event#{if pending == 1, do: "", else: "s"} to TNT now."
         )}

      true ->
        {:noreply, put_flash(socket, :error, "There are no pending events to send.")}
    end
  end

  defp missing_key_message,
    do: "Add your PPB TNT API key before sending EPCIS events."

  defp submission_feedback({status, _updated}, event)
       when status in [:accepted, :duplicate],
       do: {:info, "Event #{short_id(event.event_id)} sent to TNT."}

  defp submission_feedback({:rejected, _updated}, event),
    do: {:error, "PPB rejected event #{short_id(event.event_id)}."}

  defp submission_feedback({:retry, _updated}, event),
    do:
      {:error,
       "Couldn't reach PPB for event #{short_id(event.event_id)} — it will retry automatically."}

  defp submission_feedback(
         {:blocked, {:dependencies_not_satisfied, dependencies}, _updated},
         _event
       ),
       do: {:error, dependency_message(dependencies)}

  defp submission_feedback({:paused, reason, _paused_event}, _event),
    do: {:error, "Reporting is paused. #{pause_message(reason)}"}

  defp pause_message(reason) when is_binary(reason) and reason != "", do: reason

  defp pause_message(_reason), do: "Update the PPB API key to resume sending."

  defp dependency_message(dependencies) do
    details =
      Enum.map_join(dependencies, "; ", fn dependency ->
        event_reference =
          if dependency.event_id,
            do: " #{short_id(dependency.event_id)}",
            else: " event not created"

        status = dependency.status |> String.replace("_", " ") |> String.capitalize()

        "#{String.capitalize(dependency.event_type)}#{event_reference} for #{dependency.source_label} #{dependency.source_identifier} (#{status})"
      end)

    "Cannot send yet. Waiting for: #{details}."
  end

  defp key_last4(organization, "distributor"), do: organization.epcis_distributor_api_key_last4
  defp key_last4(organization, "facility"), do: organization.epcis_facility_api_key_last4
  defp key_last4(organization, "manufacturer"), do: organization.epcis_manufacturer_api_key_last4

  defp missing_key_tiers(organization, portal) do
    organization
    |> relevant_tiers(portal)
    |> Enum.filter(&(key_last4(organization, &1) in [nil, ""]))
  end

  defp tnt_keys_missing?(organization, portal), do: missing_key_tiers(organization, portal) != []

  defp api_keys_path(%{assigns: %{epcis_portal: :organization}}),
    do: ~p"/org/settings?tab=integrations&section=tnt"

  defp api_keys_path(_socket), do: ~p"/distributor/settings?tab=integrations&section=tnt"

  defp reload(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    organization = Organizations.get_organization!(organization_id)

    site_names = site_names_by_gln(organization_id)

    scoped =
      organization_id
      |> Outbox.list_events(limit: 1000)
      |> Enum.reject(&(&1.status == "blocked"))
      |> filter_tier(socket.assigns.epcis_portal)
      |> filter_site(scope_gln(socket))

    {visible_events, visible_batches, pagination} =
      if socket.assigns.epcis_portal == :distributor,
        do: paginate_batches(organization_id, scoped, socket.assigns),
        else: paginate_events(scoped, socket.assigns)

    socket
    |> assign(:page, pagination.current)
    |> assign(:pagination, pagination)
    |> assign(:organization, organization)
    |> assign(:tnt_keys_missing?, tnt_keys_missing?(organization, socket.assigns.epcis_portal))
    |> assign(:missing_tiers, missing_key_tiers(organization, socket.assigns.epcis_portal))
    |> assign(:api_keys_path, api_keys_path(socket))
    |> assign(:submission_enabled?, Client.enabled?())
    |> assign(:queue_halted?, queue_halted?(organization_id))
    |> assign(:paused_tiers, paused_tiers(organization, socket.assigns.epcis_portal))
    |> assign(:status_counts, status_counts(scoped))
    |> assign(:site_names, site_names)
    |> assign(:site_options, site_options(socket.assigns.epcis_portal, site_names))
    |> stream(:events, visible_events, reset: true)
    |> stream(:batches, visible_batches, reset: true)
  end

  defp paginate_events(scoped, assigns) do
    events =
      scoped
      |> filter_events(assigns.selected_status)
      |> filter_by_search(assigns.search_query)

    {page_items, pagination} = paginate(events, assigns.page)
    {page_items, [], pagination}
  end

  defp paginate_batches(organization_id, scoped, assigns) do
    events = Enum.sort_by(scoped, &{DateTime.to_unix(&1.occurred_at), &1.id})
    {keys_by_event, batch_info} = EventBatches.resolve(organization_id, events)
    query = assigns.search_query |> String.trim() |> String.downcase()

    groups =
      events
      |> Enum.flat_map(fn event ->
        Enum.map(Map.get(keys_by_event, event.id, []), &{&1, event})
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {{gtin, batch_no} = key, all_events} ->
        shown =
          all_events
          |> filter_events(assigns.selected_status)
          |> filter_group_search(query, batch_no)

        %{
          id: "b#{:erlang.phash2(key)}",
          batch_no: batch_no,
          gtin: gtin,
          product_name: get_in(batch_info, [key, :product_name]),
          events: shown,
          also_in: also_in(shown, key, keys_by_event),
          pending_count: Enum.count(all_events, &(&1.status == "pending")),
          latest: all_events |> List.last() |> Map.get(:occurred_at)
        }
      end)
      |> Enum.reject(&(&1.events == []))
      |> Enum.sort_by(&{&1.latest, &1.batch_no}, fn {a, an}, {b, bn} ->
        case DateTime.compare(a, b) do
          :gt -> true
          :lt -> false
          :eq -> an <= bn
        end
      end)

    unbatched =
      events
      |> Enum.reject(&Map.has_key?(keys_by_event, &1.id))
      |> filter_events(assigns.selected_status)
      |> filter_by_search(assigns.search_query)
      |> Enum.reverse()

    unbatched_group =
      if unbatched != [] do
        %{
          id: "unbatched",
          batch_no: nil,
          gtin: nil,
          product_name: "Events that could not be traced to a batch",
          events: unbatched,
          also_in: %{},
          pending_count: Enum.count(unbatched, &(&1.status == "pending"))
        }
      end

    {page_groups, pagination} = paginate(groups, assigns.page)

    visible =
      if pagination.current == 1 and unbatched_group,
        do: [unbatched_group | page_groups],
        else: page_groups

    {[], visible, pagination}
  end

  defp filter_group_search(events, "", _batch_no), do: events

  defp filter_group_search(events, query, batch_no) do
    if String.contains?(String.downcase(batch_no), query),
      do: events,
      else: filter_by_search(events, query)
  end

  defp also_in(events, key, keys_by_event) do
    Map.new(events, fn event ->
      others =
        keys_by_event
        |> Map.get(event.id, [])
        |> Enum.reject(&(&1 == key))
        |> Enum.map(&elem(&1, 1))
        |> Enum.uniq()
        |> Enum.sort()

      {event.id, others}
    end)
  end

  defp paginate(items, page) do
    total = length(items)
    total_pages = max(ceil(total / @page_size), 1)
    page = min(max(page, 1), total_pages)

    {Enum.slice(items, (page - 1) * @page_size, @page_size),
     %{
       from: if(total == 0, do: 0, else: (page - 1) * @page_size + 1),
       to: min(page * @page_size, total),
       total: total,
       current: page,
       pages: total_pages
     }}
  end

  defp parse_page(page) when is_binary(page) do
    case Integer.parse(page) do
      {number, ""} when number > 0 -> number
      _ -> 1
    end
  end

  defp parse_page(page) when is_integer(page) and page > 0, do: page
  defp parse_page(_page), do: 1

  defp queue_halted?(organization_id) do
    Enum.any?(["distributor", "facility"], &Outbox.halted?(organization_id, &1))
  end

  defp paused_tiers(organization, portal),
    do:
      organization
      |> relevant_tiers(portal)
      |> Enum.filter(&Organizations.epcis_tier_paused?(organization, &1))

  defp site_names_by_gln(organization_id) do
    organization_id
    |> Sites.list_sites()
    |> Map.new(&{&1.gln, &1.name})
  end

  defp filter_by_search(events, query) when is_binary(query) do
    query = query |> String.trim() |> String.downcase()

    if query == "" do
      events
    else
      Enum.filter(events, fn event ->
        String.contains?(String.downcase(event.event_type), query) or
          String.contains?(String.downcase(event.event_id), query) or
          String.contains?(String.downcase(short_id(event.event_id)), query)
      end)
    end
  end

  defp filter_tier(events, :distributor),
    do: Enum.filter(events, &(&1.participant_tier == "distributor"))

  defp filter_tier(events, _portal), do: events

  defp filter_site(events, nil), do: events
  defp filter_site(events, gln), do: Enum.filter(events, &(EpcisReporting.event_gln(&1) == gln))

  defp scope_gln(%{assigns: %{epcis_portal: :organization, site_filter: ""}}), do: nil
  defp scope_gln(%{assigns: %{epcis_portal: :organization, site_filter: gln}}), do: gln

  defp scope_gln(%{assigns: %{current_scope: scope}}) do
    with site_id when not is_nil(site_id) <- scope.current_site_id,
         %{gln: gln} <- Sites.get_site!(scope.organization_id, site_id) do
      gln
    else
      _ -> nil
    end
  end

  defp site_options(:organization, site_names) do
    sites = site_names |> Enum.sort_by(fn {_gln, name} -> name end)
    [{"", "All sites"} | sites]
  end

  defp site_options(_portal, _site_names), do: []

  defp status_counts(events) do
    counts = Enum.frequencies_by(events, & &1.status)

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

  defp filter_events(events, group),
    do: Enum.filter(events, &EpcisReporting.in_status_group?(&1.status, group))

  defp short_id(event_id), do: String.slice(event_id, -8, 8)

  def render(%{epcis_portal: :organization} = assigns) do
    ~H"""
    <Layouts.org_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={@epcis_path}
    >
      <.epcis_body
        empty_copy="Receive a delivery or approve a shipment and its events will appear here."
        organization={@organization}
        status_counts={@status_counts}
        selected_status={@selected_status}
        search_query={@search_query}
        submission_enabled?={@submission_enabled?}
        queue_halted?={@queue_halted?}
        paused_tiers={@paused_tiers}
        tnt_keys_missing?={@tnt_keys_missing?}
        missing_tiers={@missing_tiers}
        site_options={@site_options}
        site_filter={@site_filter}
        api_keys_path={@api_keys_path}
        streams={@streams}
        pagination={@pagination}
        site_names={@site_names}
        show_location?={@site_filter == ""}
        inspecting_event={@inspecting_event}
        inspection_tab={@inspection_tab}
        confirm_action={@confirm_action}
      />
    </Layouts.org_shell>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      table_search
      flash={@flash}
      current_scope={@current_scope}
      current_path={@epcis_path}
    >
      <.epcis_body
        empty_copy="Receive a delivery or approve a shipment and its events will appear here."
        organization={@organization}
        status_counts={@status_counts}
        selected_status={@selected_status}
        search_query={@search_query}
        submission_enabled?={@submission_enabled?}
        queue_halted?={@queue_halted?}
        paused_tiers={@paused_tiers}
        tnt_keys_missing?={@tnt_keys_missing?}
        missing_tiers={@missing_tiers}
        site_options={@site_options}
        site_filter={@site_filter}
        api_keys_path={@api_keys_path}
        streams={@streams}
        pagination={@pagination}
        site_names={@site_names}
        inspecting_event={@inspecting_event}
        inspection_tab={@inspection_tab}
        batches={@streams.batches}
        confirm_action={@confirm_action}
      />
    </Layouts.distributor_shell>
    """
  end

  defp relevant_tiers(organization, :distributor),
    do: Enum.filter(relevant_tiers(organization, :organization), &(&1 == "distributor"))

  defp relevant_tiers(organization, _portal) do
    models = organization.operating_models || []

    [
      :distributor in models && "distributor",
      :manufacturer in models && "manufacturer",
      Enum.any?(models, &(&1 in [:pharmacy, :laboratory])) && "facility"
    ]
    |> Enum.filter(& &1)
  end
end
