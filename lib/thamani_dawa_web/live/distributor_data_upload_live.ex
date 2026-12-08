defmodule ThamaniDawaWeb.DistributorDataUploadLive do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.DataUpload

  @impl true
  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    {:ok,
     socket
     |> assign(
       page_title: "GS1 data upload",
       inventory: DataUpload.inventory(organization_id),
       csv_rows: nil,
       csv_name: nil,
       errors: [],
       result: nil,
       syncing: nil
     )
     |> allow_upload(:data_file, accept: ~w(.csv), max_entries: 1, max_file_size: 10_000_000)}
  end

  @impl true
  def handle_event("validate-file", _params, socket), do: {:noreply, socket}

  def handle_event("preview-file", _params, socket) do
    uploaded =
      consume_uploaded_entries(socket, :data_file, fn %{path: path}, entry ->
        {:ok, {entry.client_name, File.read!(path)}}
      end)

    case uploaded do
      [{name, csv}] ->
        case DataUpload.parse_csv(csv) do
          {:ok, rows} ->
            {:noreply, assign(socket, csv_rows: rows, csv_name: name, errors: [], result: nil)}

          {:error, errors} ->
            {:noreply, assign(socket, csv_rows: nil, csv_name: nil, errors: errors)}
        end

      _ ->
        {:noreply, assign(socket, errors: ["Choose a CSV file to preview."])}
    end
  end

  def handle_event("sync-inventory", _params, %{assigns: %{syncing: nil}} = socket) do
    organization_id = socket.assigns.current_scope.organization_id

    {:noreply,
     socket
     |> assign(syncing: :inventory, errors: [], result: nil)
     |> start_async(:data_upload, fn -> DataUpload.sync_inventory(organization_id) end)}
  end

  def handle_event(
        "submit-file",
        _params,
        %{assigns: %{syncing: nil, csv_rows: [_ | _] = rows}} = socket
      ) do
    organization_id = socket.assigns.current_scope.organization_id

    {:noreply,
     socket
     |> assign(syncing: :file, errors: [], result: nil)
     |> start_async(:data_upload, fn -> DataUpload.sync_csv(organization_id, rows) end)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:data_upload, {:ok, {:ok, result}}, socket) do
    {:noreply,
     socket
     |> assign(syncing: nil, result: result, csv_rows: nil, csv_name: nil)
     |> put_flash(:info, "Data uploaded to GS1 successfully.")}
  end

  def handle_async(:data_upload, {:ok, {:error, reason}}, socket),
    do: {:noreply, assign(socket, syncing: nil, errors: [error_message(reason)])}

  def handle_async(:data_upload, {:exit, _reason}, socket),
    do:
      {:noreply,
       assign(socket,
         syncing: nil,
         errors: ["The upload stopped unexpectedly. Please try again."]
       )}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/data-upload"
      crumb="GS1 data upload"
    >
      <main id="distributor-data-upload" class="td-recipe td-list-page space-y-6">
        <.td_page_header
          title="GS1 data upload"
          subtitle="Publish identifiers you already hold. This does not generate serials or use your serialisation balance."
        />

        <section class="grid gap-4 sm:grid-cols-3" aria-label="Inventory ready to synchronize">
          <.summary_card id="upload-gtin-count" label="GTINs" count={@inventory.gtins} icon="barcode" />
          <.summary_card
            id="upload-batch-count"
            label="Batches"
            count={@inventory.batches}
            icon="stack-simple"
          />
          <.summary_card
            id="upload-serial-count"
            label="Serials"
            count={@inventory.serials}
            icon="hash"
          />
        </section>

        <div
          :if={@inventory.incomplete > 0}
          id="data-upload-incomplete-stock"
          class="rounded-xl border border-amber-200 bg-amber-50 p-4 text-sm text-amber-900"
        >
          <span class="font-bold">
            {@inventory.incomplete} stock batch{if @inventory.incomplete != 1, do: "es"} {if @inventory.incomplete ==
                                                                                               1,
                                                                                             do:
                                                                                               "needs",
                                                                                             else:
                                                                                               "need"} attention.
          </span>
          Add the missing GTIN, batch number, production date or expiry date before synchronizing.
        </div>

        <section class="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm sm:p-6">
          <div class="flex flex-wrap items-start justify-between gap-4">
            <div class="max-w-2xl">
              <p class="text-xs font-bold uppercase tracking-[0.16em] text-emerald-700">
                Current stock
              </p>
              <h2 class="mt-1 text-xl font-bold text-slate-950">
                Synchronize Thamani Dawa inventory
              </h2>
              <p class="mt-2 text-sm leading-6 text-slate-600">
                Sends GTINs first, then batches and their serials. Records already present at GS1 are safely skipped.
              </p>
            </div>
            <.td_button
              id="sync-distributor-inventory"
              label={if(@syncing == :inventory, do: "Synchronizing…", else: "Synchronize inventory")}
              variant="primary"
              phx-click="sync-inventory"
              disabled={not is_nil(@syncing) or @inventory.batches == 0}
            />
          </div>
        </section>

        <section class="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm sm:p-6">
          <div class="flex flex-wrap items-start justify-between gap-4">
            <div class="max-w-2xl">
              <p class="text-xs font-bold uppercase tracking-[0.16em] text-violet-700">Spreadsheet</p>
              <h2 class="mt-1 text-xl font-bold text-slate-950">Upload distributor data</h2>
              <p class="mt-2 text-sm leading-6 text-slate-600">
                Use one row per serial. Leave serial and SSCC blank for batch-only data. Dates use YYYY-MM-DD.
              </p>
            </div>
            <a
              id="download-data-upload-template"
              href={template_href()}
              download="distributor-data-upload.csv"
              class="inline-flex items-center gap-2 rounded-xl border border-violet-200 bg-violet-50 px-4 py-2 text-sm font-bold text-violet-800 transition hover:bg-violet-100"
            >
              <.icon name="hero-arrow-down-tray" class="size-4" /> Download template
            </a>
          </div>

          <form
            id="distributor-data-upload-form"
            phx-change="validate-file"
            phx-submit="preview-file"
            class="mt-5 flex flex-wrap items-end gap-3"
          >
            <div class="min-w-64 flex-1">
              <label
                for={@uploads.data_file.ref}
                class="mb-2 block text-sm font-semibold text-slate-800"
              >
                CSV file
              </label>
              <.live_file_input
                upload={@uploads.data_file}
                class="block w-full rounded-xl border border-slate-200 text-sm file:mr-3 file:border-0 file:bg-slate-100 file:px-4 file:py-3 file:font-semibold"
              />
            </div>
            <.td_button
              id="preview-data-upload"
              type="submit"
              label="Preview file"
              variant="secondary"
            />
          </form>

          <p :for={error <- upload_errors(@uploads.data_file)} class="mt-3 text-sm text-red-700">
            {upload_error(error)}
          </p>
        </section>

        <section
          :if={@csv_rows}
          id="data-upload-preview"
          class="overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-sm"
        >
          <div class="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200 p-5">
            <div>
              <h2 class="font-bold text-slate-950">Ready to upload</h2>
              <p class="text-sm text-slate-600">{@csv_name} · {length(@csv_rows)} rows</p>
            </div>
            <.td_button
              id="submit-data-upload"
              label={if(@syncing == :file, do: "Uploading…", else: "Upload to GS1")}
              variant="primary"
              phx-click="submit-file"
              disabled={not is_nil(@syncing)}
            />
          </div>
          <div class="max-h-80 overflow-auto">
            <table class="min-w-full text-left text-sm">
              <thead class="sticky top-0 bg-slate-50 text-slate-600">
                <tr>
                  <th class="px-5 py-3">GTIN</th><th>Batch</th><th>Expiry</th><th>Serial</th><th>
                    SSCC
                  </th>
                </tr>
              </thead>
              <tbody class="divide-y divide-slate-100">
                <tr :for={row <- Enum.take(@csv_rows, 200)}>
                  <td class="px-5 py-3 font-medium">{row["gtin"]}</td><td>{row["batch"]}</td>
                  <td>{row["expiry_date"]}</td><td>{row["serial"] || "—"}</td><td>
                    {row["sscc"] || "—"}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>

        <div
          :if={@errors != []}
          id="data-upload-errors"
          role="alert"
          class="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-800"
        >
          <p class="font-bold">The data could not be uploaded</p>
          <ul class="mt-2 list-disc space-y-1 pl-5">
            <li :for={error <- @errors}>{error}</li>
          </ul>
        </div>

        <div
          :if={@result}
          id="data-upload-success"
          role="status"
          class="rounded-xl border border-emerald-200 bg-emerald-50 p-4 text-sm text-emerald-900"
        >
          <p class="font-bold">GS1 data upload completed</p>
          <p class="mt-1">GTINs, batches and serials were processed in dependency order.</p>
        </div>
      </main>
    </Layouts.distributor_shell>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :count, :integer, required: true
  attr :icon, :string, required: true

  defp summary_card(assigns) do
    ~H"""
    <article id={@id} class="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
      <div class="flex items-center justify-between">
        <p class="text-sm font-semibold text-slate-600">{@label}</p>
        <span class="grid size-9 place-items-center rounded-xl bg-emerald-50 text-emerald-700"><.td_icon name={
          @icon
        } /></span>
      </div>
      <p class="mt-3 text-3xl font-black tracking-tight text-slate-950">{@count}</p>
    </article>
    """
  end

  defp template_href,
    do:
      "data:text/csv;base64," <>
        (DataUpload.template() |> IO.iodata_to_binary() |> Base.encode64())

  defp upload_error(:too_large), do: "Choose a CSV file smaller than 10 MB."
  defp upload_error(:not_accepted), do: "Only CSV files are accepted."
  defp upload_error(_error), do: "The file could not be uploaded."

  defp error_message(:unconfigured),
    do: "Add the organization's GS1 API key in Organization settings first."

  defp error_message(:unauthorized), do: "GS1 rejected the organization's API key."
  defp error_message(:forbidden), do: "The GS1 API key does not have Data upload approval."
  defp error_message({:invalid, body}), do: body_message(body)
  defp error_message(_reason), do: "GS1 could not process the data. Please try again."

  defp body_message(%{"result" => message}) when is_binary(message), do: message
  defp body_message(%{"errors" => errors}) when is_list(errors), do: Enum.join(errors, " ")
  defp body_message(_body), do: "GS1 rejected one or more records. Review the data and try again."
end
