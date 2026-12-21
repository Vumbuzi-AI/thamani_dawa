defmodule ThamaniDawaWeb.Partner.V1.WebhookController do
  @moduledoc """
  Webhook endpoint management. Creating an endpoint takes an Idempotency-Key;
  a replay returns the endpoint without its secret, which is shown once.
  """

  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2, require_key: 2]

  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "webhooks:manage"
  plug :require_key when action == :create
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def index(conn, _params) do
    endpoints = Webhooks.list_endpoints(conn.assigns.partner_integration)
    json(conn, %{data: Enum.map(endpoints, &Webhooks.public_endpoint/1)})
  end

  def show(conn, %{"id" => id}) do
    case Webhooks.fetch_endpoint(conn.assigns.partner_integration, id) do
      {:ok, endpoint} -> json(conn, %{data: Webhooks.public_endpoint(endpoint)})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def create(conn, _params) do
    integration = conn.assigns.partner_integration
    attrs = Map.take(conn.body_params, ["url", "event_types", "active"])

    result =
      ThamaniDawa.Partners.Idempotency.execute_for_integration(
        integration,
        "webhook.create",
        conn.assigns.partner_idempotency_key,
        attrs,
        fn -> create_endpoint(integration, attrs) end,
        &Map.update!(&1, "data", fn data -> Map.delete(data, "secret") end)
      )

    case result do
      {:ok, {status, body, location}} ->
        conn
        |> put_resp_header("location", location)
        |> put_status(status)
        |> json(body)

      {:error, reason} ->
        ErrorJSON.send(conn, reason)
    end
  end

  defp create_endpoint(integration, attrs) do
    case Webhooks.create_endpoint(integration, attrs) do
      {:ok, endpoint, secret} ->
        {:ok, 201, %{"data" => Map.put(Webhooks.public_endpoint(endpoint), "secret", secret)},
         "/partner/v1/webhooks/" <> endpoint.id}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def update(conn, %{"id" => id}) do
    with {:ok, endpoint} <- Webhooks.fetch_endpoint(conn.assigns.partner_integration, id),
         {:ok, attrs} <- update_params(conn.body_params),
         {:ok, endpoint} <- Webhooks.update_endpoint(endpoint, attrs) do
      json(conn, %{data: Webhooks.public_endpoint(endpoint)})
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def rotate_secret(conn, %{"id" => id}) do
    with {:ok, endpoint} <- Webhooks.fetch_endpoint(conn.assigns.partner_integration, id),
         {:ok, hours} <- overlap_hours(conn.body_params),
         {:ok, endpoint, secret} <- Webhooks.rotate_secret(endpoint, hours) do
      json(conn, %{data: Map.put(Webhooks.public_endpoint(endpoint), "secret", secret)})
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  defp overlap_hours(%{"overlap_hours" => hours}) when is_integer(hours) and hours in 0..168,
    do: {:ok, hours}

  defp overlap_hours(%{"overlap_hours" => _hours}),
    do: {:error, {:validation, "overlap_hours", "Use a whole number of hours from 0 to 168."}}

  defp overlap_hours(_params), do: {:ok, 24}

  @doc "Queues a signed `webhook.test` delivery to one active endpoint."
  def test(conn, %{"id" => id}) do
    with {:ok, endpoint} <- Webhooks.fetch_endpoint(conn.assigns.partner_integration, id),
         {:ok, delivery} <- send_test(endpoint) do
      conn |> put_status(202) |> json(%{data: Webhooks.public_delivery(delivery)})
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  defp send_test(endpoint) do
    case Webhooks.send_test(endpoint) do
      {:error, :endpoint_paused} -> {:error, {:state_conflict, :endpoint_paused}}
      result -> result
    end
  end

  def delete(conn, %{"id" => id}) do
    case Webhooks.delete_endpoint(conn.assigns.partner_integration, id) do
      {:ok, _endpoint} -> send_resp(conn, 204, "")
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def deliveries(conn, params) do
    case Webhooks.list_deliveries(conn.assigns.partner_integration, params) do
      {:ok, page} -> json(conn, page)
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def redeliver(conn, %{"id" => id}) do
    case Webhooks.redeliver(conn.assigns.partner_integration, id) do
      {:ok, delivery} -> conn |> put_status(202) |> json(%{data: delivery})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  defp update_params(params) do
    attrs = Map.take(params, ["url", "event_types", "active"])

    cond do
      attrs == %{} ->
        {:error, {:validation, "body", "Send url, event_types or active."}}

      Map.has_key?(attrs, "active") and not is_boolean(attrs["active"]) ->
        {:error, {:validation, "active", "Send true or false."}}

      true ->
        {:ok, attrs}
    end
  end
end
