defmodule ThamaniDawaWeb.Partner.V1.Gs1Controller do
  @moduledoc "GS1 Kenya directory and contract manufacturers, through the organization's GS1 account."
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2, require_key: 2]

  alias ThamaniDawa.Partners.Gs1Passthrough, as: Gs1
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "gs1:read" when action in [:search_glns, :member_glns, :gcp]

  plug :require_grant,
       "contract_manufacturers:read"
       when action in [:contract_manufacturers, :contract_manufacturer]

  plug :require_grant,
       "contract_manufacturers:write"
       when action in [:create_contract_manufacturer, :create_contract_site]

  plug :require_key, [] when action in [:create_contract_manufacturer, :create_contract_site]
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def search_glns(conn, params),
    do: respond(conn, Gs1.search_glns(integration(conn), params["q"]))

  def member_glns(conn, _params), do: respond(conn, Gs1.member_glns(integration(conn)))
  def gcp(conn, %{"gcp" => gcp}), do: respond(conn, Gs1.lookup_gcp(integration(conn), gcp))

  def contract_manufacturers(conn, _params),
    do: respond(conn, Gs1.list_contract_manufacturers(integration(conn)))

  def contract_manufacturer(conn, %{"id" => id}),
    do: respond(conn, Gs1.fetch_contract_manufacturer(integration(conn), id))

  def create_contract_manufacturer(conn, _params),
    do:
      respond(conn, Gs1.register_contract_manufacturer(integration(conn), conn.body_params), 201)

  def create_contract_site(conn, %{"id" => id}),
    do: respond(conn, Gs1.add_contract_site(integration(conn), id, conn.body_params), 201)

  defp integration(conn), do: conn.assigns.partner_integration

  defp respond(conn, result, status \\ 200)
  defp respond(conn, {:ok, data}, status), do: conn |> put_status(status) |> json(%{data: data})
  defp respond(conn, {:error, reason}, _status), do: ErrorJSON.send(conn, reason)
end
