defmodule ThamaniDawa.Partners.IdempotencyPruner do
  @moduledoc """
  Deletes Partner API idempotency keys older than the retention window, so a
  key can be replayed for 30 days and is then forgotten.
  """

  use Oban.Worker, queue: :partner_webhooks, max_attempts: 3, unique: [period: 3600]

  import Ecto.Query

  alias ThamaniDawa.Partners.Idempotency
  alias ThamaniDawa.Repo

  @retention_days 30

  def retention_days, do: @retention_days

  @impl Oban.Worker
  def perform(_job) do
    prune()
    :ok
  end

  def prune(now \\ DateTime.utc_now()) do
    cutoff = DateTime.add(now, -@retention_days * 86_400)
    {count, _} = Repo.delete_all(from k in Idempotency, where: k.inserted_at < ^cutoff)
    count
  end
end
