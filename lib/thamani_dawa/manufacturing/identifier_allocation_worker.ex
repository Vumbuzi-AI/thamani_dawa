defmodule ThamaniDawa.Manufacturing.IdentifierAllocationWorker do
  @moduledoc false

  use Oban.Worker,
    queue: :gs1_generation,
    max_attempts: 20,
    unique: [
      period: 300,
      keys: [:operation_id],
      states: [:available, :scheduled, :executing, :retryable]
    ]

  alias ThamaniDawa.Manufacturing.Operations

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"operation_id" => operation_id}}) do
    case Operations.allocate_identifiers(operation_id) do
      {:ok, _operation} ->
        :ok

      {:error, :reconciliation_unavailable} ->
        {:snooze, 30}

      {:error, reason} when reason in [:batch_completed, :not_found, :not_actionable] ->
        {:cancel, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
