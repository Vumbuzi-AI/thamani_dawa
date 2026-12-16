defmodule ThamaniDawaWeb.NotificationFileController do
  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.Notifications

  def show(conn, %{"token" => token, "file_id" => file_id}) do
    case Notifications.fetch_file(token, file_id) do
      {:ok, file} ->
        conn
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_header("x-robots-tag", "noindex")
        |> send_download({:binary, file.body},
          filename: file.name,
          content_type: file.content_type
        )

      {:error, :expired} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(
          410,
          "This download link has expired. Ask the sender to send the email again."
        )

      {:error, _} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(404, "This download link is not valid.")
    end
  end
end
