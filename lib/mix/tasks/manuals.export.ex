defmodule Mix.Tasks.Manuals.Export do
  @shortdoc "Exports current user manuals as PDFs for offline use"
  use Mix.Task

  @impl true
  def run(_args) do
    Mix.Task.run("compile")
    File.mkdir_p!("output/pdf")

    for portal <- [:manufacturer, :distributor, :headquarters] do
      case ThamaniDawaWeb.UserManualPdf.render(portal) do
        {:ok, pdf} ->
          path = "output/pdf/thamani-dawa-#{portal}-manual.pdf"
          File.write!(path, pdf)
          Mix.shell().info(path)

        {:error, reason} ->
          Mix.raise("Manual PDF generation failed: #{inspect(reason)}")
      end
    end
  end
end
