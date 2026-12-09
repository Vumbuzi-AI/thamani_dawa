defmodule ThamaniDawaWeb.DistributorShipmentImportTemplateController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Distributor.ShipmentImport

  def show(conn, _params) do
    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header(
      "content-disposition",
      ~s(attachment; filename="shipment-import-template.csv")
    )
    |> send_resp(200, ShipmentImport.template())
  end
end
