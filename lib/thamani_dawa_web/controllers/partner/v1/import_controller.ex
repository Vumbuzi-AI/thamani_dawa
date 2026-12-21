defmodule ThamaniDawaWeb.Partner.V1.ImportController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2, require_key: 2]

  alias ThamaniDawa.Partners.Import
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "imports:write"
  plug :require_key
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def create(conn, _params) do
    case Import.create(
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
end
