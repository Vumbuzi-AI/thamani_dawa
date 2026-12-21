defmodule ThamaniDawaWeb.UserManualPdfController do
  use ThamaniDawaWeb, :controller

  require Logger

  def manufacturer(conn, _params), do: download(conn, :manufacturer)
  def distributor(conn, _params), do: download(conn, :distributor)
  def headquarters(conn, _params), do: download(conn, :headquarters)

  defp download(conn, portal) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    case ThamaniDawaWeb.UserManualPdf.render(portal) do
      {:ok, pdf} ->
        send_download(conn, {:binary, pdf},
          filename: "thamani-dawa-#{portal}-manual.pdf",
          content_type: "application/pdf"
        )

      {:error, reason} ->
        Logger.error("Manual PDF generation failed: #{inspect(reason)}")

        conn
        |> put_status(:service_unavailable)
        |> text("The manual PDF could not be generated. Please try again shortly.")
    end
  end
end
