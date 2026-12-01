defmodule ThamaniDawaWeb.ManufacturerAggregationLive.SsccShow do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Manufacturing

  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(:sscc_id, id)
     |> assign(:page_title, "Shipper SSCC")
     |> assign(:mode, nil)
     |> assign(
       :batch_form,
       to_form(
         %{"product_id" => "", "batch_no" => "", "production_date" => "", "expiry_date" => ""},
         as: :batch
       )
     )
     |> assign(:serial_form, to_form(%{"batch_id" => "", "serials" => ""}, as: :serials))
     |> reload()}
  end

  def handle_event("open", %{"mode" => mode}, socket)
      when mode in ["batch", "serials"] do
    {:noreply, assign(socket, :mode, mode)}
  end

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, :mode, nil)}

  def handle_event("save_batch", %{"batch" => attrs}, socket) do
    scope = socket.assigns.current_scope
    product_id = attrs["product_id"]

    with {:ok, batch} <-
           Manufacturing.find_or_create_batch(
             scope,
             scope.organization_id,
             String.to_integer(product_id),
             attrs
           ),
         {:ok, _batch} <-
           Manufacturing.add_batch_to_sscc(
             scope,
             scope.organization_id,
             socket.assigns.sscc.id,
             batch.id
           ) do
      {:noreply,
       socket |> put_flash(:info, "Batch added to this SSCC.") |> assign(:mode, nil) |> reload()}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :batch_form, to_form(changeset, as: :batch))}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Batch could not be added.")}
    end
  end

  def handle_event(
        "save_serials",
        %{"serials" => %{"batch_id" => batch_id, "serials" => values}},
        socket
      ) do
    scope = socket.assigns.current_scope
    batch = Manufacturing.get_batch!(scope.organization_id, batch_id)

    serials =
      values
      |> String.split(~r/[\r\n,]+/, trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    results =
      Enum.map(
        serials,
        &Manufacturing.create_manual_serial(
          scope,
          scope.organization_id,
          batch,
          socket.assigns.sscc,
          %{"serial" => &1}
        )
      )

    failures = Enum.count(results, &match?({:error, _}, &1))

    socket = socket |> assign(:mode, nil) |> reload()

    if failures == 0,
      do: {:noreply, put_flash(socket, :info, "#{length(serials)} serials added.")},
      else:
        {:noreply,
         put_flash(socket, :error, "#{failures} serials could not be added (usually duplicates).")}
  end

  defp reload(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    sscc = Manufacturing.get_sscc_group!(organization_id, socket.assigns.sscc_id)

    socket
    |> assign(:sscc, sscc)
    |> assign(:products, Manufacturing.list_products(organization_id))
  end

  defp product_options(products), do: Enum.map(products, &{"#{&1.gtin} · #{&1.name}", &1.id})

  defp batch_options(batches),
    do: Enum.map(batches, &{"#{&1.product.gtin} · #{&1.batch_no}", &1.id})

  defp serial_count(batch),
    do: Enum.count(batch.serials, &(!is_nil(&1.manufacturer_shipper_sscc_id)))

  def render(assigns) do
    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/aggregations"}
    >
      <.link
        navigate={
          if(@sscc.pallet,
            do: ~p"/manufacturer/aggregations/pallets/#{@sscc.pallet.id}",
            else: ~p"/manufacturer/aggregations"
          )
        }
        class="td-back-link"
      >
        <.td_icon name="arrow-left" /> {if @sscc.pallet, do: "Pallet", else: "Aggregation"}
      </.link>
      <.td_page_header
        title={"Shipper #{@sscc.code}"}
        subtitle="The GTINs, batches, and serials packed in this shipper."
      >
      </.td_page_header>

      <div class="grid gap-4 md:grid-cols-2" style="margin-bottom:16px">
        <section class="td-card td-party-card">
          <span class="td-k"><.td_icon name="factory" /> From</span>
          <span class="td-v">{@sscc.from_company_name}</span>
          <span class="td-mono">{@sscc.from_gln}</span>
          <span class="td-a">{@sscc.from_address}</span>
        </section>
        <section class="td-card td-party-card">
          <span class="td-k"><.td_icon name="warehouse" /> To</span>
          <span class="td-v">{@sscc.to_company_name}</span>
          <span :if={@sscc.to_gln} class="td-mono">{@sscc.to_gln}</span>
          <span :if={is_nil(@sscc.to_gln)} class="td-note">No GLN</span>
          <span class="td-a">{ThamaniDawa.Manufacturing.Destination.address_line(@sscc)}</span>
          <span :if={ThamaniDawa.Manufacturing.Destination.contact_line(@sscc)} class="td-note">
            Contact {ThamaniDawa.Manufacturing.Destination.contact_line(@sscc)}
          </span>
        </section>
      </div>

      <section id="sscc-contents" class="td-card">
        <.td_card_header
          title="Contents"
          subtitle="Add several batches and enter serials one at a time or in bulk."
        >
          <:actions>
            <.td_button
              id="add-sscc-batch"
              variant="primary"
              label="Add batch"
              phx-click="open"
              phx-value-mode="batch"
            />
            <.td_button
              id="add-sscc-serials"
              variant="secondary"
              label="Add serials"
              phx-click="open"
              phx-value-mode="serials"
            />
          </:actions>
        </.td_card_header>
        <div :if={@sscc.batches == []} class="td-empty-card">
          <p class="td-empty-title">No GTINs or batches on this SSCC yet</p>
        </div>
        <div :if={@sscc.batches != []} class="td-table">
          <table>
            <thead>
              <tr>
                <th>Product</th>
                <th>Batch</th>
                <th>Production</th>
                <th>Expiry</th>
                <th class="td-num">Serials</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={batch <- @sscc.batches} id={"sscc-batch-#{batch.id}"}>
                <td>
                  <div>{batch.product.name}</div>
                  <div class="td-mono">{batch.product.gtin}</div>
                </td>
                <td class="td-mono">{batch.batch_no}</td>
                <td>{ThamaniDawaWeb.TimeFormat.date(batch.production_date)}</td>
                <td>{ThamaniDawaWeb.TimeFormat.date(batch.expiry_date)}</td>
                <td class="td-num">{serial_count(batch)} serials</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <.modal :if={@mode == "batch"} id="sscc-batch-modal" show on_cancel={JS.push("cancel")}>
        <div class="p-6">
          <h2 class="text-xl font-semibold text-thamani-forest">Add a batch</h2><.form
            for={@batch_form}
            id="sscc-batch-form"
            phx-submit="save_batch"
            class="mt-5 grid gap-4 sm:grid-cols-2"
          >
            <div class="sm:col-span-2">
              <.input
                field={@batch_form[:product_id]}
                type="select"
                label="GTIN"
                prompt="Choose a GTIN"
                options={product_options(@products)}
                required
              />
            </div><.input field={@batch_form[:batch_no]} type="text" label="Batch number" required /><span></span><.date_picker
              field={@batch_form[:production_date]}
              label="Production date"
              required
            /><.date_picker field={@batch_form[:expiry_date]} label="Expiry date" required /><div class="flex justify-end sm:col-span-2">
              <.button variant="primary">Save batch</.button>
            </div>
          </.form>
        </div>
      </.modal>

      <.modal :if={@mode == "serials"} id="sscc-serials-modal" show on_cancel={JS.push("cancel")}>
        <div class="p-6">
          <h2 class="text-xl font-semibold text-thamani-forest">Add serials</h2><p class="mt-1 text-sm text-thamani-pewter">
            Paste one serial per line or comma-separated. Blank rows are ignored (“fill down”).
          </p><.form
            for={@serial_form}
            id="sscc-serials-form"
            phx-submit="save_serials"
            class="mt-5 space-y-4"
          >
            <.input
              field={@serial_form[:batch_id]}
              type="select"
              label="Batch"
              prompt="Choose a batch"
              options={batch_options(@sscc.batches)}
              required
            /><.input
              field={@serial_form[:serials]}
              type="textarea"
              label="Serial numbers"
              rows="10"
              required
            /><div class="flex justify-end"><.button variant="primary">Add serials</.button></div>
          </.form>
        </div>
      </.modal>
    </Layouts.manufacturer_shell>
    """
  end
end
