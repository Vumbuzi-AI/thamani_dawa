defmodule ThamaniDawaWeb.ManufacturerAggregationLive.SsccShow do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.GtinLookup
  alias ThamaniDawa.Manufacturing
  alias ThamaniDawa.Organizations
  alias ThamaniDawaWeb.GlnField
  alias ThamaniDawaWeb.LiveAuthorization
  alias ThamaniDawaWeb.ManufacturerSsccLive.Label

  def mount(%{"id" => id} = params, _session, socket) do
    {:ok,
     socket
     |> assign(:sscc_id, id)
     |> assign(:return_param, params["return_to"])
     |> assign(:page_title, "Shipper SSCC")
     |> assign(:mode, nil)
     |> assign(:repack, nil)
     |> assign(:relocate, nil)
     |> assign(:repack_result, nil)
     |> assign(:label?, false)
     |> assign(:serials_open?, false)
     |> assign(:verified_gtin, nil)
     |> assign(:lookup_error, nil)
     |> assign(:bulk_status, :idle)
     |> assign(:bulk_results, [])
     |> assign(:bulk_form, to_form(%{"gtins" => ""}, as: :bulk))
     |> assign(
       :product_form,
       to_form(%{"gtin" => "", "name" => "", "description" => ""}, as: :product)
     )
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
      when mode in ["gtin", "bulk_gtins", "batch", "serials"] do
    {:noreply, socket |> assign(:mode, mode) |> assign(:lookup_error, nil)}
  end

  def handle_event("cancel", _params, socket),
    do: {:noreply, socket |> assign(:mode, nil) |> assign(:repack, nil)}

  def handle_event("open_repack", _params, socket) do
    if LiveAuthorization.can?(socket, :mfg_aggregate_shipper) and
         repackable?(socket.assigns.sscc) do
      serials = socket.assigns.sscc.packed_serials || []

      {:noreply,
       assign(socket, :repack, %{
         serials: serials,
         form: to_form(%{"reason" => "", "serials" => serials}, as: :repack)
       })}
    else
      LiveAuthorization.deny(socket)
    end
  end

  def handle_event("close_repack", _params, socket), do: {:noreply, assign(socket, :repack, nil)}

  def handle_event("save_repack", %{"repack" => params}, socket) do
    if LiveAuthorization.can?(socket, :mfg_aggregate_shipper) do
      serials = params |> Map.get("serials", []) |> List.wrap()
      reason = params["reason"] || ""

      case Manufacturing.repack_shipper(
             socket.assigns.current_scope,
             socket.assigns.sscc.id,
             serials,
             reason
           ) do
        {:ok, destination} ->
          {:noreply,
           socket
           |> assign(:repack, nil)
           |> assign(:repack_result, destination)
           |> reload()
           |> put_flash(
             :info,
             "Moved #{number(length(destination.packed_serials))} serials into shipper #{destination.code}."
           )}

        {:error, reason} ->
          {:noreply, put_repack_error(socket, params, reason)}
      end
    else
      LiveAuthorization.deny(socket)
    end
  end

  def handle_event("save_repack", _params, socket), do: {:noreply, socket}

  def handle_event("open_relocate", _params, socket) do
    sscc = socket.assigns.sscc

    if LiveAuthorization.can?(socket, :mfg_aggregate_shipper) and repackable?(sscc) do
      {:noreply,
       assign(socket, :relocate, %{
         from: party(sscc.from_gln, sscc.from_company_name, sscc.from_address),
         to: party(sscc.to_gln, sscc.to_company_name, sscc.to_address),
         form: to_form(%{"reason" => ""}, as: :relocate)
       })}
    else
      LiveAuthorization.deny(socket)
    end
  end

  def handle_event("close_relocate", _params, socket),
    do: {:noreply, assign(socket, :relocate, nil)}

  def handle_event("save_relocate", %{"relocate" => params}, socket) do
    with true <- LiveAuthorization.can?(socket, :mfg_aggregate_shipper),
         %{} = relocate <- socket.assigns.relocate do
      sscc = socket.assigns.sscc

      cond do
        is_nil(relocate.from) or is_nil(relocate.to) ->
          {:noreply,
           put_relocate_error(socket, params, "Choose an origin and a destination GLN.")}

        relocate.from.gln == sscc.from_gln and relocate.to.gln == sscc.to_gln ->
          {:noreply,
           put_relocate_error(socket, params, "Change the origin or destination GLN first.")}

        true ->
          {:noreply, relocate(socket, relocate, params)}
      end
    else
      false -> LiveAuthorization.deny(socket)
      _ -> {:noreply, socket}
    end
  end

  def handle_event("save_relocate", _params, socket), do: {:noreply, socket}

  def handle_event("view_serials", _params, socket),
    do: {:noreply, assign(socket, :serials_open?, true)}

  def handle_event("close_serials", _params, socket),
    do: {:noreply, assign(socket, :serials_open?, false)}

  def handle_event("print_label", _params, socket) do
    {:noreply, assign(socket, :label?, true)}
  end

  def handle_event("close_label", _params, socket) do
    {:noreply, assign(socket, :label?, false)}
  end

  def handle_event("verify_gtin", %{"product" => %{"gtin" => code}}, socket) do
    code = String.trim(code)

    case Enum.find(socket.assigns.products, &(&1.gtin == code)) do
      nil ->
        case GtinLookup.lookup(code) do
          {:ok, details} ->
            attrs = %{
              "gtin" => details.gtin,
              "name" => details[:brand_name] || "",
              "description" => details[:generic_name] || "",
              "brand_owner" => details[:manufacturer] || ""
            }

            {:noreply,
             socket
             |> assign(:verified_gtin, details.gtin)
             |> assign(:lookup_error, nil)
             |> assign(:product_form, to_form(attrs, as: :product))}

          {:error, reason} ->
            {:noreply, assign(socket, :lookup_error, lookup_message(reason))}
        end

      product ->
        {:noreply,
         socket
         |> assign(:verified_gtin, product.gtin)
         |> assign(:lookup_error, nil)
         |> assign(:product_form, to_form(Map.from_struct(product), as: :product))}
    end
  end

  def handle_event("save_gtin", %{"product" => attrs}, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    gtin = socket.assigns.verified_gtin

    result =
      case Enum.find(socket.assigns.products, &(&1.gtin == gtin)) do
        nil -> Manufacturing.create_product(organization_id, Map.put(attrs, "gtin", gtin))
        product -> {:ok, product}
      end

    case result do
      {:ok, product} ->
        {:noreply,
         socket
         |> put_flash(:info, "GTIN ready. Add one or more batches next.")
         |> assign(:mode, "batch")
         |> assign(
           :batch_form,
           to_form(
             %{
               "product_id" => product.id,
               "batch_no" => "",
               "production_date" => "",
               "expiry_date" => ""
             },
             as: :batch
           )
         )
         |> reload()}

      {:error, changeset} ->
        {:noreply, assign(socket, :product_form, to_form(changeset, as: :product))}
    end
  end

  def handle_event("verify_bulk_gtins", %{"bulk" => %{"gtins" => values}}, socket) do
    owned = Map.new(socket.assigns.products, &{&1.gtin, &1})

    codes =
      values
      |> String.split(~r/[\s,;]+/, trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    {:noreply,
     socket
     |> assign(:bulk_status, :verifying)
     |> assign(:bulk_results, [])
     |> start_async(:verify_bulk_gtins, fn -> verify_gtins(codes, owned) end)}
  end

  def handle_event("save_bulk_gtins", _params, socket) do
    organization_id = socket.assigns.current_scope.organization_id

    {saved, failed} =
      socket.assigns.bulk_results
      |> Enum.filter(&(&1.status in [:owned, :verified]))
      |> Enum.reduce({0, 0}, fn
        %{status: :owned}, {saved, failed} ->
          {saved + 1, failed}

        result, {saved, failed} ->
          attrs = %{
            "gtin" => result.code,
            "name" => result.details[:brand_name] || "GTIN #{result.code}",
            "description" => result.details[:generic_name] || "",
            "brand_owner" => result.details[:manufacturer] || ""
          }

          case Manufacturing.create_product(organization_id, attrs) do
            {:ok, _product} -> {saved + 1, failed}
            {:error, _changeset} -> {saved, failed + 1}
          end
      end)

    socket = socket |> assign(:mode, "batch") |> assign(:bulk_status, :idle) |> reload()

    if failed == 0,
      do:
        {:noreply, put_flash(socket, :info, "#{saved} GTINs are ready. Add their batches next.")},
      else: {:noreply, put_flash(socket, :error, "#{failed} GTINs could not be saved.")}
  end

  def handle_event("save_batch", %{"batch" => attrs}, socket) do
    organization_id = socket.assigns.current_scope.organization_id
    product_id = attrs["product_id"]

    with {:ok, batch} <-
           Manufacturing.find_or_create_batch(
             organization_id,
             String.to_integer(product_id),
             attrs
           ),
         {:ok, _batch} <-
           Manufacturing.add_batch_to_sscc(organization_id, socket.assigns.sscc.id, batch.id) do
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
    organization_id = socket.assigns.current_scope.organization_id
    batch = Manufacturing.get_batch!(organization_id, batch_id)

    serials =
      values
      |> String.split(~r/[\r\n,]+/, trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    results =
      Enum.map(
        serials,
        &Manufacturing.create_manual_serial(organization_id, batch, socket.assigns.sscc, %{
          "serial" => &1
        })
      )

    failures = Enum.count(results, &match?({:error, _}, &1))

    socket = socket |> assign(:mode, nil) |> reload()

    if failures == 0,
      do: {:noreply, put_flash(socket, :info, "#{number(length(serials))} serials added.")},
      else:
        {:noreply,
         put_flash(socket, :error, "#{failures} serials could not be added (usually duplicates).")}
  end

  def handle_async(:verify_bulk_gtins, {:ok, results}, socket) do
    {:noreply, socket |> assign(:bulk_status, :review) |> assign(:bulk_results, results)}
  end

  def handle_async(:verify_bulk_gtins, _result, socket) do
    {:noreply, socket |> assign(:bulk_status, :failed) |> assign(:bulk_results, [])}
  end

  defp verify_gtins(codes, owned) do
    codes
    |> Task.async_stream(
      fn code ->
        case owned[code] do
          nil -> bulk_lookup(code)
          product -> %{code: code, status: :owned, name: product.name, details: %{}}
        end
      end,
      timeout: :infinity,
      ordered: true,
      max_concurrency: 5
    )
    |> Enum.map(fn {:ok, result} -> result end)
  end

  defp bulk_lookup(code) do
    case GtinLookup.lookup(code) do
      {:ok, details} ->
        %{
          code: details.gtin,
          status: :verified,
          name: details[:brand_name] || details[:generic_name] || "Product details missing",
          details: details
        }

      {:error, reason} ->
        %{code: code, status: :failed, name: lookup_message(reason), details: %{}}
    end
  end

  defp reload(socket) do
    organization_id = socket.assigns.current_scope.organization_id
    sscc = Manufacturing.get_sscc_group!(organization_id, socket.assigns.sscc_id)

    socket
    |> assign(:sscc, sscc)
    |> assign(:products, Manufacturing.list_products(organization_id))
  end

  defp lookup_message(:invalid_gtin), do: "Enter a valid GTIN."
  defp lookup_message(:not_found), do: "This GTIN was not found on GS1."
  defp lookup_message(_reason), do: "GS1 verification is temporarily unavailable."

  def handle_info({:gln_selected, "relocate-origin-gln", party}, socket),
    do: {:noreply, update_relocate(socket, :from, party)}

  def handle_info({:gln_selected, "relocate-destination-gln", party}, socket),
    do: {:noreply, update_relocate(socket, :to, party)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp relocate(socket, relocate, params) do
    parties = %{
      from_gln: relocate.from.gln,
      from_company_name: relocate.from.company,
      from_address: relocate.from.address,
      to_gln: relocate.to.gln,
      to_company_name: relocate.to.company,
      to_address: relocate.to.address
    }

    case Manufacturing.relocate_shipper(
           socket.assigns.current_scope,
           socket.assigns.sscc.id,
           parties,
           params["reason"] || ""
         ) do
      {:ok, destination} ->
        socket
        |> put_flash(:info, "Regenerated as shipper #{destination.code}.")
        |> push_navigate(to: ~p"/manufacturer/aggregations/ssccs/#{destination.id}")

      {:error, reason} ->
        put_relocate_error(socket, params, relocate_message(reason))
    end
  end

  defp update_relocate(%{assigns: %{relocate: %{} = relocate}} = socket, key, party),
    do: assign(socket, :relocate, Map.put(relocate, key, party))

  defp update_relocate(socket, _key, _party), do: socket

  defp party(gln, company, address) when is_binary(gln) and gln != "",
    do: %{gln: gln, company: company || "", address: address || ""}

  defp party(_gln, _company, _address), do: nil

  defp put_relocate_error(socket, params, message) do
    form = to_form(params, as: :relocate, errors: [base: {message, []}])
    assign(socket, :relocate, %{socket.assigns.relocate | form: form})
  end

  defp relocate_message(:invalid_gln), do: "Enter 13-digit origin and destination GLNs."
  defp relocate_message(:same_party), do: "The origin and destination must be different."
  defp relocate_message(:reason_required), do: "Enter a reason."
  defp relocate_message(:repack_pending), do: "A change for this shipper is already in progress."
  defp relocate_message(reason), do: repack_message(reason)

  defp put_repack_error(socket, params, reason) do
    form =
      to_form(params,
        as: :repack,
        errors: [base: {repack_message(reason), []}]
      )

    assign(socket, :repack, %{
      serials: socket.assigns.sscc.packed_serials || [],
      form: form
    })
  end

  defp selected_repack_serials(form) do
    params = form.params || %{}
    data = if is_map(form.data), do: form.data, else: %{}

    params
    |> Map.get("serials", Map.get(data, "serials", []))
    |> List.wrap()
  end

  defp repackable?(%{status: "completed", pallet: nil} = sscc),
    do: (sscc.packed_serials || []) != []

  defp repackable?(_sscc), do: false

  defp repack_message(:reason_required), do: "Enter a reason."
  defp repack_message(:repack_pending), do: "This unpack is already in progress. Submit it again."

  defp repack_message(:shipper_in_use),
    do: "This shipper is on a pallet or shipment, so it cannot be unpacked."

  defp repack_message(:invalid_serials), do: "Choose serials that are still in this shipper."
  defp repack_message(:contents_unavailable), do: "This shipper's serials have no product GTIN."
  defp repack_message(:unconfigured), do: "GS1 is not connected for this organisation."
  defp repack_message(:not_found), do: "This shipper was not found."
  defp repack_message(:forbidden), do: "You cannot unpack shippers."

  defp repack_message(:response_mismatch),
    do: "GS1 returned a shipper that did not match this unpack."

  defp repack_message({:invalid, message}) when is_binary(message), do: message

  defp repack_message({:epcis_unbuildable, _reason}),
    do: "This shipper cannot be reported to PPB until its origin GLN is set."

  defp repack_message(_reason), do: "The shipper could not be unpacked."

  defp product_options(products), do: Enum.map(products, &{"#{&1.gtin} · #{&1.name}", &1.id})

  defp batch_options(batches),
    do: Enum.map(batches, &{"#{&1.product.gtin} · #{&1.batch_no}", &1.id})

  defp bulk_status_label(:owned), do: "Owned GTIN"
  defp bulk_status_label(:verified), do: "Verified"
  defp bulk_status_label(:failed), do: "Not ready"

  defp shipper_serials(sscc) do
    sscc.batches
    |> Enum.flat_map(& &1.serials)
    |> Enum.filter(&(&1.manufacturer_shipper_sscc_id == sscc.id))
    |> Enum.map(& &1.serial)
  end

  defp serial_count(batch, sscc_id),
    do: Enum.count(batch.serials, &(&1.manufacturer_shipper_sscc_id == sscc_id))

  defp product_label(sscc) do
    case sscc.batches do
      [%{product: %{name: name}} | _] -> name
      _ -> sscc.gtin || "—"
    end
  end

  def render(assigns) do
    default_back =
      if assigns.sscc.pallet,
        do: ~p"/manufacturer/aggregations/pallets/#{assigns.sscc.pallet.id}",
        else: ~p"/manufacturer/aggregations"

    assigns =
      assign(
        assigns,
        :back_path,
        ThamaniDawaWeb.ReturnTo.safe(assigns.return_param, default_back)
      )

    ~H"""
    <Layouts.manufacturer_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/manufacturer/aggregations"}
    >
      <.td_back_link
        id="sscc-back"
        to={@back_path}
        label={
          ThamaniDawaWeb.ReturnTo.label(
            @back_path,
            if(@sscc.pallet, do: "Back to Pallet", else: "Back to Aggregation")
          )
        }
      />
      <.td_page_header
        id="shipper-page-header"
        title={"Shipper #{@sscc.code}"}
        subtitle="The GTINs, batches, and serials packed in this shipper."
      >
        <:actions>
          <.td_button
            :if={!@sscc.pallet and @sscc.status == "completed"}
            id="ship-sscc"
            variant="primary"
            label="Ship this SSCC"
            glyph="truck"
            navigate={
              ~p"/manufacturer/shipments/new?#{[shipper_id: @sscc.id, return_to: ~p"/manufacturer/aggregations/ssccs/#{@sscc.id}"]}"
            }
          />
          <.td_button
            :if={repackable?(@sscc)}
            id="unpack-shipper"
            variant="secondary"
            label="Unpack into new shipper"
            phx-click="open_repack"
          />
          <.td_button
            :if={repackable?(@sscc)}
            id="relocate-shipper"
            variant="secondary"
            label="Change locations & regenerate"
            glyph="arrows-clockwise"
            phx-click="open_relocate"
          />
          <.td_button
            id="print-sscc-label"
            variant="secondary"
            label="Print label"
            glyph="printer"
            phx-click="print_label"
          />
        </:actions>
      </.td_page_header>

      <section id="shipper-sscc-summary" class="td-sscc-summary">
        <div class="td-sscc-summary-id">
          <p class="td-sec">Shipper SSCC</p>
          <div class="td-sscc-code-row">
            <p id="shipper-sscc-code">{@sscc.code}</p>
            <button
              type="button"
              id="shipper-sscc-copy"
              class="td-sscc-copy"
              aria-label="Copy SSCC"
              data-copy={@sscc.code}
              data-copied-for="3000"
              phx-click={JS.dispatch("td:copy")}
            >
              <span class="td-sscc-copy-icon" aria-hidden="true">
                <.td_icon name="clipboard" />
              </span>
              <span class="td-sscc-copy-done">Copied</span>
            </button>
          </div>
        </div>
        <span class="td-status-dot"><i></i> {String.replace(@sscc.status, "_", " ")}</span>
      </section>

      <.td_route
        id="sscc-route"
        from_name={@sscc.from_company_name}
        from_gln={@sscc.from_gln}
        to_name={@sscc.to_company_name}
        to_gln={@sscc.to_gln}
        compact={false}
      />
      <section :if={@repack_result} id="repack-result" class="td-card">
        <.td_card_header
          title={"Moved into shipper #{@repack_result.code}"}
          subtitle="Print the new label. Serials left in this shipper stay here."
        />
        <div class="td-row" style="padding: 16px 20px 20px">
          <.td_button
            id="open-repacked-shipper"
            variant="primary"
            label={"Open #{@repack_result.code}"}
            navigate={~p"/manufacturer/aggregations/ssccs/#{@repack_result.id}"}
          />
        </div>
      </section>

      <section id="sscc-contents" class="td-card">
        <.td_card_header title="Contents" subtitle="Batches and serials packed in this shipper." />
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
                <th class="is-num">Serials</th>
                <th><span class="sr-only">Actions</span></th>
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
                <td class="is-num">{number(serial_count(batch, @sscc.id))}</td>
                <td class="td-row-actions">
                  <.td_button
                    id={"sscc-batch-#{batch.id}-serials"}
                    variant="secondary"
                    label="View serials"
                    phx-click="view_serials"
                  />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
      <.modal :if={@mode == "gtin"} id="sscc-gtin-modal" show on_cancel={JS.push("cancel")}>
        <div class="p-6">
          <h2 class="text-xl font-semibold text-thamani-forest">Add a GTIN</h2><p class="mt-1 text-sm text-thamani-pewter">
            Owned GTINs are reused; new ones are verified against GS1.
          </p>

          <.form
            :if={is_nil(@verified_gtin)}
            for={@product_form}
            id="sscc-verify-gtin-form"
            phx-submit="verify_gtin"
            class="mt-5 space-y-4"
          >
            <.input field={@product_form[:gtin]} type="text" label="GTIN" required /><p
              :if={@lookup_error}
              class="text-sm text-red-600"
            >
              {@lookup_error}
            </p><div class="flex justify-end"><.button variant="primary">Verify GTIN</.button></div>
          </.form>

          <.form
            :if={@verified_gtin}
            for={@product_form}
            id="sscc-product-form"
            phx-submit="save_gtin"
            class="mt-5 space-y-4"
          >
            <.input field={@product_form[:gtin]} type="text" label="GTIN" disabled /><.input
              field={@product_form[:name]}
              type="text"
              label="Product name"
              required
            /><.td_textarea field={@product_form[:description]} label="Description" optional /><div class="flex justify-end">
              <.button variant="primary">Save GTIN</.button>
            </div>
          </.form>
        </div>
      </.modal>

      <.modal
        :if={@mode == "bulk_gtins"}
        id="sscc-bulk-gtins-modal"
        show
        on_cancel={JS.push("cancel")}
      >
        <div class="p-6">
          <p class="text-xs font-semibold uppercase tracking-wider text-thamani-pewter">
            Bulk GTINs
          </p>

          <h2 class="mt-1 text-xl font-semibold text-thamani-forest">
            {if @bulk_status == :review, do: "Review verification", else: "Upload GTINs"}
          </h2>

          <.form
            :if={@bulk_status in [:idle, :failed]}
            for={@bulk_form}
            id="sscc-bulk-gtins-form"
            phx-submit="verify_bulk_gtins"
            class="mt-5 space-y-4"
          >
            <.input
              field={@bulk_form[:gtins]}
              type="textarea"
              rows="10"
              label="GTINs"
              placeholder="One GTIN per line, or comma-separated"
              required
            />
            <p :if={@bulk_status == :failed} class="text-sm text-red-600">
              The GTIN list could not be verified. Try again.
            </p>

            <div class="flex justify-end">
              <.button variant="primary" phx-disable-with="Verifying...">Verify GTINs</.button>
            </div>
          </.form>

          <div
            :if={@bulk_status == :verifying}
            id="bulk-gtin-verifying"
            class="td-empty-state"
          >
            <.td_icon name="circle-notch" class="td-empty-state-icon motion-safe:animate-spin" />
            <p class="td-empty-state-title">Checking each GTIN against GS1…</p>
          </div>

          <div :if={@bulk_status == :review} id="bulk-gtin-review" class="mt-5 space-y-3">
            <div
              :for={result <- @bulk_results}
              id={"bulk-gtin-#{result.code}"}
              class="flex items-center justify-between gap-3"
              style="padding:12px 0;border-bottom:1px solid var(--color-td-hairline)"
            >
              <div>
                <p class="td-mono">{result.code}</p>

                <p class="td-note">{result.name}</p>
              </div>

              <span class={[
                "td-status-dot",
                result.status == :failed && "is-danger",
                result.status == :verified && "is-success"
              ]}>
                <i></i> {bulk_status_label(result.status)}
              </span>
            </div>

            <div class="flex justify-end gap-2 pt-3">
              <.td_button
                variant="secondary"
                label="Back"
                phx-click="open"
                phx-value-mode="bulk_gtins"
              />
              <.td_button
                id="save-bulk-gtins"
                variant="primary"
                label="Save ready GTINs"
                phx-click="save_bulk_gtins"
              />
            </div>
          </div>
        </div>
      </.modal>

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
      <.td_modal
        :if={@repack}
        id="unpack-shipper-modal"
        show
        title="Unpack into a new shipper"
        subtitle="GS1 mints a new SSCC for the serials you move. This shipper keeps its code."
        on_cancel={JS.push("close_repack")}
      >
        <:body>
          <.form
            for={@repack.form}
            id="unpack-shipper-form"
            phx-submit="save_repack"
            class="td-stack"
          >
            <p class="td-note">
              Destination stays {@sscc.to_company_name || @sscc.to_gln || "the current consignee"}.
              Unpacking and the new pack are reported to PPB.
            </p>

            <div id="unpack-serials" class="td-stack" style="gap: 8px">
              <label
                :for={serial <- @repack.serials}
                id={"unpack-serial-#{serial}"}
                class="td-check"
              >
                <input
                  type="checkbox"
                  name="repack[serials][]"
                  value={serial}
                  checked={serial in selected_repack_serials(@repack.form)}
                /> <span class="td-mono">{serial}</span>
              </label>
            </div>

            <.td_textarea
              field={@repack.form[:reason]}
              id="unpack-reason"
              label="Reason"
              placeholder="For example, packed into the wrong shipper"
              required
            />
            <div class="td-ban is-warning">
              <.td_icon name="warning" />
              <span>
                This uses one serialisation-plan unit. An empty shipper stays on record and cannot be shipped.
              </span>
            </div>

            <p
              :for={{message, _opts} <- Keyword.get_values(@repack.form.errors, :base)}
              id="unpack-shipper-error"
              class="td-field-error"
            >
              {message}
            </p>
          </.form>
        </:body>

        <:footer>
          <.td_button label="Cancel" phx-click="close_repack" />
          <.td_button
            id="confirm-unpack-shipper"
            variant="primary"
            label="Unpack selected serials"
            type="submit"
            form="unpack-shipper-form"
            phx-disable-with="Unpacking..."
          />
        </:footer>
      </.td_modal>

      <.td_modal
        :if={@relocate}
        id="relocate-shipper-modal"
        title="Change locations & regenerate"
        subtitle="GS1 mints a new SSCC with the new locations. Every serial moves into it."
        on_cancel={JS.push("close_relocate")}
      >
        <:body>
          <div class="td-stack">
            <.td_route
              id="relocate-route"
              from_name={@relocate.from && @relocate.from.company}
              from_gln={@relocate.from && @relocate.from.gln}
              to_name={@relocate.to && @relocate.to.company}
              to_gln={@relocate.to && @relocate.to.gln}
              to_fallback="Choose a destination below"
            />

            <.live_component
              module={GlnField}
              id="relocate-origin-gln"
              name="relocate[from_gln]"
              label="Origin (ship from)"
              scope={:sites}
              organization_id={@current_scope.organization_id}
              api_token={Organizations.gs1_api_key(@current_scope.organization_id)}
              selected={@relocate.from}
              required
            />

            <.live_component
              module={GlnField}
              id="relocate-destination-gln"
              name="relocate[to_gln]"
              label="Destination"
              organization_id={@current_scope.organization_id}
              api_token={Organizations.gs1_api_key(@current_scope.organization_id)}
              exclude_gln={@relocate.from && @relocate.from.gln}
              selected={@relocate.to}
              required
            />

            <.form
              for={@relocate.form}
              id="relocate-shipper-form"
              phx-submit="save_relocate"
              class="td-stack"
            >
              <.td_textarea
                field={@relocate.form[:reason]}
                id="relocate-reason"
                label="Reason"
                placeholder="For example, wrong destination GLN"
                required
              />
              <div class="td-ban is-warning">
                <.td_icon name="warning" />
                <span>
                  All {number(length(@sscc.packed_serials || []))} serials move to the new SSCC, and the unpack and new pack are reported to PPB.
                  This uses one serialisation-plan unit. Shipper {@sscc.code} stays on record, empty, and cannot be shipped.
                </span>
              </div>
              <p
                :for={{message, _opts} <- Keyword.get_values(@relocate.form.errors, :base)}
                id="relocate-shipper-error"
                class="td-field-error"
              >
                {message}
              </p>
            </.form>
          </div>
        </:body>

        <:footer>
          <.td_button label="Cancel" phx-click="close_relocate" />
          <.td_button
            id="confirm-relocate-shipper"
            variant="primary"
            label="Regenerate shipper"
            type="submit"
            form="relocate-shipper-form"
            phx-disable-with="Regenerating..."
          />
        </:footer>
      </.td_modal>

      <ThamaniDawaWeb.ManufacturerSsccLive.SerialsModal.modal
        :if={@serials_open?}
        id="sscc-shipper-serials-modal"
        id_prefix="sscc-shipper-serials"
        sscc={@sscc}
        serials={shipper_serials(@sscc)}
        serial_count={length(shipper_serials(@sscc))}
        on_cancel={JS.push("close_serials")}
      />

      <Label.modal
        :if={@label?}
        sscc={@sscc}
        product_name={product_label(@sscc)}
        on_cancel={JS.push("close_label")}
      />
    </Layouts.manufacturer_shell>
    """
  end
end
