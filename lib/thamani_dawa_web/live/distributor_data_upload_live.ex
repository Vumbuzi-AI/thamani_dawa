defmodule ThamaniDawaWeb.DistributorDataUploadLive do
  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.DistributorUploadSsccLive.Components, only: [shipper_row: 1]

  alias ThamaniDawa.Distributor.{DataUpload, UploadContainers}

  @impl true
  def mount(_params, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    {:ok,
     socket
     |> assign(
       page_title: "GS1 data upload",
       inventory: DataUpload.inventory(organization_id),
       containers: UploadContainers.list(organization_id),
       csv_rows: nil,
       csv_name: nil,
       errors: [],
       result: nil,
       syncing: nil
     )
     |> allow_upload(:data_file, accept: ~w(.csv), max_entries: 1, max_file_size: 10_000_000)}
  end

  @impl true
  def handle_event("validate-file", _params, socket) do
    if socket.assigns.uploads.data_file.entries == [] do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> clear_flash()
       |> assign(csv_rows: nil, csv_name: nil, errors: [], result: nil)}
    end
  end

  def handle_event("preview-file", _params, socket) do
    uploaded =
      consume_uploaded_entries(socket, :data_file, fn %{path: path}, entry ->
        {:ok, {entry.client_name, File.read!(path)}}
      end)

    case uploaded do
      [{name, csv}] ->
        case DataUpload.parse_csv(csv) do
          {:ok, rows} ->
            {:noreply,
             socket
             |> assign(csv_rows: rows, csv_name: name, errors: [], result: nil)
             |> put_flash(
               :info,
               "#{name} is ready: #{length(rows)} row#{if length(rows) != 1, do: "s"}. Review and upload to GS1."
             )
             |> scroll_to("data-upload-preview")}

          {:error, errors} ->
            {:noreply,
             socket
             |> assign(csv_rows: nil, csv_name: nil, errors: errors, result: nil)
             |> scroll_to("data-upload-errors")}
        end

      _ ->
        {:noreply,
         socket
         |> assign(csv_rows: nil, csv_name: nil, errors: ["Choose a CSV file to preview."])
         |> scroll_to("data-upload-errors")}
    end
  end

  def handle_event(
        "sync-inventory",
        _params,
        %{assigns: %{syncing: nil, inventory: %{rows: []}}} = socket
      ) do
    {:noreply,
     assign(socket,
       errors: [
         "There is no eligible inventory to synchronize yet. Add stock with complete GTIN, batch, production and expiry details, or upload a CSV below."
       ],
       result: nil
     )}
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
    {kind, message} =
      cond do
        result.gtins == 0 ->
          {:warning, "Nothing was uploaded. See the skipped GTINs on the page."}

        result.skipped != [] ->
          {:info, "Uploaded to GS1, with some GTINs skipped."}

        true ->
          {:info, "Data uploaded to GS1 successfully."}
      end

    {:noreply,
     socket
     |> assign(syncing: nil, result: result, csv_rows: nil, csv_name: nil)
     |> put_flash(kind, message)
     |> scroll_to("data-upload-success")}
  end

  def handle_async(:data_upload, {:ok, {:error, reason}}, socket),
    do:
      {:noreply,
       socket
       |> assign(syncing: nil, errors: List.wrap(error_message(reason)))
       |> put_flash(:error, "GS1 did not accept the upload. See the details on the page.")
       |> scroll_to("data-upload-errors")}

  def handle_async(:data_upload, {:exit, _reason}, socket),
    do:
      {:noreply,
       socket
       |> assign(syncing: nil, errors: ["The upload stopped unexpectedly. Please try again."])
       |> put_flash(:error, "The upload stopped unexpectedly.")
       |> scroll_to("data-upload-errors")}

  defp scroll_to(socket, id), do: push_event(socket, "scroll-into-view", %{id: id})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/data-upload"
      crumb="GS1 data upload"
    >
      <main id="distributor-data-upload" class="td-recipe td-list-page">
        <.td_page_header
          title="GS1 data upload"
          subtitle="Publish identifiers you already hold. This does not generate serials or use your serialisation balance."
        />

        <div class="space-y-6 p-4 sm:p-6 lg:p-8">
          <section
            id="upload-containers"
            class="flex flex-wrap items-center justify-between gap-4 rounded-2xl border border-td-hairline bg-td-surface px-6 py-5 shadow-sm"
          >
            <div>
              <h2 class="font-bold text-td-ink">
                {length(@containers.pallets)} pallet{if length(@containers.pallets) != 1, do: "s"}
              </h2>
              <p class="text-sm text-td-ink-2">
                Pallets and their shipper SSCCs, with the GTINs, batches and serials packed in them.
              </p>
            </div>
            <.td_button
              id="add-upload-sscc"
              variant="primary"
              glyph="plus"
              label="Add SSCC"
              navigate={~p"/distributor/data-upload/ssccs/new"}
            />
          </section>

          <section
            :if={@containers.pallets != []}
            id="upload-pallets"
            class="overflow-hidden rounded-2xl border border-td-hairline bg-td-surface shadow-sm"
          >
            <div class="divide-y divide-td-hairline">
              <.link
                :for={pallet <- @containers.pallets}
                id={"upload-pallet-#{pallet.id}"}
                navigate={~p"/distributor/data-upload/pallets/#{pallet.id}"}
                class="group flex items-center gap-4 px-6 py-4 transition hover:bg-td-hover"
              >
                <.icon
                  name="hero-chevron-right"
                  class="size-4 text-td-ink-3 transition group-hover:translate-x-0.5 group-hover:text-td-ink"
                />
                <div class="min-w-0 flex-1">
                  <p class="text-sm text-td-ink-2">
                    Pallet SSCC: <span class="font-bold text-td-ink">{pallet.sscc}</span>
                  </p>
                  <p class="mt-0.5 text-xs text-td-ink-2">
                    {length(pallet.shippers)} shipper SSCC{if length(pallet.shippers) != 1,
                      do: "s"} · {pallet.from_company_name} → {pallet.to_company_name}
                  </p>
                </div>
              </.link>
            </div>
          </section>

          <section
            :if={@containers.loose_shippers != []}
            id="upload-loose-shippers"
            class="overflow-hidden rounded-2xl border border-td-hairline bg-td-surface shadow-sm"
          >
            <div class="border-b border-td-hairline px-6 py-4">
              <h2 class="font-bold text-td-ink">
                {length(@containers.loose_shippers)} shipper SSCC{if length(
                                                                       @containers.loose_shippers
                                                                     ) != 1,
                                                                     do: "s"} not on a pallet
              </h2>
              <p class="text-sm text-td-ink-2">Each ships from and to its own addresses.</p>
            </div>
            <div class="divide-y divide-td-hairline">
              <.shipper_row :for={shipper <- @containers.loose_shippers} shipper={shipper} />
            </div>
          </section>

          <section
            class="grid grid-cols-3 gap-3 sm:gap-4"
            aria-label="Inventory ready to synchronize"
          >
            <.summary_card
              id="upload-gtin-count"
              label="GTINs"
              count={@inventory.gtins}
              icon="barcode"
            />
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
            class="rounded-xl border border-td-warning-line bg-td-warning-tint p-4 text-sm text-td-warning"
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

          <section class="rounded-2xl border border-td-hairline bg-td-surface p-6 shadow-sm lg:p-8">
            <div class="flex flex-wrap items-start justify-between gap-6">
              <div class="max-w-2xl">
                <p class="text-xs font-bold uppercase tracking-[0.16em] text-td-success">
                  Current stock
                </p>
                <h2 class="mt-1 text-xl font-bold text-td-ink">
                  Synchronize Thamani Dawa inventory
                </h2>
                <p class="mt-2 text-sm leading-6 text-td-ink-2">
                  Sends GTINs first, then batches and their serials. Records already present at GS1 are safely skipped.
                </p>
              </div>
              <.td_button
                id="sync-distributor-inventory"
                label={
                  if(@syncing == :inventory, do: "Synchronizing…", else: "Synchronize inventory")
                }
                variant="primary"
                phx-click="sync-inventory"
                disabled={not is_nil(@syncing)}
              />
            </div>
          </section>

          <section class="rounded-2xl border border-td-hairline bg-td-surface p-6 shadow-sm lg:p-8">
            <div class="flex flex-wrap items-start justify-between gap-6">
              <div class="max-w-2xl">
                <p class="text-xs font-bold uppercase tracking-[0.16em] text-td-accent">
                  Spreadsheet
                </p>
                <h2 class="mt-1 text-xl font-bold text-td-ink">Upload distributor data</h2>
                <p class="mt-2 text-sm leading-6 text-td-ink-2">
                  Declare each shipper SSCC first, optionally with its pallet SSCC and from/to parties. Then add GTIN, batch and serial rows using that shipper SSCC so GS1 records the contents inside it. Dates use YYYY-MM-DD.
                </p>
              </div>
              <a
                id="download-data-upload-template"
                href={template_href()}
                download="distributor-data-upload.csv"
                class="inline-flex items-center gap-2 rounded-xl border border-td-accent bg-td-accent-tint px-4 py-2 text-sm font-bold text-td-accent transition hover:bg-td-hover"
              >
                <.icon name="hero-arrow-down-tray" class="size-4" /> Download template
              </a>
            </div>

            <ol class="mt-6 grid gap-3 text-sm sm:grid-cols-3" aria-label="GS1 upload order">
              <li class="rounded-xl bg-td-wash p-4">
                <span class="font-bold text-td-success">1. Containers</span>
                <p class="mt-1 text-td-ink-2">Declare the shipper and optional pallet SSCC.</p>
              </li>
              <li class="rounded-xl bg-td-wash p-4">
                <span class="font-bold text-td-success">2. Products</span>
                <p class="mt-1 text-td-ink-2">Add the GTINs and batches packed in the shipper.</p>
              </li>
              <li class="rounded-xl bg-td-wash p-4">
                <span class="font-bold text-td-success">3. Serials</span>
                <p class="mt-1 text-td-ink-2">Attach each serial to its shipper SSCC.</p>
              </li>
            </ol>

            <form
              id="distributor-data-upload-form"
              phx-change="validate-file"
              phx-submit="preview-file"
              class="mt-6 grid gap-4 lg:grid-cols-[minmax(0,1fr)_auto] lg:items-end"
            >
              <div class="min-w-64 flex-1">
                <label
                  for={@uploads.data_file.ref}
                  class="mb-2 block text-sm font-semibold text-td-ink"
                >
                  CSV file
                </label>
                <.live_file_input
                  upload={@uploads.data_file}
                  class="block w-full rounded-xl border border-td-hairline text-sm file:mr-3 file:border-0 file:bg-td-neutral-tint file:px-4 file:py-3 file:font-semibold"
                />
                <p
                  :if={@csv_name && @uploads.data_file.entries == []}
                  id="data-upload-loaded-file"
                  class="mt-2 flex items-center gap-1.5 text-sm text-td-ink-2"
                >
                  <.icon name="hero-document-check" class="size-4 text-td-success" /> Loaded
                  <span class="font-semibold text-td-ink">{@csv_name}</span>
                  · {length(@csv_rows)} row{if length(@csv_rows) != 1, do: "s"}
                </p>
              </div>
              <.td_button
                id="preview-data-upload"
                type="submit"
                label="Preview file"
                variant="secondary"
              />
            </form>

            <p :for={error <- upload_errors(@uploads.data_file)} class="mt-3 text-sm text-td-danger">
              {upload_error(error)}
            </p>
          </section>

          <section
            :if={@csv_rows}
            id="data-upload-preview"
            class="overflow-hidden rounded-2xl border border-td-hairline bg-td-surface shadow-sm"
          >
            <div class="flex flex-wrap items-center justify-between gap-3 border-b border-td-hairline p-5">
              <div>
                <h2 class="font-bold text-td-ink">Ready to upload</h2>
                <p class="text-sm text-td-ink-2">{@csv_name} · {length(@csv_rows)} rows</p>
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
                <thead class="sticky top-0 bg-td-wash text-td-ink-2">
                  <tr>
                    <th class="px-5 py-3">GTIN</th><th class="px-5 py-3">Batch</th><th class="px-5 py-3">
                      Expiry
                    </th><th class="px-5 py-3">Serial</th><th class="px-5 py-3">
                      Shipper SSCC
                    </th><th class="px-5 py-3">
                      Pallet SSCC
                    </th>
                  </tr>
                </thead>
                <tbody class="divide-y divide-td-hairline">
                  <tr :for={row <- Enum.take(@csv_rows, 200)}>
                    <td class="px-5 py-3 font-medium">{row["gtin"]}</td><td class="px-5 py-3">
                      {row["batch"]}
                    </td>
                    <td class="px-5 py-3">{row["expiry_date"]}</td><td class="px-5 py-3">
                      {row["serial"] || "—"}
                    </td><td class="px-5 py-3">
                      {row["shipper_sscc"] || "—"}
                    </td><td class="px-5 py-3">
                      {row["pallet_sscc"] || "—"}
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
            class="rounded-xl border border-td-danger-line bg-td-danger-tint p-4 text-sm text-td-danger"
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
            class={[
              "rounded-xl border p-4 text-sm",
              if(@result.gtins == 0,
                do: "border-td-warning-line bg-td-warning-tint text-td-warning",
                else: "border-td-success-line bg-td-success-tint text-td-success"
              )
            ]}
          >
            <p class="font-bold">
              {if(@result.gtins == 0,
                do: "Nothing was uploaded",
                else:
                  "Uploaded #{@result.gtins} GTIN#{if @result.gtins != 1, do: "s"} with their batches, SSCCs and serials"
              )}
            </p>
            <div :if={@result.skipped != []} id="data-upload-skipped" class="mt-2">
              <p>
                Skipped {length(@result.skipped)} GTIN{if length(@result.skipped) != 1, do: "s"}:
              </p>
              <ul class="mt-1 list-disc space-y-1 pl-5">
                <li :for={line <- skipped_lines(@result.skipped)}>{line}</li>
              </ul>
            </div>
          </div>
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
    <article
      id={@id}
      class="min-w-0 rounded-2xl border border-td-hairline bg-td-surface px-4 py-3 shadow-sm sm:px-5 sm:py-4"
    >
      <div class="flex items-center justify-between">
        <p class="text-sm font-semibold text-td-ink-2">{@label}</p>
        <span class="hidden size-8 place-items-center rounded-lg bg-td-success-tint text-td-success sm:grid"><.td_icon name={
          @icon
        } /></span>
      </div>
      <p class="mt-1 truncate text-2xl font-black tracking-tight text-td-ink">{@count}</p>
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

  defp body_message(%{"gtins" => [_ | _] = gtins}) do
    failed = Enum.filter(gtins, &(&1["status"] == "failed"))

    if failed == [] do
      "GS1 rejected one or more records. Review the data and try again."
    else
      failed
      |> Enum.group_by(&gtin_failure/1, & &1["gtin"])
      |> Enum.map(fn {reason, codes} -> "#{reason}: #{Enum.join(codes, ", ")}" end)
    end
  end

  defp body_message(%{"result" => message}) when is_binary(message), do: message
  defp body_message(%{"errors" => errors}) when is_list(errors), do: Enum.join(errors, " ")
  defp body_message(_body), do: "GS1 rejected one or more records. Review the data and try again."

  defp gtin_failure(%{"message" => message}) when is_binary(message) do
    text = String.downcase(message)

    cond do
      String.contains?(text, "gs1 kenya product") ->
        "Already GS1 Kenya products, so they don't need uploading"

      String.contains?(text, "already been added") ->
        "Already added to GS1 Data Upload"

      String.contains?(text, "could not find") ->
        "Not found on GS1 Activate"

      true ->
        String.trim_trailing(message, ".")
    end
  end

  defp gtin_failure(_gtin), do: "Not accepted by GS1"

  defp skipped_lines(skipped) do
    skipped
    |> Enum.group_by(&gtin_failure/1, & &1["gtin"])
    |> Enum.map(fn {reason, codes} -> "#{reason}: #{Enum.join(codes, ", ")}" end)
  end
end
