defmodule ThamaniDawa.Notifications.EventWorker do
  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias ThamaniDawa.Notifications

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"organization_id" => org_id, "trigger" => trigger, "ref" => ref, "key" => key}
      }) do
    Notifications.handle_event(org_id, trigger, ref, key)
  end
end
