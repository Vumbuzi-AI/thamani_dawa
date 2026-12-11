defmodule ThamaniDawaWeb.DistributorShipmentLive.Import do
  @moduledoc """
  Bulk-creates draft shipments from CSV or XLSX (`ThamaniDawa.Distributor.ShipmentImport`):
  upload, review each order with its problems, then create the valid ones.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.{GlnLookup, ShipmentImport}
  alias ThamaniDawaWeb.SiteScoping

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Import shipments")
     |> assign(:step, :upload)
     |> assign(:format, :simple)
     |> assign(:orders, [])
     |> assign(:result, nil)
     |> assign(:upload_error, nil)
     |> allow_upload(:shipment_file,
       accept: ~w(.csv .xlsx),
       max_entries: 1,
       max_file_size: 5_000_000
     )}
  end

  def handle_event("validate", _params, socket), do: {:noreply, socket}

  def handle_event("set_format", %{"format" => format}, socket)
      when format in ["simple", "full"] do
    {:noreply, assign(socket, format: String.to_existing_atom(format), upload_error: nil)}
  end

  def handle_event("cancel-upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :shipment_file, ref)}
  end

  def handle_event("upload", _params, socket) do
    case consume_uploaded_entries(socket, :shipment_file, fn %{path: path}, entry ->
           {:ok, {File.read!(path), entry.client_name}}
         end) do
      [] ->
        {:noreply, assign(socket, :upload_error, "Choose a CSV or XLSX file first.")}

      [{content, filename} | _] ->
        case preview_file(socket, content, filename) do
          {:ok, orders} ->
            {:noreply, assign(socket, orders: orders, step: :preview, upload_error: nil)}

          {:error, reason} ->
            {:noreply, assign(socket, :upload_error, upload_error(reason))}
        end
    end
  end

  def handle_event("start_over", _params, socket) do
    {:noreply, assign(socket, step: :upload, orders: [], result: nil, upload_error: nil)}
  end

  def handle_event("import", _params, socket) do
    scope = socket.assigns.current_scope

    result =
      ShipmentImport.import(scope, scope.organization_id, scope.user, socket.assigns.orders)

    {:noreply, assign(socket, step: :done, result: result)}
  end

  defp preview_file(socket, content, filename) do
    origin_gln = default_origin_gln(socket.assigns.current_scope)

    case String.downcase(Path.extname(filename)) do
      ".xlsx" -> ShipmentImport.preview_xlsx(content, origin_gln, socket.assigns.format)
      _ -> ShipmentImport.preview(content, origin_gln, socket.assigns.format)
    end
  end

  defp default_origin_gln(scope) do
    site_id = SiteScoping.default_site_id(scope)

    scope.organization_id
    |> GlnLookup.search_origin("", 500)
    |> Enum.find_value(fn site -> site.id == site_id && site.gln end)
  end

  defp upload_error(:empty_file), do: "That file has no shipment rows."
  defp upload_error(:malformed_csv), do: "Couldn't read that file as CSV."
  defp upload_error(:malformed_xlsx), do: "Couldn't read that file as an XLSX workbook."

  defp upload_error(:too_many_rows),
    do: "That file has too many rows. Split it into files of up to 5,000 rows."

  defp upload_error(:missing_order_number_column),
    do: "The file needs an order_number column. Start from the template."

  defp ready_count(orders), do: Enum.count(orders, &(&1.errors == []))

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/shipments"}
    >
      <.td_detail_page
        title="Import shipments"
        subtitle="Create many draft shipments at once from CSV or XLSX, with or without pick lists."
        back={~p"/distributor/shipments"}
      >
        <:body>
          <div class="space-y-6" id="shipment-import-page">
            <section
              :if={@step == :upload}
              class="overflow-hidden rounded-2xl border border-thamani-stone bg-td-surface"
            >
              <div
                id="shipment-import-format"
                role="tablist"
                aria-label="File format"
                class="flex flex-wrap gap-2 border-b border-thamani-stone px-5 pt-5 pb-4 sm:px-6"
              >
                <button
                  :for={
                    {value, label, hint} <- [
                      {:simple, "Simple", "One row per shipment, no pick lists"},
                      {:full, "With pick lists", "One row per pick line"}
                    ]
                  }
                  type="button"
                  id={"shipment-import-format-#{value}"}
                  role="tab"
                  aria-selected={to_string(@format == value)}
                  phx-click="set_format"
                  phx-value-format={value}
                  class={[
                    "rounded-xl border px-4 py-2 text-left transition",
                    if(@format == value,
                      do: "border-thamani-forest bg-td-accent-tint",
                      else: "border-thamani-stone hover:border-thamani-forest/40"
                    )
                  ]}
                >
                  <span class="block text-sm font-semibold text-thamani-ink">{label}</span>
                  <span class="block text-xs text-thamani-pewter">{hint}</span>
                </button>
              </div>
              <div class="grid gap-6 p-5 sm:p-6 lg:grid-cols-[minmax(0,1fr)_20rem]">
                <form
                  id="shipment-import-form"
                  phx-change="validate"
                  phx-submit="upload"
                  class="space-y-4"
                >
                  <label
                    for={@uploads.shipment_file.ref}
                    phx-drop-target={@uploads.shipment_file.ref}
                    class="flex cursor-pointer flex-col items-center justify-center gap-2 rounded-xl border-2 border-dashed border-thamani-stone bg-thamani-canvas px-6 py-10 text-center transition hover:border-thamani-forest/40 hover:bg-td-accent-tint"
                  >
                    <.icon name="hero-arrow-up-tray" class="size-6 text-thamani-forest" />
                    <span class="text-sm font-semibold text-thamani-ink">
                      Drop a CSV or XLSX here, or click to choose
                    </span>
                    <span class="text-xs text-thamani-pewter">Up to 5 MB</span>
                    <.live_file_input upload={@uploads.shipment_file} class="sr-only" />
                  </label>

                  <div
                    :for={entry <- @uploads.shipment_file.entries}
                    id={"upload-entry-#{entry.ref}"}
                    class="flex items-center justify-between rounded-lg border border-thamani-stone px-3 py-2 text-sm"
                  >
                    <span class="truncate">{entry.client_name}</span>
                    <button
                      type="button"
                      phx-click="cancel-upload"
                      phx-value-ref={entry.ref}
                      class="text-thamani-pewter hover:text-red-600"
                      aria-label="Remove file"
                    >
                      <.icon name="hero-x-mark" class="size-4" />
                    </button>
                  </div>

                  <p :if={@upload_error} id="shipment-import-error" class="text-sm text-red-600">
                    {@upload_error}
                  </p>

                  <.button id="shipment-import-upload" variant="primary" phx-disable-with="Reading…">
                    Review file
                  </.button>
                </form>

                <aside class="space-y-3 rounded-xl bg-thamani-canvas p-4 text-xs leading-5 text-thamani-pewter">
                  <h2 class="text-sm font-semibold text-thamani-ink">How the file works</h2>
                  <ul :if={@format == :simple} class="list-disc space-y-1 pl-4">
                    <li>
                      One row per shipment, keyed by <code>order_number</code>. Shipments are
                      created as drafts with no pick list; your team packs them as usual.
                    </li>
                    <li>
                      Destination: a <code>destination_gln</code>,
                      <em>or</em> <code>destination_company</code>, <code>destination_address</code>
                      and <code>destination_city</code>.
                    </li>
                    <li><code>origin_gln</code> is optional and defaults to your current site.</li>
                  </ul>
                  <ul :if={@format == :full} class="list-disc space-y-1 pl-4">
                    <li>
                      One row per pick line. Rows with the same <code>order_number</code>
                      become one shipment.
                    </li>
                    <li>
                      Destination: a <code>destination_gln</code>,
                      <em>or</em> <code>destination_company</code>, <code>destination_address</code>
                      and <code>destination_city</code>.
                    </li>
                    <li><code>origin_gln</code> is optional and defaults to your current site.</li>
                    <li>
                      Pick columns are optional, and products must be in stock at the origin.
                      Leave <code>pick_batch</code> blank to pick FEFO (earliest expiry first),
                      and <code>pick_shipper_number</code> blank for any shipper.
                    </li>
                  </ul>
                  <a
                    id="shipment-import-template"
                    href={~p"/distributor/shipments/import/template?#{[format: @format]}"}
                    class="inline-flex items-center gap-1.5 font-semibold text-thamani-forest hover:underline"
                  >
                    <.icon name="hero-arrow-down-tray" class="size-4" /> Download template
                  </a>
                </aside>
              </div>
            </section>

            <section :if={@step == :preview} id="shipment-import-preview" class="space-y-4">
              <div class="flex flex-wrap items-center justify-between gap-3">
                <p class="text-sm text-thamani-ink">
                  <strong>{ready_count(@orders)}</strong>
                  of {length(@orders)} orders ready to create. Orders with problems are skipped.
                </p>
                <div class="flex gap-2">
                  <.button id="shipment-import-restart" variant="ghost" phx-click="start_over">
                    Choose another file
                  </.button>
                  <.button
                    id="shipment-import-confirm"
                    variant="primary"
                    phx-click="import"
                    phx-disable-with="Creating…"
                    disabled={ready_count(@orders) == 0}
                  >
                    Create {ready_count(@orders)} draft shipments
                  </.button>
                </div>
              </div>

              <div class="overflow-hidden rounded-2xl border border-thamani-stone bg-td-surface">
                <table class="w-full text-left text-sm">
                  <thead class="bg-thamani-canvas text-xs uppercase tracking-wide text-thamani-pewter">
                    <tr>
                      <th class="px-4 py-2">Order</th>
                      <th class="px-4 py-2">Destination</th>
                      <th :if={@format == :full} class="px-4 py-2">Pick lines</th>
                      <th class="px-4 py-2">Status</th>
                    </tr>
                  </thead>
                  <tbody class="divide-y divide-thamani-stone">
                    <tr
                      :for={{order, i} <- Enum.with_index(@orders)}
                      id={"import-order-#{i}"}
                      class="align-top"
                    >
                      <td class="px-4 py-3">
                        <p class="font-medium text-thamani-ink">{order.order_number}</p>
                        <p class="text-xs text-thamani-pewter">
                          Rows {Enum.join(order.rows, ", ")}
                        </p>
                      </td>
                      <td class="px-4 py-3 text-thamani-ink">{order.destination}</td>
                      <td :if={@format == :full} class="px-4 py-3 tabular-nums">
                        {order.pick_count}
                      </td>
                      <td class="px-4 py-3">
                        <span
                          :if={order.errors == []}
                          class="rounded-full bg-emerald-50 px-2 py-0.5 text-xs font-semibold text-emerald-700"
                        >
                          Ready
                        </span>
                        <ul :if={order.errors != []} class="space-y-0.5 text-xs text-red-600">
                          <li :for={error <- order.errors}>{error}</li>
                        </ul>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </section>

            <section
              :if={@step == :done}
              id="shipment-import-result"
              class="space-y-4 rounded-2xl border border-thamani-stone bg-td-surface p-5 sm:p-6"
            >
              <p class="text-sm text-thamani-ink">
                Created <strong id="import-created-count">{length(@result.created)}</strong>
                draft shipments.
                <span :if={@result.failed != []}>
                  {length(@result.failed)} skipped.
                </span>
              </p>
              <ul :if={@result.created != []} class="divide-y divide-thamani-stone text-sm">
                <li :for={shipment <- @result.created} class="py-2">
                  <.link
                    navigate={~p"/distributor/shipments/#{shipment.id}"}
                    class="font-medium text-thamani-forest hover:underline"
                  >
                    {shipment.order_number}
                  </.link>
                </li>
              </ul>
              <div :if={@result.failed != []} id="import-failures" class="td-ban is-danger">
                <div>
                  <p :for={failure <- @result.failed} class="text-sm">
                    <strong>{failure.order_number}:</strong> {Enum.join(failure.errors, "; ")}
                  </p>
                </div>
              </div>
              <div class="flex gap-2">
                <.button id="import-another" variant="ghost" phx-click="start_over">
                  Import another file
                </.button>
                <.button navigate={~p"/distributor/shipments"} variant="primary">
                  Back to shipments
                </.button>
              </div>
            </section>
          </div>
        </:body>
      </.td_detail_page>
    </Layouts.distributor_shell>
    """
  end
end
