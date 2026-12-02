defmodule ThamaniDawa.Partners.JobWorker do
  use Oban.Worker,
    queue: :partner_allocation,
    max_attempts: 20,
    unique: [period: :infinity, keys: [:job_id]]

  import Ecto.Query

  alias ThamaniDawa.{Partners, Repo}
  alias ThamaniDawa.Manufacturing.{GenerationOperation, Operations}
  alias ThamaniDawa.Partners.{Integration, Job}
  alias ThamaniDawa.Sites.Site

  @pallet_lease_seconds 120

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"job_id" => id}}) do
    job = Repo.get!(Job, id)
    integration = Repo.get!(Integration, job.integration_id)
    site = Repo.get!(Site, job.site_id)

    with true <-
           integration.active and integration.role == :manufacturer and
             "logistic_units:write" in integration.grants,
         {:ok, _site} <- Partners.fetch_site(integration, site.gln),
         %{partner_integration_id: integration_id} = session when integration_id == integration.id <-
           Operations.get_session(integration.organization_id, job.aggregation_session_id) do
      process(job, session)
    else
      _ -> finish(job, "rejected", %{"reason" => "scope_changed"})
    end
  end

  defp process(_job, %{status: "cancelled"} = session), do: {:discard, session.status}
  defp process(%{state: "confirmed"}, _session), do: :ok

  defp process(job, %{status: "completed"} = session) do
    {unit, items} =
      case session.session_type do
        "shipper" -> {session.shipper_sscc, Enum.map(session.items, & &1.serial.serial)}
        "pallet" -> {session.pallet, Enum.map(session.items, & &1.shipper_sscc.code)}
      end

    finish(job, "confirmed", %{"sscc" => unit.code, "contents" => Enum.sort(items)})
  end

  defp process(job, %{status: "awaiting_label_verification"} = session) do
    result =
      case session.session_type do
        "shipper" ->
          Operations.verify_shipper_parent(
            session.organization_id,
            session.id,
            session.shipper_sscc.code
          )

        "pallet" ->
          Operations.verify_pallet_parent(
            session.organization_id,
            session.id,
            session.pallet.code
          )
      end

    case result do
      {:ok, _completed} -> next(job, session)
      {:error, _reason} -> finish(job, "needs_review", %{"reason" => "confirmation_failed"})
    end
  end

  defp process(job, %{status: "awaiting_sscc", session_type: "shipper"} = session) do
    case Operations.request_shipper_sscc(session.organization_id, session.id) do
      {:ok, %{allocation: :available}} ->
        case Operations.assign_shipper_sscc(session.organization_id, session.id) do
          {:ok, _updated} -> next(job, session)
          {:error, _reason} -> {:snooze, 5}
        end

      {:ok, %{allocation: :pending}} ->
        case Repo.one(
               from op in GenerationOperation,
                 where: op.manufacturer_batch_id == ^session.manufacturer_batch_id,
                 order_by: [desc: op.id],
                 limit: 1,
                 select: op.sscc_allocation_status
             ) do
          state when state in ["needs_attention", "failed", "reconciliation_required"] ->
            finish(job, "needs_review", %{"reason" => "allocation_unconfirmed"})

          _ ->
            {:snooze, 5}
        end

      {:error, _reason} ->
        finish(job, "needs_review", %{"reason" => "allocation_unconfirmed"})
    end
  end

  defp process(job, %{status: "awaiting_sscc", session_type: "pallet"} = session) do
    case pallet_claim(job.id) do
      :claimed ->
        case Operations.allocate_pallet_sscc(
               session.organization_id,
               session.id,
               Map.take(job.input, ["order_number"])
             ) do
          {:ok, _pallet} ->
            next(job, session)

          {:error, _reason} ->
            finish(job, "needs_review", %{"reason" => "allocation_unconfirmed"})
        end

      {:snooze, _seconds} = snooze ->
        snooze

      :expired ->
        finish(job, "needs_review", %{"reason" => "allocation_unconfirmed"})

      :finished ->
        :ok
    end
  end

  defp process(job, _session),
    do: finish(job, "needs_review", %{"reason" => "session_unconfirmed"})

  defp next(job, session),
    do: process(job, Operations.get_session(session.organization_id, session.id))

  defp pallet_claim(id) do
    {:ok, result} =
      Repo.transact(fn ->
        job = Repo.one!(from j in Job, where: j.id == ^id, lock: "FOR UPDATE")

        case job.state do
          "queued" ->
            job |> Ecto.Changeset.change(state: "issuing") |> Repo.update!()
            {:ok, :claimed}

          "issuing" ->
            elapsed = DateTime.diff(DateTime.utc_now(), job.updated_at)

            {:ok,
             if(elapsed < @pallet_lease_seconds,
               do: {:snooze, @pallet_lease_seconds - elapsed},
               else: :expired
             )}

          _ ->
            {:ok, :finished}
        end
      end)

    result
  end

  defp finish(job, state, result) do
    job |> Ecto.Changeset.change(state: state, result: result) |> Repo.update!()
    :ok
  end
end
