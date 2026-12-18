defmodule ThamaniDawa.Partners.Webhooks do
  @moduledoc """
  Outbound, signed notifications to partner systems.

  `emit/3` writes one `Delivery` per subscribed endpoint plus an Oban job, so
  calling it inside the business transaction gives an outbox guarantee: no
  webhook for a rolled-back change, no lost webhook for a committed one.

  Delivery is at least once. Every endpoint receiving the same occurrence gets
  the same envelope `id`; receivers deduplicate on it. Requests carry

      Thamani-Signature: t=<unix seconds>,v1=<hex HMAC-SHA256(secret, "<t>.<body>")>
  """

  import Ecto.Query

  alias ThamaniDawa.Partners.Integration
  alias ThamaniDawa.Partners.Webhooks.{Delivery, Endpoint, Worker}
  alias ThamaniDawa.Repo

  @event_types ~w(
    job.completed job.failed
    shipment.dispatched shipment.cancelled
    event.confirmed event.rejected event.unknown
  )

  @max_endpoints 10
  @page 100

  def event_types, do: @event_types

  ## Emitting

  @doc "Queues `type` with `data` for every active endpoint of `integration` subscribed to it."
  def emit(%Integration{id: id}, type, data), do: emit_to(where_integration(id), type, data)

  def emit(integration_id, type, data) when is_binary(integration_id),
    do: emit_to(where_integration(integration_id), type, data)

  @doc "Fans out to every active integration of the organization acting as `role`."
  def emit_for_role(organization_id, role, type, data) do
    integrations =
      from i in Integration,
        where: i.organization_id == ^organization_id and i.role == ^role and i.active,
        select: i.id

    emit_to(dynamic([e], e.integration_id in subquery(integrations)), type, data)
  end

  defp where_integration(id), do: dynamic([e], e.integration_id == ^id)

  defp emit_to(condition, type, data) when type in @event_types do
    endpoints =
      Repo.all(
        from e in Endpoint,
          where: ^condition,
          where: e.active and ^type in e.event_types,
          select: e.id
      )

    if endpoints == [] do
      {:ok, 0}
    else
      now = DateTime.utc_now(:second)
      event_id = Ecto.UUID.generate()

      envelope = %{
        "id" => event_id,
        "type" => type,
        "created_at" => DateTime.to_iso8601(now),
        "data" => data
      }

      rows =
        for endpoint_id <- endpoints do
          %{
            id: Ecto.UUID.generate(),
            endpoint_id: endpoint_id,
            event_id: event_id,
            event_type: type,
            payload: envelope,
            state: "pending",
            attempts: 0,
            inserted_at: now,
            updated_at: now
          }
        end

      {count, _} = Repo.insert_all(Delivery, rows)
      Oban.insert_all(Enum.map(rows, &Worker.new(%{"delivery_id" => &1.id})))
      {:ok, count}
    end
  end

  ## Signing

  def sign(secret, timestamp, body) when is_integer(timestamp) do
    "t=#{timestamp},v1=" <> mac(secret, timestamp, body)
  end

  def sign_for(%Endpoint{} = endpoint, timestamp, body) do
    signature = sign(endpoint.secret, timestamp, body)

    if previous_secret_active?(endpoint),
      do: signature <> ",v1=" <> mac(endpoint.previous_secret, timestamp, body),
      else: signature
  end

  defp mac(secret, timestamp, body) do
    :hmac
    |> :crypto.mac(:sha256, secret, Integer.to_string(timestamp) <> "." <> body)
    |> Base.encode16(case: :lower)
  end

  defp previous_secret_active?(%Endpoint{previous_secret: secret, previous_secret_expires_at: at})
       when is_binary(secret) and not is_nil(at),
       do: DateTime.compare(at, DateTime.utc_now()) == :gt

  defp previous_secret_active?(_endpoint), do: false

  @doc """
  Replaces the signing secret. The old one keeps signing alongside it for
  `overlap_hours` (0 to 168, default 24) so receivers can switch over. While
  an overlap runs, the secret from before it stays the old one, so a retried
  rotation never drops the secret the receiver still holds.
  """
  def rotate_secret(%Endpoint{} = endpoint, overlap_hours \\ 24)
      when is_integer(overlap_hours) and overlap_hours in 0..168 do
    secret = new_secret()
    expires = DateTime.add(DateTime.utc_now(:second), overlap_hours * 3600)

    previous =
      if previous_secret_active?(endpoint), do: endpoint.previous_secret, else: endpoint.secret

    endpoint
    |> Ecto.Changeset.change(
      secret: secret,
      previous_secret: if(overlap_hours > 0, do: previous),
      previous_secret_expires_at: if(overlap_hours > 0, do: expires)
    )
    |> Repo.update()
    |> case do
      {:ok, endpoint} -> {:ok, endpoint, secret}
      error -> error
    end
  end

  defp new_secret,
    do: "whsec_" <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  ## Endpoints

  def list_endpoints(%Integration{id: id}) do
    Repo.all(from e in Endpoint, where: e.integration_id == ^id, order_by: [asc: e.inserted_at])
  end

  def fetch_endpoint(%Integration{id: id}, raw_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(raw_id),
         %Endpoint{} = endpoint <- Repo.get_by(Endpoint, id: uuid, integration_id: id) do
      {:ok, endpoint}
    else
      _ -> {:error, :not_found}
    end
  end

  def change_endpoint(attrs \\ %{}), do: Endpoint.changeset(%Endpoint{}, attrs)

  @doc "Creates an endpoint. Returns the signing secret, which is shown only once."
  def create_endpoint(%Integration{} = integration, attrs) do
    count =
      Repo.aggregate(from(e in Endpoint, where: e.integration_id == ^integration.id), :count)

    if count >= @max_endpoints do
      {:error,
       {:validation, "url", "An integration can have at most #{@max_endpoints} endpoints."}}
    else
      secret = new_secret()

      %Endpoint{integration_id: integration.id, secret: secret}
      |> Endpoint.changeset(attrs)
      |> Repo.insert()
      |> case do
        {:ok, endpoint} -> {:ok, endpoint, secret}
        {:error, changeset} -> {:error, changeset}
      end
    end
  end

  def delete_endpoint(%Integration{} = integration, raw_id) do
    with {:ok, endpoint} <- fetch_endpoint(integration, raw_id) do
      Repo.delete(endpoint)
    end
  end

  def update_endpoint(%Endpoint{} = endpoint, attrs) do
    endpoint
    |> Endpoint.update_changeset(attrs)
    |> Repo.update()
  end

  def set_endpoint_active(%Endpoint{} = endpoint, active?) do
    endpoint
    |> Ecto.Changeset.change(active: active?, disabled_reason: nil)
    |> Repo.update()
  end

  ## Deliveries

  def list_deliveries(%Integration{id: id}, params \\ %{}) do
    with {:ok, before} <- decode_cursor(params["cursor"]) do
      rows =
        Repo.all(
          from d in Delivery,
            join: e in assoc(d, :endpoint),
            where: e.integration_id == ^id,
            where: ^state_filter(params["state"]),
            where: ^before_filter(before),
            order_by: [desc: d.inserted_at, desc: d.id],
            limit: ^(@page + 1),
            preload: [endpoint: e]
        )

      page = Enum.take(rows, @page)

      next =
        if length(rows) > @page,
          do: page |> List.last() |> encode_cursor(),
          else: nil

      {:ok, %{data: Enum.map(page, &public_delivery/1), next_cursor: next}}
    end
  end

  def recent_deliveries(%Integration{} = integration, limit) do
    {:ok, %{data: data}} = list_deliveries(integration)
    Enum.take(data, limit)
  end

  @doc "Queues a new attempt for a delivery; its envelope id is unchanged."
  def redeliver(%Integration{id: id}, raw_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(raw_id),
         %Delivery{} = delivery <-
           Repo.one(
             from d in Delivery,
               join: e in assoc(d, :endpoint),
               where: d.id == ^uuid and e.integration_id == ^id
           ) do
      Repo.transact(fn ->
        delivery =
          delivery
          |> Ecto.Changeset.change(state: "pending", last_error: nil)
          |> Repo.update!()

        {:ok, _cancelled} = Oban.cancel_all_jobs(waiting_jobs(delivery.id))
        {:ok, _job} = Oban.insert(Worker.new(%{"delivery_id" => delivery.id}))
        {:ok, public_delivery(Repo.preload(delivery, :endpoint))}
      end)
    else
      _ -> {:error, :not_found}
    end
  end

  defp waiting_jobs(delivery_id) do
    worker = inspect(Worker)

    from j in Oban.Job,
      where: j.worker == ^worker and j.state in ["available", "scheduled", "retryable"],
      where: fragment("?->>'delivery_id' = ?", j.args, ^delivery_id)
  end

  def public_endpoint(%Endpoint{} = endpoint) do
    %{
      "id" => endpoint.id,
      "url" => endpoint.url,
      "event_types" => endpoint.event_types,
      "active" => endpoint.active,
      "disabled_reason" => endpoint.disabled_reason,
      "previous_secret_expires_at" =>
        if(previous_secret_active?(endpoint),
          do: DateTime.to_iso8601(endpoint.previous_secret_expires_at)
        ),
      "created_at" => DateTime.to_iso8601(endpoint.inserted_at)
    }
  end

  def public_delivery(%Delivery{} = delivery) do
    %{
      "id" => delivery.id,
      "event_id" => delivery.event_id,
      "event_type" => delivery.event_type,
      "endpoint_id" => delivery.endpoint_id,
      "url" => delivery.endpoint.url,
      "state" => delivery.state,
      "attempts" => delivery.attempts,
      "last_status" => delivery.last_status,
      "last_error" => delivery.last_error,
      "delivered_at" => delivery.delivered_at && DateTime.to_iso8601(delivery.delivered_at),
      "created_at" => DateTime.to_iso8601(delivery.inserted_at)
    }
  end

  # Keyset on (inserted_at, id): deliveries share seconds, so time alone would skip rows.
  defp encode_cursor(%Delivery{inserted_at: at, id: id}),
    do: Base.url_encode64("#{DateTime.to_unix(at)}|#{id}", padding: false)

  defp decode_cursor(nil), do: {:ok, nil}

  defp decode_cursor(value) when is_binary(value) and byte_size(value) <= 80 do
    with {:ok, raw} <- Base.url_decode64(value, padding: false),
         [unix, id] <- String.split(raw, "|"),
         {unix, ""} <- Integer.parse(unix),
         {:ok, at} <- DateTime.from_unix(unix),
         {:ok, id} <- Ecto.UUID.cast(id) do
      {:ok, {at, id}}
    else
      _ -> {:error, {:validation, "cursor", "Use the cursor from the previous page."}}
    end
  end

  defp decode_cursor(_value),
    do: {:error, {:validation, "cursor", "Use the cursor from the previous page."}}

  defp before_filter(nil), do: dynamic(true)

  defp before_filter({at, id}) do
    {:ok, id} = Ecto.UUID.dump(id)
    dynamic([d], fragment("(?, ?) < (?, ?)", d.inserted_at, d.id, ^at, ^id))
  end

  defp state_filter(state) when state in ["pending", "delivered", "failed"],
    do: dynamic([d], d.state == ^state)

  defp state_filter(_state), do: dynamic(true)

  ## URL safety

  @doc """
  Accepts only absolute HTTPS URLs to public hosts. Plain HTTP and private
  addresses are refused unless `:allow_insecure_urls` is configured (dev/test).
  """
  def validate_url(url) do
    insecure? = config(:allow_insecure_urls, false)

    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, userinfo: userinfo}}
      when is_binary(host) and host != "" ->
        cond do
          not is_nil(userinfo) -> {:error, "must not contain a user name or password"}
          scheme not in ["https", "http"] -> {:error, "must be an https URL"}
          scheme == "http" and not insecure? -> {:error, "must use https"}
          not insecure? and private_host?(host) -> {:error, "must be a public host"}
          true -> :ok
        end

      _ ->
        {:error, "must be an absolute https URL"}
    end
  end

  @doc "True for localhost and loopback, private, link-local or unresolvable addresses."
  def private_host?(host) do
    charlist = String.to_charlist(host)

    addresses =
      case :inet.parse_address(charlist) do
        {:ok, ip} -> [ip]
        {:error, _} -> resolve(charlist)
      end

    addresses == [] or host == "localhost" or Enum.any?(addresses, &private_ip?/1)
  end

  defp resolve(host) do
    for family <- [:inet, :inet6],
        {:ok, ips} <- [:inet.getaddrs(host, family)],
        ip <- ips,
        do: ip
  end

  defp private_ip?({10, _, _, _}), do: true
  defp private_ip?({127, _, _, _}), do: true
  defp private_ip?({0, _, _, _}), do: true
  defp private_ip?({169, 254, _, _}), do: true
  defp private_ip?({172, b, _, _}) when b in 16..31, do: true
  defp private_ip?({192, 168, _, _}), do: true
  defp private_ip?({100, b, _, _}) when b in 64..127, do: true
  defp private_ip?({192, 0, 0, _}), do: true
  defp private_ip?({192, 0, 2, _}), do: true
  defp private_ip?({192, 88, 99, _}), do: true
  defp private_ip?({198, b, _, _}) when b in 18..19, do: true
  defp private_ip?({198, 51, 100, _}), do: true
  defp private_ip?({203, 0, 113, _}), do: true
  defp private_ip?({a, _, _, _}) when a >= 224, do: true
  defp private_ip?({0, 0, 0, 0, 0, 0, 0, _}), do: true

  defp private_ip?({0, 0, 0, 0, 0, 0xFFFF, a, b}), do: private_ip?(embedded_v4(a, b))
  defp private_ip?({0x64, 0xFF9B, 0, 0, 0, 0, a, b}), do: private_ip?(embedded_v4(a, b))
  defp private_ip?({0x64, 0xFF9B, 1, _, _, _, _, _}), do: true
  defp private_ip?({0x2002, a, b, _, _, _, _, _}), do: private_ip?(embedded_v4(a, b))
  defp private_ip?({0x2001, second, _, _, _, _, _, _}) when second in 0..0x01FF, do: true
  defp private_ip?({0x2001, 0x0DB8, _, _, _, _, _, _}), do: true
  defp private_ip?({0x0100, 0, 0, 0, _, _, _, _}), do: true
  defp private_ip?({first, _, _, _, _, _, _, _}) when first in 0xFC00..0xFDFF, do: true
  defp private_ip?({first, _, _, _, _, _, _, _}) when first in 0xFE80..0xFEBF, do: true
  defp private_ip?({first, _, _, _, _, _, _, _}) when first in 0xFF00..0xFFFF, do: true
  defp private_ip?(_ip), do: false

  defp embedded_v4(a, b), do: {div(a, 256), rem(a, 256), div(b, 256), rem(b, 256)}

  def config(key, default),
    do: :thamani_dawa |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
end
