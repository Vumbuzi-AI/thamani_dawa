defmodule ThamaniDawaWeb.Partner.V1.JobController do
  use ThamaniDawaWeb, :controller
  use ThamaniDawaWeb.Partner.V1.Mode

  import ThamaniDawaWeb.Plugs.PartnerApiAuth, only: [require_grant: 2]

  alias ThamaniDawa.Partners.{Import, Job, ManifestCSV, ManufacturerFulfilment}
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  plug :require_grant, "jobs:read"
  plug ThamaniDawaWeb.Plugs.PartnerContract

  def show(conn, %{"id" => id}) do
    case Job.fetch(conn.assigns.partner_integration, id) do
      {:ok, job} -> json(conn, %{data: job_public(job)})
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  defp job_public(%Job{kind: kind} = job) when kind in ["serial_batch", "shipper", "pallet"],
    do: ManufacturerFulfilment.job_data(job)

  defp job_public(job), do: Job.public(job)

  def results(conn, %{"id" => id} = params) do
    with {:ok, job} <- Job.fetch(conn.assigns.partner_integration, id),
         {:ok, offset} <- offset(params["cursor"]) do
      render_results(conn, job, offset, params["format"])
    else
      {:error, reason} -> ErrorJSON.send(conn, reason)
    end
  end

  defp render_results(conn, %Job{kind: "import_" <> _mode} = job, _offset, "csv") do
    rows = job.id |> Import.results() |> Enum.map(&import_row/1)
    filename = "manifest-results-#{Date.to_iso8601(DateTime.to_date(job.inserted_at))}.csv"

    conn
    |> put_resp_content_type("text/csv")
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{filename}"))
    |> send_resp(200, ManifestCSV.result_csv(rows))
  end

  defp render_results(conn, %Job{kind: "import_" <> _mode} = job, offset, _format) do
    rows = Import.results(job.id, offset, 101)
    page = Enum.take(rows, 100)
    next_cursor = if length(rows) > 100, do: Integer.to_string(List.last(page).ordinal)
    json(conn, %{data: Enum.map(page, &import_row/1), next_cursor: next_cursor})
  end

  defp render_results(conn, %Job{kind: kind} = job, 0, _format)
       when kind in ["serial_batch", "shipper", "pallet"] do
    json(conn, %{data: [job_public(job)], next_cursor: nil})
  end

  defp render_results(conn, job, offset, _format) do
    rows = get_in(job.result || %{}, ["parcels"]) || []
    page = Enum.slice(rows, offset, 101)
    next_cursor = if length(page) > 100, do: Integer.to_string(offset + 100)
    json(conn, %{data: Enum.take(page, 100), next_cursor: next_cursor})
  end

  defp import_row(row), do: row.data || Import.result_data(row.entry, row.state, nil)

  defp offset(nil), do: {:ok, 0}

  defp offset(cursor) when is_binary(cursor) and byte_size(cursor) <= 10 do
    case Integer.parse(cursor) do
      {value, ""} when value >= 0 -> {:ok, value}
      _ -> {:error, {:validation, "cursor", "Provide the cursor from the previous page."}}
    end
  end

  defp offset(_cursor),
    do: {:error, {:validation, "cursor", "Provide the cursor from the previous page."}}
end
