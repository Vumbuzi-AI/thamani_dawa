defmodule ThamaniDawaWeb.DistributorPartnerImportLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Partners.{Import, Job, ManifestCSV}
  alias ThamaniDawa.{Repo, Sites.Site}

  @path "/distributor/orders/import"
  @max_bytes 1_048_576

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    site =
      scope.current_site_id &&
        Repo.get_by(Site,
          id: scope.current_site_id,
          organization_id: scope.organization_id,
          is_active: true
        )

    integration = site && Import.browser_integration(scope.organization_id, site.id)

    {:ok,
     socket
     |> assign(
       page_title: "Import orders",
       integration: integration,
       site: site,
       csv: nil,
       rows: [],
       job: nil,
       error: nil
     )
     |> allow_upload(:manifest, accept: ~w(.csv), max_entries: 1, max_file_size: @max_bytes)}
  end

  @impl true
  def handle_params(%{"job" => id}, _uri, %{assigns: %{integration: integration}} = socket)
      when not is_nil(integration) do
    {:noreply, load_job(socket, id)}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def handle_event("select-file", _params, socket),
    do: {:noreply, assign(socket, csv: nil, rows: [], job: nil, error: nil)}

  def handle_event(
        "preview",
        _params,
        %{assigns: %{integration: integration, site: site}} = socket
      )
      when not is_nil(integration) do
    files =
      consume_uploaded_entries(socket, :manifest, fn %{path: path}, _entry ->
        {:ok, File.read!(path)}
      end)

    case files do
      [csv] ->
        with {:ok, entries} <-
               Import.entries(%{"csv" => csv, "mode" => "validate", "ship_from_gln" => site.gln}),
             {:ok, rows} <- Import.preview(integration, site, entries) do
          {:noreply, assign(socket, csv: csv, rows: rows, error: nil)}
        else
          {:error, reason} -> {:noreply, assign(socket, error: message(reason))}
        end

      _ ->
        {:noreply, assign(socket, error: "Choose a CSV file to preview.")}
    end
  end

  def handle_event(
        "submit",
        _params,
        %{assigns: %{integration: initial, site: site, csv: csv}} = socket
      )
      when not is_nil(initial) and is_binary(csv) do
    scope = socket.assigns.current_scope
    integration = Import.browser_integration(scope.organization_id, site.id)
    params = %{"mode" => "submit", "csv" => csv, "ship_from_gln" => site.gln}
    key = "browser-" <> (:sha256 |> :crypto.hash(csv) |> Base.url_encode64(padding: false))

    case integration && Import.create(integration, key, params) do
      {:ok, {202, %{"data" => %{"id" => id}}, _location}} ->
        {:noreply,
         socket
         |> assign(csv: nil, error: nil)
         |> push_patch(to: @path <> "?" <> URI.encode_query(%{job: id}))}

      {:error, reason} ->
        {:noreply, assign(socket, error: message(reason))}

      nil ->
        {:noreply, assign(socket, error: "CSV import is no longer enabled for this site.")}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:refresh_job, id}, %{assigns: %{job: %{id: id}}} = socket),
    do: {:noreply, load_job(socket, id)}

  def handle_info({:refresh_job, _id}, socket), do: {:noreply, socket}

  defp load_job(%{assigns: %{integration: integration, site: site}} = socket, id) do
    case Job.fetch(integration, id) do
      {:ok, %{kind: "import_submit", site_id: site_id} = job} when site_id == site.id ->
        if connected?(socket) and job.state == "queued",
          do: Process.send_after(self(), {:refresh_job, id}, 2_000)

        rows =
          job.id
          |> Import.results()
          |> Enum.map(&(&1.data || Import.result_data(&1.entry, &1.state, nil)))

        assign(socket, job: job, rows: rows, error: nil)

      _ ->
        assign(socket, job: nil, rows: [], error: "Import job not found at this site.")
    end
  end

  defp message({:validation, _field, message}), do: message
  defp message(:too_large), do: "The manifest exceeds the import limit."
  defp message(:forbidden), do: "CSV import is unavailable with this site's grants."

  defp message({:rate_limited, seconds}),
    do: "The site reached its write limit. Try again in #{seconds} seconds."

  defp message(_reason), do: "The import could not be accepted."

  defp csv_href(rows) do
    file = rows |> ManifestCSV.result_csv() |> IO.iodata_to_binary() |> Base.encode64()
    "data:text/csv;base64," <> file
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/orders"
      crumb="Import orders"
    >
      <section id="distributor-partner-import" class="td-recipe td-list-page space-y-5">
        <.td_page_header
          title="Import orders"
          subtitle="Preview a CSV of serialized items before preparing shipments."
        />
        <p :if={is_nil(@integration)} role="status">
          CSV import is unavailable for your selected site.
        </p>
        <form
          :if={@integration}
          id="partner-manifest-upload"
          class="flex flex-wrap items-end gap-3"
          phx-change="select-file"
          phx-submit="preview"
        >
          <div>
            <label for={@uploads.manifest.ref} class="block text-sm font-medium">Manifest CSV</label>
            <.live_file_input upload={@uploads.manifest} />
            <p :for={error <- upload_errors(@uploads.manifest)} role="alert">Upload error: {error}</p>
            <p
              :for={entry <- @uploads.manifest.entries}
              :if={upload_errors(@uploads.manifest, entry) != []}
              role="alert"
            >
              Choose a CSV under 1 MB.
            </p>
          </div>
          <.td_button label="Preview" type="submit" variant="primary" />
        </form>
        <p :if={@error} role="alert">{@error}</p>
        <div :if={@csv || @job} class="flex flex-wrap items-center justify-between gap-3">
          <p :if={@csv} id="partner-import-preview-status" role="status">
            {number(Enum.count(@rows, &(&1["state"] == "ready")))} ready, {number(
              Enum.count(
                @rows,
                &(&1["state"] == "held")
              )
            )} held
          </p>
          <p :if={@job} role="status">Import status: {String.replace(@job.state, "_", " ")}</p>
          <.td_button
            :if={@csv}
            id="submit-partner-manifest"
            label="Submit ready shipments"
            phx-click="submit"
            variant="primary"
          />
          <a
            :if={@job && @job.state != "queued"}
            id="download-partner-manifest-results"
            href={csv_href(@rows)}
            download={"manifest-results-#{Date.to_iso8601(DateTime.to_date(@job.inserted_at))}.csv"}
            class="underline"
          >
            Download results
          </a>
        </div>
        <div :if={@rows != []} class="overflow-x-auto">
          <table id="partner-manifest-results" class="td-rows">
            <thead>
              <tr>
                <th scope="col">Row</th><th scope="col">Order</th><th scope="col">Shipment</th><th scope="col">
                  Status
                </th><th scope="col">Details</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @rows}>
                <td>{row["row"]}</td><td>{row["external_order_id"]}</td>
                <td>{row["external_shipment_id"]}</td><td>{row["state"]}</td>
                <td class="is-wrap">{details(row)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.distributor_shell>
    """
  end

  defp details(%{"error" => %{"rows" => rows}}),
    do: Enum.map_join(rows, " ", &"Row #{&1["row"]}: #{&1["message"]}")

  defp details(%{"error" => %{"fields" => fields}}),
    do: Enum.map_join(fields, " ", fn {field, value} -> "#{field}: #{value}" end)

  defp details(%{"error" => %{"code" => code}}), do: String.replace(code, "_", " ")

  defp details(%{"parcels" => parcels}),
    do: Enum.map_join(parcels, ", ", &"#{&1["external_parcel_id"]}: #{&1["sscc"] || &1["state"]}")

  defp details(_row), do: ""
end
