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
    mac = :crypto.mac(:hmac, :sha256, secret, Integer.to_string(timestamp) <> "." <> body)
    "t=#{timestamp},v1=" <> Base.encode16(mac, case: :lower)
  end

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
      secret = "whsec_" <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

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

        {:ok, _job} = Oban.insert(Worker.new(%{"delivery_id" => delivery.id}))
        {:ok, public_delivery(Repo.preload(delivery, :endpoint))}
      end)
    else
      _ -> {:error, :not_found}
    end
  end

  def public_endpoint(%Endpoint{} = endpoint) do
    %{
      "id" => endpoint.id,
      "url" => endpoint.url,
      "event_types" => endpoint.event_types,
      "active" => endpoint.active,
      "disabled_reason" => endpoint.disabled_reason,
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
      {:ok, %URI{scheme: scheme, host: host}} when is_binary(host) and host != "" ->
        cond do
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
  defp private_ip?({0, 0, 0, 0, 0, 0, 0, _}), do: true

  defp private_ip?({0, 0, 0, 0, 0, 0xFFFF, a, b}),
    do: private_ip?({div(a, 256), rem(a, 256), div(b, 256), rem(b, 256)})

  defp private_ip?({first, _, _, _, _, _, _, _}) when first in 0xFC00..0xFDFF, do: true
  defp private_ip?({first, _, _, _, _, _, _, _}) when first in 0xFE80..0xFEBF, do: true
  defp private_ip?(_ip), do: false

  def config(key, default),
    do: :thamani_dawa |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
end
