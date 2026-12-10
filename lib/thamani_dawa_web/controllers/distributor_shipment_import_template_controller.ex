defmodule ThamaniDawaWeb.DistributorShipmentImportTemplateController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Distributor.ShipmentImport

  def show(conn, params) do
    {format, filename} =
      case params["format"] do
        "simple" -> {:simple, "shipment-import-simple-template.csv"}
        _ -> {:full, "shipment-import-template.csv"}
      end

    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header(
      "content-disposition",
      ~s(attachment; filename="#{filename}")
    )
    |> send_resp(200, ShipmentImport.template(format))
  end
end
