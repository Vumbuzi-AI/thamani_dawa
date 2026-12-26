defmodule ThamaniDawa.Manufacturing.BulkPackWorker do
  @moduledoc """
  Packs one group of a `BulkPackRun`, then enqueues the next group. GS1
  outages are retried with backoff; the same serials are sent again under the
  same idempotency key, so a retry after a lost response does not mint a
  second SSCC. After the last attempt the run is marked failed.
  """

  use Oban.Worker,
    queue: :gs1,
    max_attempts: 6,
    unique: [period: :infinity, keys: [:run_id], states: [:available, :scheduled, :retryable]]

  alias ThamaniDawa.Manufacturing.BulkPack

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"run_id" => run_id}, attempt: attempt, max_attempts: max}) do
    case BulkPack.pack_next_group(run_id) do
      :continue ->
        {:ok, _job} = BulkPack.enqueue(run_id)
        :ok

      :done ->
        :ok

      {:retry, reason} when attempt < max ->
        {:error, reason}

      {:retry, _reason} ->
        BulkPack.fail(run_id, :gave_up)
        :ok
    end
  end

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: min(attempt * 30, 300)
end
