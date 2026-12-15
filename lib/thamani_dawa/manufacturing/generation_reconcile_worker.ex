defmodule ThamaniDawa.Manufacturing.GenerationReconcileWorker do
  @moduledoc false

  use Oban.Worker,
    queue: :gs1_generation,
    max_attempts: 20,
    unique: [
      period: 300,
      keys: [:request_id],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  alias ThamaniDawa.Manufacturing.Generation

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"request_id" => request_id}}) do
    case Generation.reconcile_request_by_id(request_id) do
      {:ok, %{result: :awaiting_gs1}} -> {:snooze, 30}
      {:ok, _} -> :ok
      {:error, :reconciliation_unavailable} -> {:snooze, 30}
      {:error, _} -> :ok
    end
  end
end
