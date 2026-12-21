defmodule ThamaniDawaWeb.Partner.V1.SerialBatchController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2, require_key: 2]

  alias ThamaniDawa.Partners.ManufacturerFulfilment
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "serial_batches:write" when action == :create
  plug :require_grant, "serial_batches:read" when action in [:show, :serials]
  plug :require_key when action == :create
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def create(conn, _params) do
    case ManufacturerFulfilment.create_serial_batch(
           conn.assigns.partner_integration,
           conn.assigns.partner_idempotency_key,
           conn.body_params
         ) do
      {:ok, {status, body, location}} ->
        conn |> put_resp_header("location", location) |> put_status(status) |> json(body)

      {:error, reason} ->
        ErrorJSON.send(conn, reason)
    end
  end

  def show(conn, %{"id" => id}) do
    case ManufacturerFulfilment.fetch_serial_batch(conn.assigns.partner_integration, id) do
      {:ok, job} -> json(conn, %{data: ManufacturerFulfilment.job_data(job)})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  def serials(conn, %{"id" => id} = params) do
    with {:ok, job} <-
           ManufacturerFulfilment.fetch_serial_batch(conn.assigns.partner_integration, id),
         {:ok, page} <- ManufacturerFulfilment.serial_page(job, params["cursor"]) do
      json(conn, page)
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end
end
