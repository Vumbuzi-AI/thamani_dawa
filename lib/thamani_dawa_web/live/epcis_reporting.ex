defmodule ThamaniDawaWeb.EpcisReporting do
  @moduledoc false
  use ThamaniDawaWeb, :html

  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Epcis.Urn

  attr :search_query, :string, required: true

  def manufacturer_batch_search(assigns) do
    ~H"""
    <.td_table_search
      id="epcis-batch-search"
      form_id="epcis-batch-search-form"
      value={@search_query}
      placeholder="Search by batch number"
      debounce="300"
      class="is-full"
    />
    """
  end

  attr :empty_copy, :string, required: true
  attr :organization, :map, required: true
  attr :status_counts, :map, required: true
  attr :selected_status, :string, required: true
  attr :search_query, :string, required: true
  attr :submission_enabled?, :boolean, required: true
  attr :queue_halted?, :boolean, required: true
  attr :paused_tiers, :list, default: []
  attr :tnt_keys_missing?, :boolean, required: true
  attr :missing_tiers, :list, default: []
  attr :site_options, :list, default: []
  attr :site_filter, :string, default: ""
  attr :api_keys_path, :string, required: true
  attr :streams, :map, required: true
  attr :pagination, :map, required: true
  attr :site_names, :map, required: true
  attr :show_location?, :boolean, default: false
  attr :inspecting_event, :any, default: nil
  attr :inspection_tab, :atom, default: :overview
  attr :confirm_action, :any, default: nil
  attr :batches, :any, default: nil

  def epcis_body(assigns) do
    assigns = assign(assigns, :pending_count, assigns.status_counts["pending"] || 0)

    ~H"""
    <section class="td-recipe">
      <.td_page_header
        title="TNT reporting"
        subtitle="Report supply-chain events to the PPB National Track and Trace Hub."
      />
      <div class="td-pad is-account">
        <div
          :if={!@submission_enabled?}
          id="epcis-submission-disabled"
          class="td-bnr is-info"
        >
          <.td_icon name="info" />
          <p>
            PPB submission is not active yet. Events are safely recorded here, but will not be sent until your system administrator enables the Hub connection.
          </p>
        </div>

        <div
          :if={@queue_halted?}
          id="epcis-queue-halted"
          role="alert"
          class="td-bnr is-danger"
        >
          <.td_icon name="warning" />
          <p>
            <b>Some events are on hold.</b>
            A rejected or dead event is holding back later events for the same goods. Events for other goods keep sending. PPB did not store a rejected event, so resending the unchanged payload will fail again. Select “All events”, check why it failed, then discard it or fix the source data and re-report.
          </p>
        </div>

        <div
          :if={@paused_tiers != []}
          id="epcis-tier-paused"
          role="alert"
          class="td-bnr is-warning"
        >
          <.td_icon name="warning-circle" />
          <p>
            <b>Reporting is paused.</b>
            Check the PPB API key for {paused_tiers_label(@paused_tiers)}. Events stay pending and no retries are used until sending resumes.
            <.link navigate={@api_keys_path} class="td-table-link">Open integrations</.link>
          </p>
        </div>

        <p :if={@tnt_keys_missing?} id="epcis-api-keys-link" class="td-hint">
          <.td_icon name="key" /> Add your {missing_keys_label(@missing_tiers)} on
          <.link navigate={@api_keys_path} class="td-hint-link">Integrations</.link>
          before you send events.
        </p>

        <section id="epcis-reporting-controls" class="td-card">
          <.td_card_header
            title="How events are sent"
            subtitle={
              if @organization.epcis_submission_mode == :automatic,
                do: "Events go to TNT as soon as they are queued.",
                else: "Events wait here until you send them."
            }
          />
          <div class="td-tnt-controls">
            <.td_segmented>
              <.td_segment
                id="epcis-mode-automatic"
                label="Automatic"
                active={@organization.epcis_submission_mode == :automatic}
                aria-pressed={to_string(@organization.epcis_submission_mode == :automatic)}
                phx-click="set_submission_mode"
                phx-value-mode="automatic"
              />
              <.td_segment
                id="epcis-mode-manual"
                label="Manual"
                active={@organization.epcis_submission_mode == :manual}
                aria-pressed={to_string(@organization.epcis_submission_mode == :manual)}
                phx-click="set_submission_mode"
                phx-value-mode="manual"
              />
            </.td_segmented>

            <p class="td-tnt-waiting">
              <b>{number(@pending_count)}</b> {if @pending_count == 1,
                do: "event waiting",
                else: "events waiting"}
            </p>

            <.td_button
              id="epcis-send-now"
              variant="primary"
              label="Send pending now"
              glyph="paper-plane-tilt"
              phx-click="prompt_send_now"
              disabled={
                @organization.epcis_submission_mode != :manual or @pending_count == 0 or
                  @tnt_keys_missing?
              }
            />
          </div>
        </section>

        <section class="td-card">
          <.td_card_header
            title="Events"
            subtitle="What has been queued or sent for this organization."
          >
            <:actions>
              <.td_filter_menu
                :if={@site_options != []}
                id="epcis-site"
                field="site"
                label="Site"
                value={@site_filter}
                options={@site_options}
                event="set_site"
                searchable
              />
              <.td_button
                id="refresh-epcis-events"
                variant="secondary"
                label="Refresh"
                glyph="arrows-clockwise"
                phx-click="refresh"
              />
            </:actions>
          </.td_card_header>

          <div :if={@batches} class="td-toolbar">
            <.td_table_search
              id="epcis-batch-search"
              form_id="epcis-batch-search-form"
              value={@search_query}
              placeholder="Search by batch number or event"
              debounce="300"
              class="is-full"
            />
          </div>

          <.status_group_tabs status_counts={@status_counts} selected_status={@selected_status} />

          <div :if={@batches} class="td-card-body" id="epcis-batches" phx-update="stream">
            <div id="epcis-batches-empty" class="hidden only:block">
              <.td_empty title="No batch events yet" hint={@empty_copy} />
            </div>

            <.batch_event_group
              :for={{id, group} <- @batches}
              id={id}
              group={group}
              site_names={@site_names}
              show_location?={@show_location?}
              paused?={false}
              keys_missing?={@tnt_keys_missing?}
              readonly?={false}
              show_send?={false}
            />
          </div>

          <div :if={!@batches}>
            <table class="td-rows">
              <thead>
                <tr>
                  <th>Event</th>

                  <th>Time (EAT)</th>

                  <th>Event ID</th>

                  <th>Status</th>

                  <th :if={@show_location?}>Location</th>

                  <th></th>
                </tr>
              </thead>

              <tbody id="epcis-events" phx-update="stream">
                <tr id="epcis-events-empty" class="hidden only:table-row">
                  <td colspan={if(@show_location?, do: 6, else: 5)}>
                    <div class="td-empty">
                      <p class="td-empty-title">No events yet</p>

                      <p class="td-note">{@empty_copy}</p>
                    </div>
                  </td>
                </tr>

                <.event_row
                  :for={{id, event} <- @streams.events}
                  id={id}
                  event={event}
                  site_names={@site_names}
                  show_location?={@show_location?}
                />
              </tbody>
            </table>
          </div>

          <.td_pagination
            id={if(@batches, do: "epcis-batches-pagination", else: "epcis-events-pagination")}
            from={@pagination.from}
            to={@pagination.to}
            total={@pagination.total}
            current={@pagination.current}
            pages={@pagination.pages}
            noun={if(@batches, do: "batches", else: "events")}
            event="page"
          />
        </section>

        <.details_modal
          :if={@inspecting_event}
          event={@inspecting_event}
          tab={@inspection_tab}
          site_names={@site_names}
        />
        <.confirm_modal :if={@confirm_action} action={@confirm_action} pending_count={@pending_count} />
      </div>
    </section>
    """
  end

  attr :empty_copy, :string, required: true
  attr :status_counts, :map, required: true
  attr :submission_enabled?, :boolean, required: true
  attr :paused_tiers, :list, default: []
  attr :paused?, :boolean, default: false
  attr :selected_status, :string, default: "all"
  attr :automatic?, :boolean, default: false
  attr :tnt_keys_missing?, :boolean, required: true
  attr :missing_tiers, :list, default: []
  attr :api_keys_path, :string, required: true
  attr :batches, :map, required: true
  attr :site_names, :map, required: true
  attr :show_location?, :boolean, default: false
  attr :site_options, :list, default: []
  attr :site_filter, :string, default: ""
  attr :inspecting_event, :any, default: nil
  attr :inspection_tab, :atom, default: :overview
  attr :confirm_action, :any, default: nil
  attr :search_query, :string, required: true
  attr :pagination, :map, required: true

  def manufacturer_epcis_body(assigns) do
    assigns = assign(assigns, :pending_count, assigns.status_counts["pending"] || 0)

    ~H"""
    <section class="td-recipe">
      <.td_page_header
        title="TNT reporting"
        subtitle="Batch-by-batch event logs for the PPB National Track and Trace Hub."
      />
      <div class="td-pad is-account">
        <div
          :if={!@submission_enabled?}
          id="epcis-submission-disabled"
          class="td-bnr is-info"
        >
          <.td_icon name="info" />
          <p>
            PPB submission is not active yet. Events are safely recorded here, but will not be sent until your system administrator enables the Hub connection.
          </p>
        </div>

        <div
          :if={@paused_tiers != []}
          id="epcis-tier-paused"
          role="alert"
          class="td-bnr is-warning"
        >
          <.td_icon name="warning-circle" />
          <p>
            <b>Reporting is paused.</b>
            Check the PPB API key for {paused_tiers_label(@paused_tiers)}. Events stay pending and no retries are used until sending resumes.
            <.link navigate={@api_keys_path} class="td-table-link">Open integrations</.link>
          </p>
        </div>

        <p :if={@tnt_keys_missing?} id="epcis-api-keys-link" class="td-hint">
          <.td_icon name="key" /> Add your {missing_keys_label(@missing_tiers)} on
          <.link navigate={@api_keys_path} class="td-hint-link">Integrations</.link>
          before you send events.
        </p>

        <p id="epcis-auto-send-note" class="td-hint">
          <.td_icon name="info" />
          <%= if @automatic? do %>
            Events are sent as each step happens.
            Use <b>Retry pending</b> on a batch if any of its events are still waiting.
          <% else %>
            Events are sent when their batch is completed.
            Use <b>Send batch</b> to retry a batch's pending events.
          <% end %>
        </p>

        <section class="td-card">
          <.td_card_header
            title="Batches"
            subtitle="Events for each batch, in the order they were recorded."
          >
            <:actions>
              <.td_filter_menu
                :if={@site_options != []}
                id="epcis-site"
                field="site"
                label="Site"
                value={@site_filter}
                options={@site_options}
                event="set_site"
                searchable
              />
              <.td_button
                id="refresh-epcis-events"
                variant="secondary"
                label="Refresh"
                glyph="arrows-clockwise"
                phx-click="refresh"
              />
            </:actions>
          </.td_card_header>

          <div class="td-toolbar">
            <.manufacturer_batch_search search_query={@search_query} />
          </div>

          <.status_group_tabs status_counts={@status_counts} selected_status={@selected_status} />

          <div class="td-card-body" id="epcis-batches" phx-update="stream">
            <div id="epcis-batches-empty" class="hidden only:block">
              <.td_empty title="No batch events yet" hint={@empty_copy} />
            </div>

            <.batch_event_group
              :for={{id, group} <- @batches}
              id={id}
              group={group}
              site_names={@site_names}
              show_location?={@show_location?}
              paused?={@paused?}
              keys_missing?={@tnt_keys_missing?}
              automatic?={@automatic?}
            />
          </div>

          <.td_pagination
            id="epcis-batches-pagination"
            from={@pagination.from}
            to={@pagination.to}
            total={@pagination.total}
            current={@pagination.current}
            pages={@pagination.pages}
            noun="batches"
            event="page"
          />
        </section>

        <.details_modal
          :if={@inspecting_event}
          event={@inspecting_event}
          tab={@inspection_tab}
          site_names={@site_names}
          readonly?={true}
        />
        <.confirm_modal :if={@confirm_action} action={@confirm_action} pending_count={@pending_count} />
      </div>
    </section>
    """
  end

  @status_groups [
    {"all", "All"},
    {"pending", "Pending"},
    {"attention", "Needs attention"},
    {"sent", "Sent"}
  ]

  @doc "Statuses each TnT tab shows."
  def status_group_statuses("pending"), do: ["pending"]
  def status_group_statuses("attention"), do: ["blocked", "rejected", "dead"]
  def status_group_statuses("sent"), do: ["accepted", "warning"]

  @doc "Whether an event status belongs to a TnT tab."
  def in_status_group?(_status, "all"), do: true
  def in_status_group?(status, group), do: status in status_group_statuses(group)

  @doc "Whether a value names a TnT tab."
  def status_group?(group), do: group in Enum.map(@status_groups, &elem(&1, 0))

  attr :status_counts, :map, required: true
  attr :selected_status, :string, required: true

  defp status_group_tabs(assigns) do
    assigns = assign(assigns, :groups, @status_groups)

    ~H"""
    <nav id="epcis-status-tabs" class="td-tabs" aria-label="Event status">
      <.td_tab
        :for={{group, label} <- @groups}
        id={"epcis-status-tab-#{group}"}
        label={label}
        count={group_count(@status_counts, group)}
        active={@selected_status == group}
        phx-click="filter_status"
        phx-value-status={group}
      />
    </nav>
    """
  end

  defp group_count(counts, "all"), do: counts |> Map.values() |> Enum.sum()

  defp group_count(counts, group),
    do: group |> status_group_statuses() |> Enum.map(&Map.get(counts, &1, 0)) |> Enum.sum()

  defp send_label(true, _group), do: "Retry pending"
  defp send_label(false, %{batch_no: nil}), do: "Send events"
  defp send_label(false, _group), do: "Send batch"

  defp group_title(%{batch_no: nil}), do: "Unassigned events"
  defp group_title(%{batch_no: batch_no}), do: "Batch #{batch_no}"

  attr :id, :string, required: true
  attr :group, :map, required: true
  attr :site_names, :map, required: true
  attr :show_location?, :boolean, default: false
  attr :paused?, :boolean, required: true
  attr :keys_missing?, :boolean, required: true
  attr :automatic?, :boolean, default: false
  attr :readonly?, :boolean, default: true
  attr :show_send?, :boolean, default: true

  defp batch_event_group(%{group: group} = assigns) do
    assigns =
      assign(assigns,
        details_id: "epcis-batch-details-#{group.id}",
        toggle_id: "toggle-epcis-batch-#{group.id}"
      )

    ~H"""
    <div id={@id} class="td-card">
      <div class="td-key-row td-tnt-batch-row">
        <div class="td-tnt-batch-heading">
          <button
            id={@toggle_id}
            type="button"
            class="td-tnt-toggle"
            aria-expanded="false"
            aria-controls={@details_id}
            phx-click={
              JS.toggle_class("is-open", to: "##{@details_id}")
              |> JS.toggle_class("is-open", to: "##{@toggle_id}")
              |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "##{@toggle_id}")
            }
          >
            <.td_icon name="caret-right" class="td-tnt-toggle-icon" />
            <span class="sr-only">Toggle events for {group_title(@group)}</span>
          </button>

          <div class="td-key-row-meta">
            <b id={"epcis-batch-title-#{@group.id}"}>{group_title(@group)}</b>
            <span>{@group.product_name}</span>
          </div>
        </div>

        <dl class="td-tnt-batch-facts">
          <div :if={@group.gtin}>
            <dt class="td-k">GTIN</dt>

            <dd class="td-mono">{@group.gtin}</dd>
          </div>

          <div>
            <dt class="td-k">Events</dt>

            <dd>{number(length(@group.events))}</dd>
          </div>

          <div>
            <dt class="td-k">Pending</dt>

            <dd>{number(@group.pending_count)}</dd>
          </div>
        </dl>

        <div class="td-key-row-actions">
          <.td_button
            :if={@show_send? and (!@automatic? or @group.pending_count > 0)}
            id={"send-epcis-batch-#{@group.id}"}
            variant="primary"
            glyph="paper-plane-tilt"
            label={send_label(@automatic?, @group)}
            phx-click="prompt_send_batch"
            phx-value-id={@group.id}
            disabled={@keys_missing? or @paused? or @group.pending_count == 0}
          />
        </div>
      </div>

      <div id={@details_id} class="td-tnt-batch-details">
        <div class="td-table">
          <table class="td-rows">
            <thead>
              <tr>
                <th>Event</th>

                <th>Time (EAT)</th>

                <th>Event ID</th>

                <th>Status</th>

                <th :if={@show_location?}>Location</th>

                <th></th>
              </tr>
            </thead>

            <tbody>
              <.event_row
                :for={event <- @group.events}
                id={"epcis-batch-#{@group.id}-event-#{event.id}"}
                event={event}
                also_in={Map.get(@group.also_in, event.id, [])}
                site_names={@site_names}
                show_location?={@show_location?}
                readonly?={@readonly?}
              />
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :event, :map, required: true
  attr :site_names, :map, required: true
  attr :show_location?, :boolean, default: false
  attr :readonly?, :boolean, default: false
  attr :also_in, :list, default: []

  defp event_row(assigns) do
    {label, tone} = display_status(assigns.event.status)
    assigns = assign(assigns, display_label: label, display_tone: tone)

    ~H"""
    <tr id={@id}>
      <td>
        <b>{business_step_label(@event)}</b> <span class="td-sub">{event_type_label(@event)}</span>
        <span :if={@also_in != []} id={"#{@id}-also-in"} class="td-sub">
          Also in {Enum.join(@also_in, ", ")}
        </span>
      </td>

      <td>{format_eat(@event.occurred_at)}</td>

      <td><span class="td-mono">{short_id(@event.event_id)}</span></td>

      <td>
        <span class={["td-badge", "is-#{@display_tone}"]}>{@display_label}</span>
      </td>

      <td :if={@show_location?}>{event_site_name(@event, @site_names) || "—"}</td>

      <td>
        <div class="td-tnt-actions">
          <.td_button
            id={"inspect-epcis-event-#{@event.id}"}
            variant="secondary"
            label="View details"
            phx-click="inspect_payload"
            phx-value-id={@event.id}
          />
          <.td_button
            :if={!@readonly? and @event.status == "pending"}
            id={"send-epcis-event-#{@event.id}"}
            variant="primary"
            label="Send"
            phx-click="prompt_send_event"
            phx-value-id={@event.id}
          />
          <.td_button
            :if={!@readonly? and @event.status == "rejected"}
            id={"discard-epcis-event-#{@event.id}"}
            variant="danger"
            label="Discard"
            tip="PPB did not store this event. Remove it so later events can send."
            phx-click="prompt_discard"
            phx-value-id={@event.id}
          />
          <.td_button
            :if={!@readonly? and @event.status in ["rejected", "dead"]}
            id={"resubmit-epcis-event-#{@event.id}"}
            variant={if(@event.status == "rejected", do: "secondary", else: "primary")}
            label={if(@event.status == "rejected", do: "Resubmit anyway", else: "Resubmit")}
            tip={
              if(@event.status == "rejected",
                do: "Only works if you fixed the cause outside this app.",
                else: nil
              )
            }
            phx-click="prompt_resubmit"
            phx-value-id={@event.id}
          />
        </div>
      </td>
    </tr>
    """
  end

  attr :event, :map, required: true
  attr :tab, :atom, required: true
  attr :site_names, :map, required: true
  attr :readonly?, :boolean, default: false

  defp details_modal(assigns) do
    event = assigns.event
    issues = issues(event)
    identifiers = identifiers(event)

    assigns =
      assigns
      |> assign(:biz, business_step_label(event))
      |> assign(:type_label, event_type_label(event))
      |> assign(:site, event_site_name(event, assigns.site_names))
      |> assign(:gln, event_gln(event))
      |> assign(:identifiers, identifiers)
      |> assign(:shown_identifiers, Enum.take(identifiers, 5))
      |> assign(:batch, batch_of(event))
      |> assign(:disposition, disposition_of(event))
      |> assign(:issues, issues)
      |> assign(:issue_count, Enum.reduce(issues, 0, &(&2 + max(length(&1.epcs), 1))))
      |> assign(:verdict, verdict(event, issues))
      |> assign(:steps, delivery_steps(event))
      |> assign(:payload_tab?, assigns.tab in [:request, :response])

    ~H"""
    <.td_modal
      id="epcis-payload-modal"
      show
      title={"#{@biz} event"}
      on_cancel={JS.push("close_inspect")}
    >
      <:body>
        <div class="td-tnt-inspect">
          <div class="td-tnt-inspect-id">
            <span>{@type_label}</span>
            <span aria-hidden="true">·</span>
            <span class="td-mono" title={"urn:uuid:#{@event.event_id}"}>{short_id(@event.event_id)}</span>
            <.copy_button value={"urn:uuid:#{@event.event_id}"} label="Copy event ID" />
          </div>

          <section id="epcis-inspect-verdict" class={["td-tnt-verdict", "is-#{@verdict.tone}"]}>
            <div class="td-tnt-verdict-hd">
              <.td_icon name={@verdict.icon} class="size-[18px]" />
              <strong>{@verdict.label}</strong>
              <.td_badge
                :if={@issue_count > 0}
                tone={if @verdict.tone == "danger", do: "danger", else: "warning"}
                label={"#{number(@issue_count)} #{if @verdict.tone == "danger", do: "errors", else: "warnings"}"}
              />
              <span class="td-tnt-verdict-meta">{@verdict.meta}</span>
            </div>
            <p :if={@verdict.hint} class="td-tnt-verdict-hint">{@verdict.hint}</p>
          </section>

          <nav class="td-tabs td-tnt-inspect-tabs" role="tablist">
            <.td_tab
              id="epcis-inspect-tab-overview"
              label="Overview"
              active={@tab == :overview}
              phx-click="select_inspection_tab"
              phx-value-tab="overview"
            />
            <.td_tab
              id="epcis-inspect-tab-issues"
              label={if @verdict.tone == "danger", do: "Errors", else: "Warnings"}
              count={length(@issues)}
              active={@tab == :issues}
              phx-click="select_inspection_tab"
              phx-value-tab="issues"
            />
            <.td_tab
              id="epcis-inspect-tab-delivery"
              label="Delivery"
              active={@tab == :delivery}
              phx-click="select_inspection_tab"
              phx-value-tab="delivery"
            />
            <.td_tab
              id="epcis-inspect-tab-payload"
              label="Payload"
              active={@payload_tab?}
              phx-click="select_inspection_tab"
              phx-value-tab="request"
            />
          </nav>

          <div :if={@tab == :overview} id="epcis-inspect-overview" class="td-tnt-inspect-panel">
            <dl class="td-tnt-kv">
              <dt :if={@identifiers != [] or @batch}>What</dt>
              <dd :if={@identifiers != [] or @batch}>
                <span :if={@identifiers != []} class="td-tnt-muted">
                  {number(length(@identifiers))} {if length(@identifiers) == 1,
                    do: "identifier",
                    else: "identifiers"}{if @batch, do: " · batch #{@batch}"}
                </span>
                <span :if={@identifiers == []} class="td-tnt-muted">Batch {@batch}</span>
                <span :for={id <- @shown_identifiers} class="td-tnt-copyrow">
                  <span class="td-mono">{id}</span>
                  <.copy_button value={id} label="Copy identifier" />
                </span>
                <span :if={length(@identifiers) > 5} class="td-tnt-muted">
                  +{number(length(@identifiers) - 5)} more in the payload
                </span>
              </dd>

              <dt>Where</dt>
              <dd>
                <span :if={@site}>{@site}</span>
                <span :if={@gln} class="td-tnt-copyrow">
                  <span class="td-mono td-tnt-muted">{@gln}</span>
                  <.copy_button value={@gln} label="Copy GLN" />
                </span>
                <span :if={!@site and !@gln} class="td-tnt-muted">No location recorded.</span>
              </dd>

              <dt>When</dt>
              <dd>
                <span>{format_eat(@event.occurred_at)} EAT</span>
                <span :if={@event.inserted_at} class="td-tnt-muted">
                  Recorded {format_eat(@event.inserted_at)} EAT
                </span>
              </dd>

              <dt>Why</dt>
              <dd class="td-tnt-chips">
                <span :if={@event.payload["bizStep"]} class="td-badge td-mono">
                  {@event.payload["bizStep"]}
                </span>
                <span :if={@disposition} class="td-badge td-mono">{@disposition}</span>
                <span :if={@event.payload["action"]} class="td-badge td-mono">
                  {@event.payload["action"]}
                </span>
              </dd>
            </dl>

            <.link
              :if={@event.manufacturer_batch_id && !@readonly?}
              navigate={~p"/manufacturer/batches/#{@event.manufacturer_batch_id}"}
              class="td-tnt-related"
            >
              <span>Batch {@batch || @event.manufacturer_batch_id}</span>
              <span class="td-tnt-muted">Open batch</span>
            </.link>
          </div>

          <div :if={@tab == :issues} id="epcis-inspect-issues" class="td-tnt-inspect-panel">
            <ul :if={@issues != []} class="td-tnt-issues">
              <li :for={issue <- @issues} class="td-tnt-issue">
                <span
                  :if={issue.code}
                  class={["td-tnt-code", @verdict.tone == "danger" && "is-danger"]}
                >
                  {issue.code}
                </span>
                <p>{issue.message}</p>
                <p :if={issue.epcs != [] and issue.all?} class="td-tnt-muted">
                  Applies to all {number(length(issue.epcs))} identifiers in this event.
                </p>
                <span :for={epc <- if(issue.all?, do: [], else: issue.epcs)} class="td-tnt-copyrow">
                  <span class="td-mono">{epc}</span>
                  <.copy_button value={epc} label="Copy identifier" />
                </span>
              </li>
            </ul>
            <p :if={@issues == []} class="td-tnt-empty">
              {if @event.http_status,
                do: "The Hub returned no warnings or errors.",
                else: "Not sent yet, so there is no Hub feedback."}
            </p>
          </div>

          <div :if={@tab == :delivery} id="epcis-inspect-delivery" class="td-tnt-inspect-panel">
            <ol class="td-tnt-timeline">
              <li :for={step <- @steps} class={step.tone && "is-#{step.tone}"}>
                <span>
                  {step.label}
                  <small :if={step.note}>{step.note}</small>
                </span>
                <span :if={step.at} class="td-mono td-tnt-muted">{format_eat(step.at)}</span>
              </li>
            </ol>
          </div>

          <div :if={@payload_tab?} id="epcis-inspect-payload" class="td-tnt-inspect-panel">
            <.td_segmented>
              <button
                type="button"
                id="epcis-inspect-request"
                class={["td-segment", @tab == :request && "is-active"]}
                phx-click="select_inspection_tab"
                phx-value-tab="request"
              >
                Sent to the Hub
              </button>
              <button
                type="button"
                id="epcis-inspect-response"
                class={["td-segment", @tab == :response && "is-active"]}
                phx-click="select_inspection_tab"
                phx-value-tab="response"
              >
                Hub response
              </button>
            </.td_segmented>

            <.json_block :if={@tab == :request} id="epcis-request-json" data={@event.payload} />
            <.json_block
              :if={@tab == :response and @event.response}
              id="epcis-response-json"
              data={@event.response}
            />
            <p :if={@tab == :response and is_nil(@event.response)} class="td-tnt-empty">
              No response has been received yet.
            </p>
          </div>
        </div>
      </:body>

      <:footer>
        <.td_button type="button" variant="secondary" label="Close" phx-click="close_inspect" />
        <.td_button
          :if={!@readonly? and @event.status == "pending"}
          id={"details-send-epcis-event-#{@event.id}"}
          variant="primary"
          label="Send"
          phx-click="prompt_send_event"
          phx-value-id={@event.id}
        />
      </:footer>
    </.td_modal>
    """
  end

  attr :value, :string, required: true
  attr :label, :string, required: true

  defp copy_button(assigns) do
    ~H"""
    <button
      type="button"
      class="td-tnt-copy"
      aria-label={@label}
      title={@label}
      data-copy={@value}
      phx-click={JS.dispatch("td:copy")}
    >
      <.td_icon name="copy" class="size-[13px]" />
    </button>
    """
  end

  attr :id, :string, required: true
  attr :data, :any, required: true

  defp json_block(assigns) do
    assigns = assign(assigns, :json, Jason.encode!(assigns.data, pretty: true))

    ~H"""
    <div class="td-tnt-code-panel">
      <button
        type="button"
        class="td-btn td-tnt-code-copy"
        data-copy={@json}
        phx-click={JS.dispatch("td:copy")}
      >
        Copy JSON
      </button>
      <pre id={@id} class="td-json"><code>{@json}</code></pre>
    </div>
    """
  end

  @urn_pattern ~r/urn:epc:id:[a-z]+:[^\s;,)"]+/

  defp issues(%OutboxEvent{status: status, response: response} = event)
       when status in ["warning", "rejected", "dead"] and is_map(response) do
    entries =
      List.wrap(response["errors"]) ++
        if(status == "warning", do: List.wrap(response["warnings"]), else: [])

    case entries do
      [] ->
        case event_detail(event) do
          nil -> []
          text -> [%{code: nil, message: text, epcs: [], all?: false}]
        end

      entries ->
        all = MapSet.new(identifiers(event))

        entries
        |> Enum.map(&issue_entry/1)
        |> Enum.group_by(& &1.code)
        |> Enum.map(fn {code, group} ->
          epcs = group |> Enum.flat_map(& &1.epcs) |> Enum.uniq()

          %{
            code: code,
            message: hd(group).message,
            epcs: epcs,
            all?: epcs != [] and MapSet.equal?(MapSet.new(epcs), all)
          }
        end)
    end
  end

  defp issues(_event), do: []

  defp issue_entry(entry) do
    text = warning_text_message(entry)
    epcs = @urn_pattern |> Regex.scan(text) |> List.flatten()

    message =
      @urn_pattern
      |> Regex.replace(text, "")
      |> String.replace(~r/\s+/, " ")
      |> String.trim()

    %{code: entry_code(entry), message: message, epcs: epcs}
  end

  defp entry_code(%{"code" => code}) when is_binary(code), do: code
  defp entry_code(_), do: nil

  defp warning_text_message(%{"message" => message}), do: to_string(message)
  defp warning_text_message(entry) when is_binary(entry), do: entry
  defp warning_text_message(entry), do: inspect(entry)

  defp verdict(%OutboxEvent{} = event, issues) do
    meta = if event.http_status, do: "Hub HTTP #{event.http_status}", else: "Not sent yet"

    case event.status do
      "accepted" ->
        %{tone: "success", icon: "check-circle", label: "Accepted", hint: nil, meta: meta}

      "warning" ->
        %{
          tone: "warning",
          icon: "warning",
          label: "Accepted with warnings",
          hint: warning_hint(issues),
          meta: meta
        }

      "pending" ->
        %{
          tone: "neutral",
          icon: "clock",
          label: "Pending",
          hint:
            "Queued. It goes to the Hub on the next send, once any events it depends on are accepted.",
          meta: meta
        }

      "blocked" ->
        %{
          tone: "danger",
          icon: "prohibit",
          label: "Not sent",
          hint: event.blocked_reason,
          meta: meta
        }

      status when status in ["rejected", "dead"] ->
        %{
          tone: "danger",
          icon: "x-circle",
          label: if(status == "dead", do: "Failed", else: "Rejected"),
          hint: "The Hub refused the event. Fix the cause, then send it again.",
          meta: meta
        }

      other ->
        %{
          tone: "neutral",
          icon: "info",
          label: Phoenix.Naming.humanize(other),
          hint: nil,
          meta: meta
        }
    end
  end

  defp warning_hint(issues) do
    if issues != [] and Enum.all?(issues, &(&1.code == "NO_REGULATORY_APPROVAL")) do
      "The Hub stored the event. PPB has not released these serials yet, so nothing needs fixing on our side."
    else
      "The Hub stored the event and flagged the warnings below."
    end
  end

  defp delivery_steps(%OutboxEvent{} = event) do
    queued = [%{label: "Queued", note: nil, at: event.inserted_at, tone: nil}]

    waits =
      if event.status == "pending" do
        event
        |> ThamaniDawa.Epcis.Outbox.unsatisfied_dependencies()
        |> Enum.map(fn dep ->
          %{
            label: "Waiting on #{String.downcase(Phoenix.Naming.humanize(dep.event_type))}",
            note: "#{dep.source_label} #{dep.source_identifier}",
            at: nil,
            tone: nil
          }
        end)
      else
        []
      end

    retries =
      if event.attempts > 0 do
        [
          %{
            label:
              "#{event.attempts} failed #{if event.attempts == 1, do: "attempt", else: "attempts"}",
            note:
              event.status == "pending" && event.next_attempt_at &&
                "Next try #{format_eat(event.next_attempt_at)} EAT",
            at: nil,
            tone: "warning"
          }
        ]
      else
        []
      end

    queued ++ waits ++ retries ++ outcome_step(event)
  end

  defp outcome_step(%OutboxEvent{status: "blocked"} = event),
    do: [%{label: "Not sent", note: event.blocked_reason, at: event.updated_at, tone: "danger"}]

  defp outcome_step(%OutboxEvent{status: "dead"} = event),
    do: [%{label: "Gave up", note: event_detail(event), at: event.updated_at, tone: "danger"}]

  defp outcome_step(%OutboxEvent{http_status: http} = event) when is_integer(http) do
    tone =
      case event.status do
        "accepted" -> "success"
        "warning" -> "warning"
        _ -> "danger"
      end

    [%{label: "Sent · Hub HTTP #{http}", note: nil, at: event.updated_at, tone: tone}]
  end

  defp outcome_step(_event), do: []

  attr :action, :any, required: true
  attr :pending_count, :integer, required: true

  defp confirm_modal(%{action: :send_now} = assigns) do
    n = assigns.pending_count

    assigns =
      assign(assigns,
        title: "Send #{n} pending event#{if n == 1, do: "", else: "s"} now?",
        body: "They go to TNT in the order they were recorded.",
        confirm_id: "epcis-send-now-confirm",
        confirm_label: "Send #{n} event#{if n == 1, do: "", else: "s"}",
        confirm_event: "send_now",
        confirm_id_value: nil
      )

    confirm_markup(assigns)
  end

  defp confirm_modal(%{action: {:send_batch, "unbatched" = id, _batch_no}} = assigns) do
    assigns =
      assign(assigns,
        title: "Send unassigned events?",
        body:
          "Pending events that could not be traced to a batch go to TNT in the order they were recorded.",
        confirm_id: "send-epcis-batch-#{id}-confirm",
        confirm_label: "Send events",
        confirm_event: "send_batch",
        confirm_id_value: id
      )

    confirm_markup(assigns)
  end

  defp confirm_modal(%{action: {:send_batch, id, batch_no}} = assigns) do
    assigns =
      assign(assigns,
        title: "Send events for batch #{batch_no}?",
        body:
          "Pending events for this batch go to TNT in the order they were recorded. Events waiting on another batch stay pending.",
        confirm_id: "send-epcis-batch-#{id}-confirm",
        confirm_label: "Send batch",
        confirm_event: "send_batch",
        confirm_id_value: id
      )

    confirm_markup(assigns)
  end

  defp confirm_modal(%{action: {:send_event, id}} = assigns) do
    assigns =
      assign(assigns,
        title: "Send this event now?",
        body: "It goes to TNT ahead of its place in the queue, with its original event ID.",
        confirm_id: "send-epcis-event-#{id}-confirm",
        confirm_label: "Send",
        confirm_event: "send_event",
        confirm_id_value: id
      )

    confirm_markup(assigns)
  end

  defp confirm_modal(%{action: {:resubmit, id}} = assigns) do
    assigns =
      assign(assigns,
        title: "Resubmit this event?",
        body:
          "It is sent to TNT again with its original event ID. A rejected event will fail again unless the cause was fixed outside this app.",
        confirm_id: "resubmit-epcis-event-#{id}-confirm",
        confirm_label: "Resubmit anyway",
        confirm_event: "resubmit",
        confirm_id_value: id
      )

    confirm_markup(assigns)
  end

  defp confirm_modal(%{action: {:discard, id}} = assigns) do
    assigns =
      assign(assigns,
        title: "Discard this failed event?",
        body:
          "PPB did not store this event, so nothing needs to be voided. It is removed locally and later events can send. This cannot be undone.",
        confirm_id: "discard-epcis-event-#{id}-confirm",
        confirm_label: "Discard event",
        confirm_event: "discard",
        confirm_id_value: id
      )

    confirm_markup(assigns)
  end

  defp confirm_markup(assigns) do
    assigns =
      assign(
        assigns,
        :confirm_variant,
        if(assigns.confirm_event == "discard", do: "danger", else: "primary")
      )

    ~H"""
    <.td_modal
      id="epcis-confirm"
      show
      title={@title}
      on_cancel={JS.push("cancel_confirm")}
    >
      <:body>
        <p class="td-note">{@body}</p>
      </:body>

      <:footer>
        <.td_button type="button" variant="secondary" label="Cancel" phx-click="cancel_confirm" />
        <.td_button
          id={@confirm_id}
          type="button"
          variant={@confirm_variant}
          label={@confirm_label}
          phx-click={@confirm_event}
          phx-value-id={@confirm_id_value}
        />
      </:footer>
    </.td_modal>
    """
  end

  def format_eat(%DateTime{} = dt), do: ThamaniDawaWeb.TimeFormat.datetime(dt)

  def format_eat(%NaiveDateTime{} = dt) do
    dt
    |> DateTime.from_naive!("Etc/UTC")
    |> format_eat()
  end

  def format_eat(_), do: "—"

  def short_id(event_id) when is_binary(event_id), do: String.slice(event_id, 0, 8)
  def short_id(_), do: "—"

  def display_status("pending"), do: {"Pending", "warning"}
  def display_status("accepted"), do: {"Sent", "success"}
  def display_status("warning"), do: {"Sent with warnings", "warning"}

  def display_status("blocked"), do: {"Not sent", "danger"}

  def display_status(status) when status in ["rejected", "dead"],
    do: {"Failed", "danger"}

  def display_status(status), do: {Phoenix.Naming.humanize(status), "neutral"}

  def event_detail(%OutboxEvent{status: "blocked", blocked_reason: reason})
      when is_binary(reason) and reason != "",
      do: reason

  def event_detail(%OutboxEvent{status: "warning", response: %{"warnings" => warnings}})
      when is_list(warnings),
      do: Enum.map_join(warnings, "; ", &warning_text/1)

  def event_detail(%OutboxEvent{status: status, response: response})
      when status in ["rejected", "dead"] and is_map(response) do
    Map.get(response, "raw") || Map.get(response, "error") || inspect(response)
  end

  def event_detail(_), do: nil

  defp warning_text(%{"code" => code, "message" => message}), do: "#{code}: #{message}"
  defp warning_text(%{"message" => message}), do: to_string(message)
  defp warning_text(warning) when is_binary(warning), do: warning
  defp warning_text(warning), do: inspect(warning)

  def event_site_name(%OutboxEvent{} = event, site_names) do
    case event_gln(event) do
      nil -> nil
      gln -> Map.get(site_names, gln)
    end
  end

  def event_gln(%OutboxEvent{payload: %{"bizLocation" => %{"id" => urn}}}) do
    case Urn.gln_from_sgln(urn) do
      {:ok, gln} -> gln
      :error -> nil
    end
  end

  def event_gln(_), do: nil

  def business_step_label(%OutboxEvent{payload: %{"bizStep" => step}}) when is_binary(step),
    do: Phoenix.Naming.humanize(step)

  def business_step_label(%OutboxEvent{event_type: type}) when is_binary(type),
    do: Phoenix.Naming.humanize(type)

  def business_step_label(_), do: "Event"

  defp event_type_label(%OutboxEvent{payload: %{"type" => type}}) when is_binary(type) do
    type
    |> String.replace_suffix("Event", " event")
    |> String.replace("Event", " event")
  end

  defp event_type_label(%OutboxEvent{event_type: type}) when is_binary(type),
    do: "#{Phoenix.Naming.humanize(type)} event"

  defp event_type_label(_), do: "Event"

  defp identifiers(%OutboxEvent{payload: payload}) when is_map(payload) do
    List.wrap(payload["epcList"]) ++ List.wrap(payload["parentID"])
  end

  defp identifiers(_), do: []

  defp batch_of(%OutboxEvent{payload: payload}) when is_map(payload) do
    get_in(payload, ["ilmd", "lotNumber"]) || payload["batch"] || payload["lotNumber"]
  end

  defp batch_of(_), do: nil

  defp disposition_of(%OutboxEvent{payload: %{"disposition" => disp}}) when is_binary(disp),
    do: disp

  defp disposition_of(_), do: nil

  defp missing_keys_label([]), do: "TNT API key"

  defp missing_keys_label(tiers),
    do:
      Enum.map_join(tiers, ", ", &String.downcase(Phoenix.Naming.humanize(&1))) <> " TNT API key"

  defp paused_tiers_label(tiers),
    do: Enum.map_join(tiers, ", ", &Phoenix.Naming.humanize/1)
end
