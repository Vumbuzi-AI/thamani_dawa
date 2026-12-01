defmodule ThamaniDawaWeb.ManufacturerBatchLive.Declare do
  use ThamaniDawaWeb, :live_view

  import Ecto.Query

  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Manufacturing.Serial
  alias ThamaniDawa.Repo

  @kinds ~w(damaged unused)

  def mount(%{"id" => id, "kind" => kind}, _session, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    batch = Manufacturing.get_batch!(organization_id, id)
    product = Manufacturing.get_product!(organization_id, batch.manufacturer_product_id)
    batch_path = ~p"/manufacturer/batches/#{batch.id}"

    {_shippers, by_serial} =
      Manufacturing.list_batch_shippers(organization_id, product.gtin, batch.batch_no)

    outstanding = outstanding_serials(organization_id, batch.id)

    {:ok,
     socket
     |> assign(:page_title, "Declare #{kind_label(kind)} · #{batch.batch_no}")
     |> assign(:organization_id, organization_id)
     |> assign(:batch, batch)
     |> assign(:product, product)
     |> assign(:kind, kind)
     |> assign(:batch_path, batch_path)
     |> assign(:return_to, batch_path)
     |> assign(:scan_form, to_form(%{"serial" => ""}, as: :scan))
     |> assign(:pending, [])
     |> assign(:errors, [])
     |> assign(:outstanding, outstanding)
     |> assign(:shipper_by_serial, by_serial)
     |> assign(:submitted?, false)
     |> assign(:form, to_form(%{"note" => ""}, as: :declaration))
     |> stream_configure(:pending_serials,
       dom_id: fn %{serial: serial} -> "declare-accepted-#{serial}" end
     )
     |> stream_configure(:outstanding_serials,
       dom_id: fn %{serial: serial} -> "declare-outstanding-#{serial}" end
     )
     |> sync_streams()}
  end

  def handle_params(params, _url, socket) do
    socket =
      assign(
        socket,
        :return_to,
        ThamaniDawaWeb.ReturnTo.path(params, socket.assigns.batch_path)
      )

    if socket.assigns.kind in @kinds do
      {:noreply, socket}
    else
      {:noreply,
       push_navigate(socket,
         to: socket.assigns.batch_path,
         flash: {:error, "Unknown declaration type."}
       )}
    end
  end

  def handle_event("scan", params, socket) do
    raw = scan_value(params)
    socket = assign(socket, :scan_form, to_form(%{"serial" => ""}, as: :scan))

    if completed?(socket) do
      {:noreply, add_error(socket, String.trim(raw), batch_completed_message())}
    else
      case Manufacturing.parse_declaration_scan(raw,
             product: socket.assigns.product,
             batch: socket.assigns.batch
           ) do
        {:ok, values} -> {:noreply, Enum.reduce(values, socket, &accept_serial/2)}
        {:error, reason} -> {:noreply, add_error(socket, String.trim(raw), error_message(reason))}
      end
    end
  end

  def handle_event("toggle_serial", %{"serial" => serial}, socket) do
    if completed?(socket) do
      {:noreply, socket}
    else
      if serial in socket.assigns.pending do
        {:noreply, socket |> remove_pending(serial) |> sync_streams()}
      else
        {:noreply, accept_serial(serial, socket)}
      end
    end
  end

  def handle_event("select_all", _params, socket) do
    if completed?(socket) do
      {:noreply, socket}
    else
      serials = Enum.map(socket.assigns.outstanding, & &1.serial)
      pending = Enum.uniq(socket.assigns.pending ++ serials)

      {:noreply,
       socket
       |> assign(:pending, pending)
       |> assign(:errors, [])
       |> sync_streams()}
    end
  end

  def handle_event("clear_pending", _params, socket) do
    {:noreply,
     socket
     |> assign(:pending, [])
     |> assign(:errors, [])
     |> sync_streams()}
  end

  def handle_event("remove_pending", %{"id" => serial}, socket) do
    {:noreply, socket |> remove_pending(serial) |> sync_streams()}
  end

  def handle_event("note_change", params, socket) do
    case params do
      %{"declaration" => declaration} ->
        {:noreply, assign(socket, :form, to_form(declaration, as: :declaration))}

      _params ->
        {:noreply, socket}
    end
  end

  def handle_event("confirm", params, socket) do
    %{batch: batch, pending: pending, submitted?: submitted?} = socket.assigns

    cond do
      submitted? ->
        {:noreply, socket}

      completed?(socket) ->
        {:noreply, assign(socket, :errors, [%{serial: nil, message: batch_completed_message()}])}

      pending == [] ->
        {:noreply,
         assign(socket, :errors, [%{serial: nil, message: "Select at least one serial."}])}

      true ->
        declaration = Map.get(params, "declaration", %{})
        socket = assign(socket, :form, to_form(declaration, as: :declaration))
        socket = assign(socket, :submitted?, true)

        case Manufacturing.declare_serials(
               socket.assigns.current_scope,
               socket.assigns.organization_id,
               socket.assigns.current_scope.user,
               batch.id,
               socket.assigns.kind,
               pending,
               note: Map.get(declaration, "note", "")
             ) do
          {:ok, _declaration} ->
            {:noreply,
             socket
             |> put_flash(
               :info,
               "#{length(pending)} serial#{if length(pending) == 1, do: "", else: "s"} declared #{socket.assigns.kind}."
             )
             |> push_navigate(to: socket.assigns.batch_path)}

          {:error, {:invalid_serials, invalid}} ->
            {:noreply,
             socket
             |> assign(:submitted?, false)
             |> assign(:errors, invalid_serials_errors(invalid))}

          {:error, reason} ->
            {:noreply,
             socket
             |> assign(:submitted?, false)
             |> assign(:errors, [%{serial: nil, message: error_message(reason)}])}
        end
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/batches/#{@batch.id}/declare/#{@kind}"}
      crumb={"Declare #{@kind}"}
      crumb_parent="Inventory"
    >
      <.td_back_link id="declare-back" to={@return_to} label="Back to batch" />
      <.td_page_header
        title={"Declare #{@kind} · #{@batch.batch_no}"}
        subtitle={"#{@product.name} · GTIN #{@product.gtin}"}
      >
        <:status>
          <span id="declare-kind">
            <.td_badge tone={kind_tone(@kind)} label={kind_label(@kind)} />
          </span>
        </:status>
      </.td_page_header>

      <div class="td-recipe">
        <p :if={completed_batch?(@batch)} id="declare-completed" class="td-bnr is-warning td-pad">
          <.td_icon name="warning-circle" /> This batch is complete. Declarations are closed.
        </p>

        <section id="declare-scan-card" class="td-card">
          <.td_card_header
            title="Scan serials"
            subtitle="Scans are held here until you confirm the declaration."
          />
          <div class="td-pad td-stack">
            <.form for={@scan_form} id="declare-scan-form" phx-change="scan">
              <.input
                field={@scan_form[:serial]}
                id="declare-scan"
                type="text"
                label="Scan or type a serial"
                value=""
                autocomplete="off"
                phx-debounce="300"
                phx-hook="ScanField"
                placeholder="Scan a unit to add it to this declaration"
                disabled={completed_batch?(@batch)}
              />
            </.form>
            <div :if={@errors != []} id="declare-errors" class="td-stack">
              <p
                :for={{error, index} <- Enum.with_index(@errors, 1)}
                id={"declare-error-#{index}"}
                class="td-bnr is-danger"
              >
                <.td_icon name="warning-circle" />
                <span>
                  {error.message}
                  <span :if={error.serial} class="td-mono">· {error.serial}</span>
                </span>
              </p>
            </div>
          </div>
        </section>

        <section id="declare-accepted-card" class="td-card">
          <.td_card_header title="Pending declaration">
            <:actions>
              <span id="declare-pending-count" class="td-note">
                {@pending |> length()} selected
              </span>
              <.td_button
                id="declare-clear"
                variant="secondary"
                label="Clear all"
                phx-click="clear_pending"
                disabled={@pending == [] or completed_batch?(@batch)}
              />
            </:actions>
          </.td_card_header>
          <div id="declare-pending-list" phx-update="stream" class="td-stack td-pad">
            <div id="declare-pending-empty" class="hidden only:block">
              <p class="td-empty-title">No serials selected</p>
              <p class="td-note">Scan a serial or pick one from the outstanding list below.</p>
            </div>
            <div
              :for={{dom_id, entry} <- @streams.pending_serials}
              id={dom_id}
              class="td-row-between"
            >
              <span class="td-mono">{entry.serial}</span>
              <.td_button
                id={"declare-remove-#{entry.serial}"}
                variant="secondary"
                label="Remove"
                phx-click="remove_pending"
                phx-value-id={entry.serial}
                disabled={completed_batch?(@batch)}
              />
            </div>
          </div>
        </section>

        <section id="declare-outstanding-card" class="td-card">
          <.td_card_header
            title="Outstanding serials"
            subtitle="Pick from serials not yet packed, damaged or unused."
          >
            <:actions>
              <.td_button
                id="declare-select-all"
                variant="secondary"
                label="Select all"
                phx-click="select_all"
                disabled={@outstanding == [] or completed_batch?(@batch)}
              />
            </:actions>
          </.td_card_header>
          <div id="declare-outstanding-list" phx-update="stream" class="td-stack td-pad">
            <div id="declare-outstanding-empty" class="hidden only:block">
              <p class="td-empty-title">Nothing outstanding</p>
              <p class="td-note">Every serial is accounted for in this batch.</p>
            </div>
            <div
              :for={{dom_id, entry} <- @streams.outstanding_serials}
              id={dom_id}
              class="td-check"
            >
              <input
                id={"declare-serial-#{entry.serial}"}
                type="checkbox"
                checked={entry.serial in @pending}
                phx-click="toggle_serial"
                phx-value-serial={entry.serial}
                disabled={completed_batch?(@batch)}
              />
              <span class="td-mono">{entry.serial}</span>
            </div>
          </div>
        </section>

        <.form
          for={@form}
          id="declare-confirm-form"
          class="td-card td-pad"
          phx-change="note_change"
          phx-submit="confirm"
        >
          <div class="td-stack">
            <.input
              field={@form[:note]}
              type="textarea"
              label="Add a note (optional)"
              rows={3}
              placeholder="Why are these serials being declared?"
              disabled={completed_batch?(@batch)}
            />
            <div class="td-row-actions">
              <.td_button
                id="declare-confirm"
                variant="primary"
                label={"Confirm #{kind_label(@kind)}"}
                type="submit"
                phx-disable-with="Saving…"
                disabled={@pending == [] or @submitted? or completed_batch?(@batch)}
              />
              <.td_button
                id="declare-cancel"
                variant="secondary"
                label="Cancel"
                navigate={@return_to}
              />
            </div>
          </div>
        </.form>
      </div>
    </Layouts.manufacturer_shell>
    """
  end

  defp scan_value(%{"scan" => %{"serial" => value}}), do: value || ""
  defp scan_value(%{"serial" => value}), do: value || ""
  defp scan_value(_params), do: ""

  defp outstanding_serials(organization_id, batch_id) do
    organization_id
    |> Manufacturing.list_serials(batch_id)
    |> Enum.filter(&(&1.status == "available" and is_nil(&1.manufacturer_shipper_sscc_id)))
  end

  defp completed_batch?(%{manufacturing_completed_at: completed_at})
       when not is_nil(completed_at),
       do: true

  defp completed_batch?(_batch), do: false

  defp completed?(socket), do: completed_batch?(socket.assigns.batch)

  defp accept_serial(serial, socket) do
    serial = String.trim(serial)

    cond do
      serial == "" ->
        socket

      serial in socket.assigns.pending ->
        add_error(socket, serial, "That serial is already in this declaration.")

      Enum.any?(socket.assigns.outstanding, &(&1.serial == serial)) ->
        socket
        |> assign(:pending, socket.assigns.pending ++ [serial])
        |> assign(:errors, Enum.reject(socket.assigns.errors, &(&1.serial == serial)))
        |> sync_streams()

      true ->
        classify_and_add(serial, socket)
    end
  end

  defp classify_and_add(serial, socket) do
    found =
      Repo.one(
        from s in Serial,
          where: s.organization_id == ^socket.assigns.organization_id and s.serial == ^serial
      )

    cond do
      is_nil(found) ->
        add_error(socket, serial, error_message(:unknown))

      found.manufacturer_batch_id != socket.assigns.batch.id ->
        add_error(socket, serial, error_message(:other_batch))

      found.status != "available" ->
        add_error(socket, serial, error_message(:already_declared))

      Map.has_key?(socket.assigns.shipper_by_serial, serial) ->
        shipper = Map.fetch!(socket.assigns.shipper_by_serial, serial)
        add_error(socket, serial, error_message({:in_shipper, shipper.code}))

      true ->
        add_error(socket, serial, error_message(:unknown))
    end
  end

  defp remove_pending(socket, serial) do
    assign(socket, :pending, Enum.reject(socket.assigns.pending, &(&1 == serial)))
  end

  defp sync_streams(socket) do
    socket
    |> stream(
      :pending_serials,
      Enum.map(socket.assigns.pending, &%{serial: &1}),
      reset: true
    )
    |> stream(
      :outstanding_serials,
      Enum.map(socket.assigns.outstanding, &%{serial: &1.serial}),
      reset: true
    )
  end

  defp add_error(socket, serial, message) do
    assign(socket, :errors, socket.assigns.errors ++ [%{serial: serial, message: message}])
  end

  defp invalid_serials_errors(invalid) do
    Enum.map(invalid, fn %{serial: serial, reason: reason} ->
      %{serial: serial, message: error_message(reason)}
    end)
  end

  defp error_message(:unknown), do: "That serial was not found in this batch."
  defp error_message(:other_batch), do: "That serial belongs to another batch."
  defp error_message(:already_declared), do: "That serial has already been declared."

  defp error_message({:in_shipper, code}), do: "Remove it from shipper #{code} first."

  defp error_message(:unreadable), do: "That scan could not be read."
  defp error_message(:already_pending), do: "That serial is already in this declaration."

  defp error_message({:mismatch, :gtin}),
    do: "That scan is for a different product."

  defp error_message({:mismatch, :batch}),
    do: "That scan is for a different batch."

  defp error_message(:batch_completed), do: batch_completed_message()

  defp error_message(:invalid_kind), do: "Unknown declaration type."

  defp error_message(_reason), do: "That serial could not be declared. Try again."

  defp batch_completed_message, do: "This batch is already complete."

  defp kind_label("damaged"), do: "Damaged"
  defp kind_label("unused"), do: "Unused"
  defp kind_label(_kind), do: "Unknown"

  defp kind_tone("damaged"), do: "warning"
  defp kind_tone("unused"), do: "neutral"
  defp kind_tone(_kind), do: "danger"
end
