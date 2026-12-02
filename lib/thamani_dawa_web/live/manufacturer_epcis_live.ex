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
    epcis_portal =
      if Scope.admin?(socket.assigns.current_scope), do: :organization, else: :manufacturer

    epcis_path =
      if epcis_portal == :organization, do: ~p"/org/epcis", else: ~p"/manufacturer/epcis"

    {:ok,
     socket
     |> assign(:epcis_portal, epcis_portal)
     |> assign(:epcis_path, epcis_path)
     |> assign(:page_title, "TNT reporting")
     |> assign(:inspecting_event, nil)
     |> assign(:inspection_tab, :request)
     |> assign(:search_query, "")
     |> assign(:selected_status, "all")
     |> assign(:page, 1)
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

  def handle_event("page", %{"to" => page}, socket) do
    {:noreply, socket |> assign(:page, parse_page(page)) |> reload()}
  end

  def handle_event("inspect_payload", %{"id" => id} = params, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    event = Outbox.get_event!(organization_id, id)

    tab =
      cond do
        params["tab"] == "diagnostics" -> :diagnostics
        event.status in ["rejected", "dead"] -> :response
        true -> :request
      end

    {:noreply, socket |> assign(:inspecting_event, event) |> assign(:inspection_tab, tab)}
  end

  def handle_event("close_inspect", _params, socket) do
    {:noreply, assign(socket, :inspecting_event, nil)}
  end

  def handle_event("select_inspection_tab", %{"tab" => tab}, socket)
      when tab in ["request", "response", "diagnostics"] do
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
        SubmissionWorker.enqueue_now_for_batch(organization.id, String.to_integer(id))

        {:noreply,
         socket
         |> reload()
         |> assign(:confirm_action, nil)
         |> put_flash(
           :info,
           "Sending #{count} pending event#{if count == 1, do: "", else: "s"} for this batch to PPB now."
         )}

      _other ->
        {:noreply, put_flash(socket, :error, "This batch has no pending events to send.")}
    end
  end

  defp missing_key_message, do: "Add your PPB TNT API key before sending EPCIS events."

  defp tnt_keys_missing?(organization),
    do: not Organizations.epcis_api_key_configured?(organization, "manufacturer")

  defp api_keys_path(%{assigns: %{epcis_portal: :organization}}),
    do: ~p"/org/settings?tab=integrations&section=tnt"

  defp api_keys_path(_socket), do: ~p"/manufacturer/settings?tab=integrations&section=tnt"

  defp reload(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    organization = Organizations.get_organization!(organization_id)

    events =
      organization_id
      |> Outbox.list_events(limit: 200, tier: "manufacturer")

    events_by_batch = Enum.group_by(events, & &1.manufacturer_batch_id)

    batch_ids =
      events
      |> Enum.map(& &1.manufacturer_batch_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    batches =
      organization_id
      |> Manufacturing.list_batches_for_epcis(batch_ids)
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
          pending_count: Enum.count(all_events, &(&1.status == "pending"))
        }
      end)
      |> Enum.reject(&(&1.events == []))

    total_batches = length(batches)
    total_pages = max(ceil(total_batches / @page_size), 1)
    page = min(max(socket.assigns.page, 1), total_pages)
    visible_batches = Enum.slice(batches, (page - 1) * @page_size, @page_size)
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
    |> assign(:status_counts, status_counts(organization_id))
    |> assign(:site_names, site_names_by_gln(organization_id))
    |> stream(:batches, visible_batches, reset: true)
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

  defp status_counts(organization_id) do
    counts = Outbox.count_by_status(organization_id, tier: "manufacturer")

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
    <Layouts.org_shell flash={@flash} current_scope={@current_scope} current_path={@epcis_path}>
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
        inspecting_event={@inspecting_event}
        inspection_tab={@inspection_tab}
        confirm_action={@confirm_action}
        search_query={@search_query}
        pagination={@pagination}
      />
    </Layouts.org_shell>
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
