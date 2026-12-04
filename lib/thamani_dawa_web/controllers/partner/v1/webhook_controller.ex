defmodule ThamaniDawaWeb.Partner.V1.WebhookController do
  @moduledoc """
  Webhook endpoint management. These POSTs do not take an Idempotency-Key:
  creating an endpoint twice is visible and harmless (delete the extra one),
  and redelivery is idempotent for receivers that deduplicate on the event id.
  """

  use ThamaniDawaWeb, :controller

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2]

  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "webhooks:manage"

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

    case Webhooks.create_endpoint(integration, Map.take(conn.body_params, ["url", "event_types"])) do
      {:ok, endpoint, secret} ->
        conn
        |> put_resp_header("location", "/partner/v1/webhooks/" <> endpoint.id)
        |> put_status(201)
        |> json(%{data: Map.put(Webhooks.public_endpoint(endpoint), "secret", secret)})

      {:error, reason} ->
        ErrorJSON.send(conn, reason)
    end
  end

  def update(conn, %{"id" => id}) do
    with {:ok, endpoint} <- Webhooks.fetch_endpoint(conn.assigns.partner_integration, id),
         {:ok, active} <- active_param(conn.body_params),
         {:ok, endpoint} <- Webhooks.set_endpoint_active(endpoint, active) do
      json(conn, %{data: Webhooks.public_endpoint(endpoint)})
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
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

  defp active_param(%{"active" => active}) when is_boolean(active), do: {:ok, active}
  defp active_param(_params), do: {:error, {:validation, "active", "Send true or false."}}
end
