defmodule ThamaniDawaWeb.Partner.V1.DirectoryController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2]

  alias ThamaniDawa.Partners.Directory
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "locations:read" when action == :locations
  plug :require_grant, "products:read" when action in [:products, :product]
  plug :require_grant, "gs1:read" when action in [:gtin, :gln, :parse, :balance]
  plug :require_grant, "logistic_units:read" when action == :sscc
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def me(conn, _params), do: json(conn, %{data: Directory.me(conn.assigns.partner_integration)})

  def locations(conn, _params),
    do: json(conn, %{data: Directory.list_locations(conn.assigns.partner_integration)})

  def products(conn, params),
    do: respond(conn, Directory.list_products(conn.assigns.partner_integration, params), :page)

  def product(conn, %{"gtin" => gtin}),
    do: respond(conn, Directory.fetch_product(conn.assigns.partner_integration, gtin))

  def gtin(conn, %{"gtin" => gtin}), do: respond(conn, Directory.lookup_gtin(gtin))
  def gln(conn, %{"gln" => gln}), do: respond(conn, Directory.lookup_gln(gln))

  def balance(conn, _params),
    do: respond(conn, Directory.serialisation_balance(conn.assigns.partner_integration))

  def sscc(conn, %{"sscc" => sscc}),
    do: respond(conn, Directory.sscc_contents(conn.assigns.partner_integration, sscc))

  def parse(conn, _params), do: respond(conn, Directory.parse_scan(conn.body_params))

  defp respond(conn, result, shape \\ :one)
  defp respond(conn, {:ok, page}, :page), do: json(conn, page)
  defp respond(conn, {:ok, data}, :one), do: json(conn, %{data: data})
  defp respond(conn, {:error, reason}, _shape), do: ErrorJSON.send(conn, reason)
end
