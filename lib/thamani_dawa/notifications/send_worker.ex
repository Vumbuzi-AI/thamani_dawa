defmodule ThamaniDawa.Notifications.SendWorker do
  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias ThamaniDawa.Notifications

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"delivery_id" => id, "token" => token}} = job) do
    Notifications.send_delivery(id, token, job.attempt >= job.max_attempts)
  end
end
