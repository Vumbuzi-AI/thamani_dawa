defmodule ThamaniDawa.Manufacturing.GenerationSweepWorker do
  @moduledoc false

  use Oban.Worker, queue: :gs1_generation, max_attempts: 3

  alias ThamaniDawa.Manufacturing.Generation

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Generation.sweep_stuck_requests()
    :ok
  end
end
