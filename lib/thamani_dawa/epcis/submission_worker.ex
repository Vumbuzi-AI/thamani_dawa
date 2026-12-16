defmodule ThamaniDawa.Epcis.SubmissionWorker do
  @moduledoc """
  Oban worker that drains one organization's EPCIS outbox in `occurred_at`
  order (docs/PPB_TNT_INTEGRATION.md §4.2). One unique job per
  (organization, forced?) pair. Events whose prerequisites are not accepted
  stay pending and are skipped; an accepted prerequisite unlocks its
  dependants in a later pass of the same drain.

  Manufacturer events never halt the queue after a hard rejection because
  their dependencies are explicit. A distributor or facility event waits
  behind an earlier rejected or dead event of its tier only when the two
  share goods (an EPC), until a human resubmits or discards the failure. A missing or refused API key pauses that tier until a working key
  is saved, without consuming an event retry.

  An org that has turned Track & Trace off in its token services (Settings →
  Billing) sends nothing, forced or not: its events stay `pending` in the
  outbox and go out if Track & Trace is turned back on.

  An org whose `epcis_submission_mode` is `:manual` skips draining when the
  job was enqueued automatically (i.e. not `forced`) — events still land in
  the outbox as `pending`, they just sit there until an explicit trigger.
  `enqueue_now/1` is that trigger for a whole organization, while
  `enqueue_now_for_batch/2` is the manufacturer page's per-batch trigger.
  Both always drain regardless of mode, since a human explicitly asked for
  them to go out right now. Batch-scoped drains keep the same cross-batch
  dependency checks, so an event waiting on another batch stays pending.
  """

  use Oban.Worker,
    queue: :epcis,
    max_attempts: 1,
    unique: [
      period: 60,
      keys: [:organization_id, :forced, :batch_id, :unbatched],
      states: [:available, :scheduled]
    ]

  alias ThamaniDawa.Epcis.Client
  alias ThamaniDawa.Epcis.Outbox
  alias ThamaniDawa.Epcis.OutboxEvent
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Organizations.Organization

  @track_and_trace_off "Track & Trace is turned off in Settings → Billing, so nothing is sent to TNT."

  @doc "Enqueues a normal drain, which respects the organization's submission mode."
  def enqueue(organization_id) do
    %{organization_id: organization_id}
    |> new()
    |> Oban.insert!()
  end

  @doc "Enqueues a forced drain for an organization — runs regardless of its submission mode."
  def enqueue_now(organization_id) do
    %{organization_id: organization_id, forced: true}
    |> new()
    |> Oban.insert!()
  end

  @doc "Enqueues a forced drain of manufacturer events that belong to no batch."
  def enqueue_now_unbatched(organization_id) when is_integer(organization_id) do
    %{organization_id: organization_id, unbatched: true, forced: true}
    |> new()
    |> Oban.insert!()
  end

  @doc "Enqueues a forced drain limited to one manufacturer batch."
  def enqueue_now_for_batch(organization_id, batch_id)
      when is_integer(organization_id) and is_integer(batch_id) do
    %{organization_id: organization_id, batch_id: batch_id, forced: true}
    |> new()
    |> Oban.insert!()
  end

  @doc """
  Submits one pending event directly to PPB, independent of its position in
  the outbox queue. Unlike `enqueue_now/1`, this does not drain in
  `occurred_at` order — it's the per-event "send now" admin action, a
  deliberate, operator-requested exception to the usual ordering guarantee.
  """
  def submit_now(%OutboxEvent{status: "pending"} = event) do
    organization = Organizations.get_organization!(event.organization_id)
    dependencies = Outbox.unsatisfied_dependencies(event)

    cond do
      not Organization.track_and_trace?(organization) ->
        {:paused, @track_and_trace_off, event}

      dependencies != [] ->
        {:blocked, {:dependencies_not_satisfied, dependencies}, event}

      Organizations.epcis_tier_paused?(organization, event.participant_tier) ->
        {:paused, pause_reason(organization, event.participant_tier), event}

      true ->
        submit_event(event, organization)
    end
  end

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"organization_id" => organization_id, "batch_id" => batch_id} = args
      }) do
    organization = Organizations.get_organization!(organization_id)
    perform_drain(organization, args, batch_id)
  end

  def perform(%Oban.Job{
        args: %{"organization_id" => organization_id, "unbatched" => true} = args
      }) do
    organization = Organizations.get_organization!(organization_id)
    perform_drain(organization, args, :unbatched)
  end

  def perform(%Oban.Job{args: %{"organization_id" => organization_id} = args}) do
    organization = Organizations.get_organization!(organization_id)
    perform_drain(organization, args, nil)
  end

  defp perform_drain(organization, args, batch_id) do
    forced? = Map.get(args, "forced", false)

    cond do
      not Client.enabled?() -> :ok
      not Organization.track_and_trace?(organization) -> :ok
      not forced? and organization.epcis_submission_mode == :manual -> :ok
      batch_id -> drain(organization, batch_id)
      true -> drain(organization)
    end
  end

  defp drain(organization, batch_id \\ nil) do
    events =
      case batch_id do
        nil -> Outbox.pending_for_organization(organization.id)
        :unbatched -> Outbox.pending_unbatched(organization.id)
        batch_id -> Outbox.pending_for_batch(organization.id, batch_id)
      end

    {progress?, skipped} = drain_pass(events)

    if progress? do
      organization.id |> Organizations.get_organization!() |> drain(batch_id)
    else
      snooze_or_finish(skipped)
    end
  end

  defp drain_pass(events) do
    Enum.reduce(events, {false, []}, fn event, {progress?, skipped} ->
      drain_pass_event(event, progress?, skipped)
    end)
  end

  defp drain_pass_event(event, progress?, skipped) do
    organization = Organizations.get_organization!(event.organization_id)
    tier = event.participant_tier

    cond do
      Organizations.epcis_tier_paused?(organization, tier) -> {progress?, skipped}
      Outbox.holding_failures(event) != [] -> {progress?, skipped}
      wait_seconds(event) > 0 -> {progress?, [%{event: event, dependencies: []} | skipped]}
      true -> handle_pass_dependencies(event, organization, progress?, skipped)
    end
  end

  defp handle_pass_dependencies(event, organization, progress?, skipped) do
    dependencies = Outbox.unsatisfied_dependencies(event)

    if dependencies != [] do
      {progress?, [%{event: event, dependencies: dependencies} | skipped]}
    else
      submit_pass_event(event, organization, progress?, skipped)
    end
  end

  defp submit_pass_event(event, organization, progress?, skipped) do
    case submit_event(event, organization) do
      {:accepted, _updated} -> {true, skipped}
      {:duplicate, _updated} -> {true, skipped}
      {:rejected, _updated} -> {true, skipped}
      {:retry, _updated} -> {true, skipped}
      {:paused, _reason, _event} -> {progress?, skipped}
    end
  end

  defp snooze_or_finish(skipped) do
    seconds =
      skipped
      |> Enum.map(& &1.event)
      |> Enum.map(& &1.next_attempt_at)
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&max(DateTime.diff(&1, DateTime.utc_now()), 0))
      |> Enum.min(fn -> 0 end)

    if seconds > 0, do: {:snooze, seconds}, else: :ok
  end

  defp submit_event(event, organization) do
    api_key_override = api_key_override(organization, event.participant_tier)

    case Client.submit(event.payload, event.participant_tier, api_key_override) do
      {:accepted, status, body} -> {:accepted, Outbox.mark_accepted(event, status, body)}
      {:duplicate, status, body} -> {:duplicate, Outbox.mark_accepted(event, status, body)}
      {:rejected, status, body} -> {:rejected, Outbox.mark_rejected(event, status, body)}
      {:retry, reason} -> {:retry, Outbox.mark_retry(event, reason)}
      {:paused, reason} -> pause_tier(event, organization, reason)
    end
  end

  defp pause_tier(event, organization, reason) do
    case Organizations.pause_epcis_tier(organization, event.participant_tier, reason) do
      {:ok, _updated} -> {:paused, reason, event}
      {:error, error} -> {:paused, error, event}
    end
  end

  defp pause_reason(organization, tier) do
    case Organizations.epcis_pause(organization, tier) do
      %{"reason" => reason} -> reason
      _other -> "EPCIS sending is paused for the #{tier} tier."
    end
  end

  defp api_key_override(%Organization{} = organization, "distributor"),
    do: organization.epcis_distributor_api_key

  defp api_key_override(%Organization{} = organization, "manufacturer"),
    do: organization.epcis_manufacturer_api_key

  defp api_key_override(%Organization{} = organization, _tier),
    do: organization.epcis_facility_api_key

  defp wait_seconds(%{next_attempt_at: nil}), do: 0

  defp wait_seconds(%{next_attempt_at: at}) do
    max(DateTime.diff(at, DateTime.utc_now()), 0)
  end
end
