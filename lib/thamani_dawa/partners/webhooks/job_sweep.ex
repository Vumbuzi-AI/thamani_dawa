defmodule ThamaniDawa.Partners.Webhooks.JobSweep do
  @moduledoc """
  Announces finished Partner API jobs as `job.completed` / `job.failed`.

  A job's public state is derived in several places (generation, aggregation,
  allocation, imports), so instead of hooking each one this sweep runs every
  minute, compares each recent job's public state with the last state it
  announced (`notified_state`) and emits once per change. `needs_review` is
  announced as `job.failed` and re-announced if the job later recovers.
  """

  use Oban.Worker, queue: :partner_webhooks, max_attempts: 3, unique: [period: 50]

  import Ecto.Query

  alias ThamaniDawa.Partners.{Job, ManufacturerFulfilment, Webhooks}
  alias ThamaniDawa.Repo

  @completed ~w(confirmed complete)
  @failed ~w(rejected failed needs_review complete_with_errors)
  @window_days 14
  @batch 500

  @impl Oban.Worker
  def perform(_job) do
    sweep()
    :ok
  end

  @doc "Runs one pass; returns the number of jobs announced."
  def sweep do
    since = DateTime.add(DateTime.utc_now(), -@window_days, :day)

    Repo.all(
      from j in Job,
        where: j.inserted_at >= ^since,
        where: is_nil(j.notified_state) or j.notified_state == "needs_review",
        order_by: [asc: j.inserted_at],
        limit: @batch
    )
    |> Enum.count(&announce/1)
  end

  defp announce(job) do
    data = public(job)
    state = data["state"]

    with type when not is_nil(type) <- event_type(state),
         true <- state != job.notified_state do
      {:ok, _} =
        Repo.transact(fn ->
          {:ok, _} = Webhooks.emit(job.integration_id, type, data)
          {:ok, job |> Ecto.Changeset.change(notified_state: state) |> Repo.update!()}
        end)

      true
    else
      _ -> false
    end
  end

  defp public(%Job{kind: kind} = job) when kind in ["serial_batch", "shipper", "pallet"],
    do: ManufacturerFulfilment.job_data(job)

  defp public(job), do: Job.public(job)

  defp event_type(state) when state in @completed, do: "job.completed"
  defp event_type(state) when state in @failed, do: "job.failed"
  defp event_type(_state), do: nil
end
