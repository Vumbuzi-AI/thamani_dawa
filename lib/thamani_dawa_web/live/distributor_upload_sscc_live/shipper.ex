defmodule ThamaniDawaWeb.DistributorUploadSsccLive.Shipper do
  @moduledoc """
  A shipper SSCC for GS1 data upload: the GTINs and batches packed in it,
  their serials, and the upload to GS1.
  """

  use ThamaniDawaWeb, :live_view

  import ThamaniDawaWeb.DistributorUploadSsccLive.Components

  alias ThamaniDawa.Distributor.UploadContainers

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    shipper = UploadContainers.get_shipper!(socket.assigns.current_scope.organization_id, id)

    {:ok,
     socket
     |> assign(
       page_title: "Shipper #{shipper.sscc}",
       shipper: shipper,
       line_form: to_form(UploadContainers.change_line(), as: :line),
       serials_form:
         to_form(%{"line_id" => default_line_id(shipper), "serials" => ""}, as: :serials),
       serials_error: nil,
       upload_error: nil,
       uploading: false,
       confirm_delete: false
     )}
  end

  @impl true
  def handle_event("validate-line", %{"line" => params}, socket) do
    changeset = params |> UploadContainers.change_line() |> Map.put(:action, :validate)
    {:noreply, assign(socket, line_form: to_form(changeset, as: :line))}
  end

  def handle_event("add-line", %{"line" => params}, socket) do
    case UploadContainers.add_line(socket.assigns.shipper, params) do
      {:ok, line} ->
        {:noreply,
         socket
         |> reload()
         |> assign(
           line_form: to_form(UploadContainers.change_line(), as: :line),
           serials_form:
             to_form(%{"line_id" => to_string(line.id), "serials" => ""}, as: :serials)
         )
         |> put_flash(:info, "#{line.gtin} batch #{line.batch} added. Add its serials below.")}

      {:error, changeset} ->
        {:noreply, assign(socket, line_form: to_form(changeset, as: :line))}
    end
  end

  def handle_event(
        "add-serials",
        %{"serials" => %{"line_id" => line_id, "serials" => text}},
        socket
      ) do
    line = Enum.find(socket.assigns.shipper.lines, &(to_string(&1.id) == line_id))

    result =
      if line,
        do: UploadContainers.add_serials(line, text),
        else: {:error, "Choose the GTIN and batch the serials belong to."}

    case result do
      {:ok, updated} ->
        added = length(updated.serials) - length(line.serials)

        {:noreply,
         socket
         |> reload()
         |> assign(
           serials_error: nil,
           serials_form: to_form(%{"line_id" => line_id, "serials" => ""}, as: :serials)
         )
         |> put_flash(
           :info,
           "#{added} serial#{if added != 1, do: "s"} added to batch #{line.batch}."
         )}

      {:error, message} ->
        {:noreply,
         assign(socket,
           serials_error: message,
           serials_form: to_form(%{"line_id" => line_id, "serials" => text}, as: :serials)
         )}
    end
  end

  def handle_event("delete-line", %{"id" => id}, socket) do
    case UploadContainers.delete_line(socket.assigns.shipper, id) do
      {:ok, _} -> {:noreply, socket |> reload() |> put_flash(:info, "Product line removed.")}
      {:error, message} -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("delete-shipper", _params, %{assigns: %{confirm_delete: false}} = socket),
    do: {:noreply, assign(socket, confirm_delete: true)}

  def handle_event("delete-shipper", _params, socket) do
    shipper = socket.assigns.shipper

    case UploadContainers.delete_shipper(shipper) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Shipper SSCC removed.")
         |> push_navigate(to: back_path(shipper))}

      {:error, message} ->
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("upload", _params, %{assigns: %{uploading: false}} = socket) do
    shipper = socket.assigns.shipper

    {:noreply,
     socket
     |> assign(uploading: true, upload_error: nil)
     |> start_async(:upload, fn -> UploadContainers.upload_shipper(shipper) end)}
  end

  def handle_event("upload", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:upload, {:ok, {:ok, shipper}}, socket) do
    {:noreply,
     socket
     |> assign(shipper: shipper, uploading: false)
     |> put_flash(:info, "Shipper SSCC #{shipper.sscc} uploaded to GS1.")
     |> push_navigate(to: back_path(shipper))}
  end

  def handle_async(:upload, {:ok, {:error, reason}}, socket) do
    # Part of the upload may have gone through; show what GS1 now holds.
    {:noreply,
     socket |> reload() |> assign(uploading: false, upload_error: error_message(reason))}
  end

  def handle_async(:upload, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> reload()
     |> assign(
       uploading: false,
       upload_error: "The upload stopped unexpectedly. Please try again."
     )}
  end

  defp reload(socket) do
    shipper = socket.assigns.shipper
    assign(socket, shipper: UploadContainers.get_shipper!(shipper.organization_id, shipper.id))
  end

  defp default_line_id(%{lines: [line | _]}), do: to_string(line.id)
  defp default_line_id(_shipper), do: ""

  defp back_path(%{pallet_id: nil}), do: ~p"/distributor/data-upload"
  defp back_path(%{pallet_id: id}), do: ~p"/distributor/data-upload/pallets/#{id}"

  defp line_options(lines), do: Enum.map(lines, &{"#{&1.gtin} · batch #{&1.batch}", &1.id})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path="/distributor/data-upload"
      crumb={"Shipper #{@shipper.sscc}"}
    >
      <main id="distributor-upload-shipper" class="td-recipe td-list-page">
        <.td_page_header title={"Shipper SSCC: #{@shipper.sscc}"} back={back_path(@shipper)}>
          <:status><.upload_status shipper={@shipper} /></:status>
          <:meta>
            <span :if={@shipper.pallet}>
              On pallet
              <.link
                navigate={~p"/distributor/data-upload/pallets/#{@shipper.pallet.id}"}
                class="font-semibold text-td-success hover:underline"
              >
                {@shipper.pallet.sscc}
              </.link>
            </span>
            <span :if={is_nil(@shipper.pallet)}>Not on a pallet</span>
          </:meta>
          <:actions>
            <.td_button
              :if={is_nil(@shipper.uploaded_at)}
              id="delete-upload-shipper"
              label={if(@confirm_delete, do: "Confirm remove", else: "Remove shipper")}
              variant={if(@confirm_delete, do: "danger-confirm", else: "danger")}
              phx-click="delete-shipper"
            />
            <.td_button
              id="upload-shipper-to-gs1"
              variant="primary"
              glyph="cloud-arrow-up"
              label={if(@uploading, do: "Uploading…", else: "Upload to GS1")}
              phx-click="upload"
              disabled={@uploading or UploadContainers.fully_uploaded?(@shipper)}
            />
          </:actions>
        </.td_page_header>

        <div class="space-y-6 p-4 sm:p-6 lg:p-8">
          <div
            :if={@upload_error}
            id="upload-shipper-error"
            role="alert"
            class="rounded-xl border border-td-danger-line bg-td-danger-tint p-4 text-sm text-td-danger"
          >
            <p class="font-bold">GS1 did not accept the upload</p>
            <p class="mt-1">{@upload_error}</p>
          </div>

          <section class="rounded-2xl border border-td-hairline bg-td-surface p-6 shadow-sm">
            <.parties record={@shipper.pallet || @shipper} />
          </section>

          <section class="rounded-2xl border border-td-hairline bg-td-surface shadow-sm">
            <div class="border-b border-td-hairline px-6 py-4">
              <h2 class="font-bold text-td-ink">GTINs and batches in this shipper</h2>
              <p class="text-sm text-td-ink-2">
                Each GTIN and batch packed in the case, with production and expiry dates.
              </p>
            </div>

            <table
              :if={@shipper.lines != []}
              id="upload-shipper-lines"
              class="min-w-full text-left text-sm"
            >
              <thead class="bg-td-wash text-td-ink-2">
                <tr>
                  <th class="px-6 py-3">GTIN</th>
                  <th class="px-6 py-3">Batch</th>
                  <th class="px-6 py-3">Production</th>
                  <th class="px-6 py-3">Expiry</th>
                  <th class="px-6 py-3">Serials</th>
                  <th class="px-6 py-3"><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody class="divide-y divide-td-hairline">
                <tr :for={line <- @shipper.lines} id={"upload-line-#{line.id}"}>
                  <td class="px-6 py-3 font-semibold text-td-ink">{line.gtin}</td>
                  <td class="px-6 py-3">{line.batch}</td>
                  <td class="px-6 py-3">{line.production_date}</td>
                  <td class="px-6 py-3">{line.expiry_date}</td>
                  <td class="px-6 py-3">
                    {length(line.serials)}
                    <span
                      :if={UploadContainers.pending_serials(line) != []}
                      class="ml-1 text-xs font-semibold text-td-warning"
                    >
                      ({length(UploadContainers.pending_serials(line))} to upload)
                    </span>
                  </td>
                  <td class="px-6 py-3 text-right">
                    <button
                      :if={is_nil(line.uploaded_at) and line.uploaded_serials == []}
                      id={"delete-upload-line-#{line.id}"}
                      type="button"
                      phx-click="delete-line"
                      phx-value-id={line.id}
                      class="text-xs font-semibold text-td-danger transition hover:text-td-danger"
                    >
                      Remove
                    </button>
                  </td>
                </tr>
              </tbody>
            </table>

            <.form
              for={@line_form}
              id="upload-line-form"
              phx-change="validate-line"
              phx-submit="add-line"
              class="grid gap-4 border-t border-td-hairline bg-td-wash p-6 md:grid-cols-2 xl:grid-cols-[1.4fr_1fr_1fr_1fr_auto] xl:items-start"
            >
              <.input field={@line_form[:gtin]} label="GTIN" inputmode="numeric" maxlength="14" />
              <.input field={@line_form[:batch]} label="Batch" />
              <.input field={@line_form[:production_date]} type="date" label="Production date" />
              <.input field={@line_form[:expiry_date]} type="date" label="Expiry date" />
              <div class="xl:pt-7">
                <.td_button
                  id="add-upload-line"
                  type="submit"
                  glyph="check"
                  label="Save GTIN and batch"
                  phx-disable-with="Saving…"
                />
              </div>
            </.form>
          </section>

          <section
            :if={@shipper.lines != []}
            class="rounded-2xl border border-td-hairline bg-td-surface p-6 shadow-sm"
          >
            <h2 class="font-bold text-td-ink">Add serials</h2>
            <p class="text-sm text-td-ink-2">
              Paste one serial per line, or separate them with commas. GS1 records them as packed in this shipper.
            </p>

            <.form
              for={@serials_form}
              id="upload-serials-form"
              phx-submit="add-serials"
              class="mt-4 space-y-4"
            >
              <div class="max-w-md">
                <.input
                  field={@serials_form[:line_id]}
                  type="select"
                  label="GTIN and batch"
                  options={line_options(@shipper.lines)}
                />
              </div>
              <.input field={@serials_form[:serials]} type="textarea" label="Serials" rows="5" />
              <p :if={@serials_error} id="upload-serials-error" class="text-sm text-td-danger">
                {@serials_error}
              </p>
              <.td_button
                id="add-upload-serials"
                type="submit"
                glyph="check"
                label="Save serials"
                phx-disable-with="Saving…"
              />
            </.form>
          </section>
        </div>
      </main>
    </Layouts.distributor_shell>
    """
  end
end
