defmodule ThamaniDawa.Partners.Webhooks.Worker do
  @moduledoc """
  Sends one webhook delivery. Non-2xx responses and transport errors are
  retried with exponential backoff (30 s doubling, capped at 4 h; 13 attempts, about 16 h in
  total) before the delivery is marked `failed`. It can then be redelivered.

  Redirects are not followed and the host is re-checked at send time, so a
  DNS change cannot point a registered URL at a private network.
  """

  use Oban.Worker, queue: :partner_webhooks, max_attempts: 13

  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawa.Partners.Webhooks.Delivery
  alias ThamaniDawa.Repo

  @timeout 10_000
  @max_error 255

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: min(30 * Integer.pow(2, attempt - 1), 4 * 3600)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"delivery_id" => id}, attempt: attempt, max_attempts: max}) do
    case Repo.get(Delivery, id) |> Repo.preload(:endpoint) do
      nil ->
        :ok

      %Delivery{state: "delivered"} ->
        :ok

      %Delivery{endpoint: %{active: false}} = delivery ->
        finish(delivery, "failed", nil, "endpoint disabled")
        :ok

      delivery ->
        delivery |> send_request() |> record(delivery, attempt >= max)
    end
  end

  defp send_request(%Delivery{endpoint: endpoint, payload: payload}) do
    if not Webhooks.config(:allow_insecure_urls, false) and
         Webhooks.private_host?(URI.parse(endpoint.url).host) do
      {:error, "host resolves to a private address"}
    else
      body = Jason.encode!(payload)
      timestamp = System.system_time(:second)

      options =
        [
          url: endpoint.url,
          body: body,
          headers: [
            {"content-type", "application/json"},
            {"user-agent", "ThamaniDawa-Webhooks/1"},
            {"thamani-event-id", payload["id"]},
            {"thamani-event-type", payload["type"]},
            {"thamani-signature", Webhooks.sign(endpoint.secret, timestamp, body)}
          ],
          receive_timeout: @timeout,
          connect_options: [timeout: @timeout],
          retry: false,
          redirect: false
        ] ++ Webhooks.config(:req_options, [])

      case Req.post(options) do
        {:ok, %Req.Response{status: status}} when status in 200..299 -> {:ok, status}
        {:ok, %Req.Response{status: status}} -> {:error, status, "HTTP #{status}"}
        {:error, exception} -> {:error, Exception.message(exception)}
      end
    end
  end

  defp record({:ok, status}, delivery, _last?) do
    finish(delivery, "delivered", status, nil)
    :ok
  end

  defp record({:error, reason}, delivery, last?),
    do: record({:error, nil, reason}, delivery, last?)

  defp record({:error, status, reason}, delivery, last?) do
    reason = String.slice(to_string(reason), 0, @max_error)
    finish(delivery, if(last?, do: "failed", else: "pending"), status, reason)
    {:error, reason}
  end

  defp finish(delivery, state, status, error) do
    delivery
    |> Ecto.Changeset.change(
      state: state,
      attempts: delivery.attempts + 1,
      last_status: status,
      last_error: error,
      delivered_at: if(state == "delivered", do: DateTime.utc_now(:second))
    )
    |> Repo.update!()
  end
end
