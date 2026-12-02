defmodule ThamaniDawaWeb.DistributorReceiveLive.New do
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Distributor.GlnLookup
  alias ThamaniDawa.GoodsReceipts
  alias ThamaniDawa.GoodsReceipts.SsccContents
  alias ThamaniDawa.Organizations
  alias ThamaniDawa.Products
  alias ThamaniDawaWeb.DistributorReceiveLive.ReceivingSite
  alias ThamaniDawaWeb.LiveAuthorization

  @doc_types [
    {"Delivery note", "delivery_note"},
    {"Invoice", "invoice"},
    {"Certificate of analysis", "coa"},
    {"Purchase order", "po"},
    {"Other", "other"}
  ]

  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    case ReceivingSite.fetch(scope) do
      {:ok, site} ->
        {:ok,
         socket
         |> assign(:page_title, "Receive stock")
         |> assign(:site, site)
         |> assign(:products, Products.list_products(scope.organization_id))
         |> assign(:doc_type_options, @doc_types)
         |> assign(:doc_types, %{})
         |> allow_upload(:documents,
           accept: ~w(.pdf .jpg .jpeg .png .webp),
           max_entries: 10,
           max_file_size: 10_000_000,
           auto_upload: true
         )
         |> reset_flow()}

      :error ->
        {:ok,
         socket
         |> put_flash(:warning, "Select a warehouse before receiving stock.")
         |> push_navigate(to: ~p"/distributor/receiving")}
    end
  end

  defp reset_flow(socket) do
    socket
    |> assign(:step, :scan)
    |> assign(:scan_form, to_form(%{"sscc" => ""}, as: :scan))
    |> assign(:scan_error, nil)
    |> assign(:looking_up?, false)
    |> assign(:contents, nil)
    |> assign(:open, MapSet.new())
    |> assign(:origin_gln, "")
    |> assign(:origin_check, :idle)
    |> assign(:manual_form, nil)
    |> assign(:manual_error, nil)
  end

  def handle_event("lookup", %{"scan" => %{"sscc" => raw}}, socket) do
    sscc = String.trim(raw)
    api_token = Organizations.gs1_api_key(socket.assigns.current_scope.organization_id)

    {:noreply,
     socket
     |> assign(:scan_form, to_form(%{"sscc" => sscc}, as: :scan))
     |> assign(:scan_error, nil)
     |> assign(:looking_up?, true)
     |> start_async(:lookup, fn -> {sscc, SsccContents.resolve(sscc, api_token: api_token)} end)}
  end

  def handle_event("toggle_unit", %{"sscc" => sscc}, socket) do
    open = socket.assigns.open

    open =
      if MapSet.member?(open, sscc), do: MapSet.delete(open, sscc), else: MapSet.put(open, sscc)

    {:noreply, assign(socket, :open, open)}
  end

  def handle_event("toggle_all", _params, socket) do
    %{contents: contents, open: open} = socket.assigns

    open = if all_open?(contents, open), do: MapSet.new(), else: MapSet.new(row_keys(contents))

    {:noreply, assign(socket, :open, open)}
  end

  def handle_event("check_origin", %{"origin" => %{"gln" => raw}}, socket) do
    {:noreply, check_origin(socket, String.trim(raw))}
  end

  def handle_event("set_doc_type", %{"doc_types" => types}, socket) do
    {:noreply, assign(socket, :doc_types, Map.merge(socket.assigns.doc_types, types))}
  end

  def handle_event("validate_docs", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_doc", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :documents, ref)}
  end

  def handle_event("back", _params, socket), do: {:noreply, reset_flow(socket)}

  def handle_event("manual_change", %{"manual" => params}, socket) do
    {:noreply, assign(socket, :manual_form, to_form(params, as: :manual))}
  end

  def handle_event("receive", _params, socket) do
    case matched_origin(socket) do
      {:ok, origin} ->
        %{current_scope: scope, site: site, contents: contents} = socket.assigns
        finish(socket, GoodsReceipts.receive_sscc(scope, site, contents, origin))

      :error ->
        {:noreply, put_flash(socket, :error, "Enter and verify the sender's GLN first.")}
    end
  end

  def handle_event("receive_manual", %{"manual" => params}, socket) do
    socket = assign(socket, :manual_form, to_form(params, as: :manual))

    case matched_origin(socket) do
      {:ok, origin} ->
        %{current_scope: scope, site: site} = socket.assigns
        finish(socket, GoodsReceipts.receive_manual(scope, site, manual_entry(params), origin))

      :error ->
        {:noreply, put_flash(socket, :error, "Enter and verify the sender's GLN first.")}
    end
  end

  def handle_async(:lookup, {:ok, {_sscc, {:ok, contents}}}, socket) do
    socket =
      socket
      |> assign(:looking_up?, false)
      |> assign(:step, :check)
      |> assign(:contents, contents)
      |> assign(:open, MapSet.new())

    socket =
      case contents.origin do
        %{gln: gln} when is_binary(gln) -> check_origin(socket, gln)
        _ -> socket
      end

    {:noreply, socket}
  end

  def handle_async(:lookup, {:ok, {sscc, {:error, :not_found}}}, socket) do
    {:noreply,
     socket
     |> assign(:looking_up?, false)
     |> assign(:step, :manual)
     |> assign(
       :manual_form,
       to_form(%{"sscc" => sscc, "quantity" => "", "serials" => ""}, as: :manual)
     )}
  end

  def handle_async(:lookup, {:ok, {_sscc, {:error, reason}}}, socket) do
    {:noreply, socket |> assign(:looking_up?, false) |> assign(:scan_error, lookup_error(reason))}
  end

  def handle_async(:lookup, {:exit, _reason}, socket) do
    {:noreply,
     socket |> assign(:looking_up?, false) |> assign(:scan_error, lookup_error(:unavailable))}
  end

  def handle_async(:origin, {:ok, {gln, {:ok, resolved}}}, socket) do
    if socket.assigns.origin_gln == gln,
      do: {:noreply, assign(socket, :origin_check, {:matched, resolved})},
      else: {:noreply, socket}
  end

  def handle_async(:origin, {:ok, {gln, {:error, _reason}}}, socket) do
    if socket.assigns.origin_gln == gln,
      do: {:noreply, assign(socket, :origin_check, :not_found)},
      else: {:noreply, socket}
  end

  def handle_async(:origin, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :origin_check, :unavailable)}

  defp check_origin(socket, gln) do
    socket = assign(socket, :origin_gln, gln)

    cond do
      gln == "" ->
        assign(socket, :origin_check, :idle)

      not Regex.match?(~r/^\d{13}$/, gln) ->
        assign(socket, :origin_check, {:invalid, "A GLN is 13 digits."})

      gln == socket.assigns.site.gln ->
        assign(socket, :origin_check, {:invalid, "That is this warehouse's own GLN."})

      true ->
        socket
        |> assign(:origin_check, :checking)
        |> start_async(:origin, fn -> {gln, GlnLookup.resolve_party(gln)} end)
    end
  end

  defp matched_origin(%{assigns: %{origin_check: {:matched, resolved}}}), do: {:ok, resolved}
  defp matched_origin(_socket), do: :error

  defp finish(socket, {:ok, receipt}) do
    store_documents(socket, receipt)

    {:noreply,
     socket
     |> put_flash(:info, receipt_message(receipt))
     |> push_navigate(to: ~p"/distributor/receiving/#{receipt.id}")}
  end

  defp finish(socket, {:error, :forbidden}), do: LiveAuthorization.deny(socket)

  defp finish(socket, {:error, reason}) do
    socket =
      if socket.assigns.step == :manual,
        do: assign(socket, :manual_error, receive_error(reason)),
        else: put_flash(socket, :error, receive_error(reason))

    {:noreply, socket}
  end

  defp store_documents(socket, receipt) do
    user_id = socket.assigns.current_scope.user.id
    types = socket.assigns.doc_types

    consume_uploaded_entries(socket, :documents, fn %{path: path}, entry ->
      doc_type = types |> Map.get(entry.ref, "other") |> doc_type_atom()
      {:ok, GoodsReceipts.store_attachment!(receipt, doc_type, path, entry, user_id)}
    end)
  end

  defp doc_type_atom(value) do
    Enum.find_value(@doc_types, :other, fn {_label, key} ->
      if key == value, do: String.to_existing_atom(key)
    end)
  end

  defp manual_entry(params) do
    %{
      product_id: parse_int(params["product_id"]),
      batch_no: params["batch_no"],
      expiry_date: parse_date(params["expiry_date"]),
      production_date: parse_date(params["production_date"]),
      quantity: parse_int(params["quantity"]),
      sscc: params["sscc"],
      serials: String.split(params["serials"] || "", ~r/[\s,]+/, trim: true)
    }
  end

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp parse_int(_value), do: nil

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_date(_value), do: nil

  defp receipt_message(%{needs_review: true} = receipt),
    do: "#{receipt.number} received and marked Needs review."

  defp receipt_message(receipt), do: "#{receipt.number} received into stock."

  defp lookup_error(:invalid), do: "An SSCC is 18 digits with a valid check digit."
  defp lookup_error(_reason), do: "GS1 Kenya couldn't be reached. Try again in a moment."

  defp receive_error(:already_received),
    do: "This SSCC, or stock in it, has already been received."

  defp receive_error(:expired_stock),
    do: "Some of this stock has expired, so nothing was received."

  defp receive_error(:lot_conflict),
    do: "A lot in stock has different details, so nothing was received."

  defp receive_error(:product_required), do: "Choose the product."
  defp receive_error(:invalid_sscc), do: "The SSCC is not valid."
  defp receive_error(:batch_required), do: "Enter the batch number."
  defp receive_error(:expiry_required), do: "Enter the expiry date."
  defp receive_error(:quantity_required), do: "Enter the serials or a quantity."
  defp receive_error(:origin_required), do: "Enter and verify the sender's GLN first."

  defp receive_error({:epcis, _reason}),
    do: "The receiving event couldn't be created, so nothing was received."

  defp receive_error(_reason), do: "The stock couldn't be received."

  defp step_state(current, step) do
    order = [:scan, :check, :done]
    current = if current == :manual, do: :check, else: current
    ci = Enum.find_index(order, &(&1 == current))
    si = Enum.find_index(order, &(&1 == step))

    cond do
      si < ci -> "done"
      si == ci -> "current"
      true -> "upcoming"
    end
  end

  defp origin_hint(:idle), do: "The GLN of the company that sent this stock."
  defp origin_hint(:checking), do: "Checking…"
  defp origin_hint({:matched, resolved}), do: "#{resolved.company}#{address(resolved)}"
  defp origin_hint(:not_found), do: "No company found for this GLN."
  defp origin_hint(:unavailable), do: "The GLN couldn't be checked. Try again."
  defp origin_hint({:invalid, message}), do: message

  defp address(%{address: address}) when is_binary(address) and address != "", do: " · #{address}"
  defp address(_resolved), do: ""

  defp origin_state({:matched, _}), do: "default"
  defp origin_state(:idle), do: "default"
  defp origin_state(:checking), do: "default"
  defp origin_state(_check), do: "error"

  defp source_label(:platform), do: "Thamani Dawa"
  defp source_label(_source), do: "GS1 Kenya"

  defp sender_name({:matched, resolved}), do: resolved.company
  defp sender_name(_origin_check), do: "Sender awaiting verification"

  defp sender_verified?({:matched, _resolved}), do: true
  defp sender_verified?(_origin_check), do: false

  defp row_keys(contents) do
    line_keys = for {_line, i} <- Enum.with_index(contents.lines), do: "#{contents.sscc}:#{i}"
    line_keys ++ Enum.map(contents.cases, & &1.sscc)
  end

  defp all_open?(contents, open) do
    keys = row_keys(contents)
    keys != [] and Enum.all?(keys, &MapSet.member?(open, &1))
  end

  defp product_count(contents) do
    contents |> SsccContents.all_lines() |> Enum.uniq_by(& &1.gtin) |> length()
  end

  defp batch_count(contents) do
    contents |> SsccContents.all_lines() |> Enum.uniq_by(&{&1.gtin, &1.batch_no}) |> length()
  end

  defp earliest_expiry(contents) do
    contents
    |> SsccContents.all_lines()
    |> Enum.map(& &1.expiry_date)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(Date, fn -> nil end)
  end

  defp in_date?(contents) do
    case earliest_expiry(contents) do
      nil -> true
      date -> Date.compare(date, Date.utc_today()) != :lt
    end
  end

  defp checks_pass?(origin_check, contents),
    do: sender_verified?(origin_check) and in_date?(contents)

  defp check_class(true), do: "is-pass"
  defp check_class(false), do: "is-pending"

  defp check_icon(true), do: "check"
  defp check_icon(false), do: "warning"

  defp format_month(nil), do: "—"
  defp format_month(date), do: Calendar.strftime(date, "%b %Y")

  defp months_left(date) do
    today = Date.utc_today()
    months = (date.year - today.year) * 12 + date.month - today.month
    if months < 0, do: "expired", else: "#{months} mo"
  end

  defp kind_label(:pallet), do: "Pallet"
  defp kind_label(:case), do: "Shipper"
  defp kind_label(_kind), do: "SSCC"

  defp upload_error(:too_large), do: "Larger than 10 MB."
  defp upload_error(:not_accepted), do: "Use a PDF or a photo."
  defp upload_error(:too_many_files), do: "Up to 10 files."
  defp upload_error(_error), do: "Couldn't upload."

  def render(assigns) do
    ~H"""
    <Layouts.distributor_shell
      flash={@flash}
      current_scope={@current_scope}
      current_path={~p"/distributor/receiving"}
      back={~p"/distributor/receiving"}
      back_label="Receive"
      crumb="Receive stock"
      crumb_parent="Receive"
    >
      <section class="td-recipe" id="distributor-receive-new">
        <.td_page_header
          title="Receive stock"
          subtitle={"Into #{@site.name}. Scan a pallet or shipper; its contents come with it."}
        />

        <div class="td-pad">
          <div class="td-steps" id="receive-steps">
            <.td_step number={1} label="Scan SSCC" state={step_state(@step, :scan)} />
            <.td_step number={2} label="Check contents" state={step_state(@step, :check)} />
            <.td_step number={3} label="Done" state={step_state(@step, :done)} />
          </div>

          <section :if={@step == :scan} class="td-card" id="scan-card">
            <.td_card_header
              title="Scan SSCC"
              subtitle="Scan the label on the pallet or shipper, or type its 18 digits."
            />
            <.form for={@scan_form} id="scan-form" phx-submit="lookup" class="td-pad">
              <.td_input
                field={@scan_form[:sscc]}
                label="Pallet or shipper SSCC"
                inputmode="numeric"
                autocomplete="off"
                state={if @scan_error, do: "error", else: "default"}
                hint={@scan_error}
              />
              <div class="td-actions">
                <.td_button
                  id="lookup-sscc"
                  type="submit"
                  variant="primary"
                  size="lg"
                  label={if @looking_up?, do: "Looking up…", else: "Look up"}
                  disabled={@looking_up?}
                />
              </div>
            </.form>
          </section>

          <div :if={@step == :check} class="td-receive-layout" id="check-card">
            <div class="td-receive-main">
              <section class="td-card" id="receive-summary">
                <.td_card_header
                  title={"#{kind_label(@contents.kind)} #{@contents.sscc}"}
                  subtitle={"From the dispatch record on #{source_label(@contents.source)}"}
                >
                  <:actions>
                    <.td_badge
                      tone={if sender_verified?(@origin_check), do: "success", else: "warning"}
                      label={
                        if sender_verified?(@origin_check),
                          do: "Sender verified",
                          else: "Verify sender"
                      }
                    />
                  </:actions>
                </.td_card_header>

                <div class="td-receive-route" id="receive-route">
                  <div class="td-receive-party">
                    <span class="td-receive-party-icon"><.td_icon name="factory" /></span>
                    <div>
                      <span>From</span>
                      <strong>{sender_name(@origin_check)}</strong>
                      <small>
                        <span :if={@origin_gln != ""} class="td-mono">GLN {@origin_gln}</span>
                        <button
                          :if={sender_verified?(@origin_check)}
                          type="button"
                          id="change-sender"
                          class="td-receive-link"
                          phx-click={JS.toggle(to: "#origin-form")}
                        >
                          Not this sender?
                        </button>
                      </small>
                    </div>
                  </div>
                  <span class="td-receive-route-arrow" aria-hidden="true"><.td_icon name="arrow-right" /></span>
                  <div class="td-receive-party">
                    <span class="td-receive-party-icon is-destination"><.td_icon name="warehouse" /></span>
                    <div>
                      <span>Receiving into</span>
                      <strong>{@site.name}</strong>
                      <small class="td-mono">GLN {@site.gln}</small>
                    </div>
                  </div>
                </div>

                <.sender_form
                  origin_gln={@origin_gln}
                  origin_check={@origin_check}
                  hidden={sender_verified?(@origin_check)}
                />

                <div class="td-receive-glance" id="receive-glance">
                  <div>
                    <span>Units</span>
                    <strong>{SsccContents.unit_count(@contents)}</strong>
                  </div>
                  <div>
                    <span>Shippers</span>
                    <strong>{length(@contents.cases)}</strong>
                  </div>
                  <div>
                    <span>Products</span>
                    <strong>
                      {product_count(@contents)}<small>· {batch_count(@contents)} {if batch_count(
                                                                                        @contents
                                                                                      ) == 1,
                                                                                      do: "batch",
                                                                                      else: "batches"}</small>
                    </strong>
                  </div>
                  <div>
                    <span>Earliest expiry</span>
                    <strong>
                      {format_month(earliest_expiry(@contents))}<small :if={
                        earliest_expiry(@contents)
                      }>{months_left(earliest_expiry(@contents))}</small>
                    </strong>
                  </div>
                </div>
              </section>

              <section class="td-card" id="receive-contents">
                <.td_card_header title="Contents" subtitle="Expand a row to see its serial numbers.">
                  <:actions>
                    <.td_button
                      id="toggle-all-units"
                      label={if all_open?(@contents, @open), do: "Collapse all", else: "Expand all"}
                      phx-click="toggle_all"
                    />
                  </:actions>
                </.td_card_header>
                <p :if={@contents.source == :gs1} class="td-pad td-note" id="gs1-flat-note">
                  GS1 Kenya lists the serials in this SSCC but not the shippers inside it.
                </p>
                <.td_sscc_tree id="contents-tree" contents={@contents} open={@open} />
              </section>
            </div>

            <aside class="td-receive-rail">
              <section class="td-card">
                <.td_card_header
                  title="Before you receive"
                  subtitle={
                    if checks_pass?(@origin_check, @contents),
                      do: "All checks pass",
                      else: "Resolve the items below"
                  }
                />
                <div class="td-receive-rail-body">
                  <ul class="td-receive-checks" id="receive-checks">
                    <li class={check_class(sender_verified?(@origin_check))}>
                      <span class="td-receive-check-mark"><.td_icon name={
                        check_icon(sender_verified?(@origin_check))
                      } /></span>
                      <span>
                        Sender verified <small>{origin_hint(@origin_check)}</small>
                      </span>
                    </li>
                    <li class={check_class(in_date?(@contents))}>
                      <span class="td-receive-check-mark"><.td_icon name={
                        check_icon(in_date?(@contents))
                      } /></span>
                      <span>
                        No expired stock
                        <small>
                          {if in_date?(@contents),
                            do: "Every batch is in date",
                            else: "Expired stock can't be received"}
                        </small>
                      </span>
                    </li>
                  </ul>

                  <.documents_field {assigns} />
                </div>
                <div class="td-receive-rail-foot" id="receive-confirmation">
                  <.td_button
                    id="receive-sscc"
                    variant="primary"
                    size="lg"
                    label={"Receive #{SsccContents.unit_count(@contents)} units"}
                    phx-click="receive"
                    phx-disable-with="Receiving…"
                    disabled={!sender_verified?(@origin_check)}
                  />
                  <.td_button id="back-to-scan" label="Scan another SSCC" phx-click="back" />
                  <p class="td-note">
                    {SsccContents.unit_count(@contents)} units will be added to {@site.name}.
                  </p>
                </div>
              </section>
            </aside>
          </div>

          <section :if={@step == :manual} class="td-card" id="manual-card">
            <.td_card_header
              title="Enter contents by hand"
              subtitle="GS1 Kenya doesn't know this SSCC. The receipt will be marked Needs review."
            />
            <.form
              for={@manual_form}
              id="manual-form"
              phx-change="manual_change"
              phx-submit="receive_manual"
              class="td-pad"
            >
              <div class="td-form-grid">
                <.td_select
                  field={@manual_form[:product_id]}
                  label="Product"
                  prompt="Choose a product"
                  options={Enum.map(@products, &{&1.generic_name, &1.id})}
                />
                <.td_input field={@manual_form[:sscc]} label="SSCC" inputmode="numeric" />
                <.td_input field={@manual_form[:batch_no]} label="Batch" />
                <.date_picker field={@manual_form[:expiry_date]} label="Expiry date" min="today" />
                <.date_picker
                  field={@manual_form[:production_date]}
                  label="Production date (optional)"
                  max="today"
                />
                <.td_input
                  field={@manual_form[:quantity]}
                  label="Quantity"
                  type="number"
                  hint="Leave empty when you list the serials."
                />
              </div>
              <.td_textarea
                field={@manual_form[:serials]}
                label="Serials (optional)"
                rows="3"
                placeholder="One per line, or separated by commas"
              />
              <p :if={@manual_error} class="td-field-error" id="manual-error">{@manual_error}</p>
            </.form>
            <div class="td-receive-extras">
              <.sender_form origin_gln={@origin_gln} origin_check={@origin_check} hidden={false} />
              <div class="td-pad"><.documents_field {assigns} /></div>
            </div>
            <div class="td-pad td-actions">
              <.td_button id="manual-back" label="Back" phx-click="back" />
              <.td_button
                id="receive-manual"
                type="submit"
                form="manual-form"
                variant="primary"
                label="Receive and flag for review"
                phx-disable-with="Receiving…"
                disabled={!match?({:matched, _}, @origin_check)}
              />
            </div>
          </section>
        </div>
      </section>
    </Layouts.distributor_shell>
    """
  end

  attr :origin_gln, :string, required: true
  attr :origin_check, :any, required: true
  attr :hidden, :boolean, default: false

  defp sender_form(assigns) do
    ~H"""
    <.form
      for={%{}}
      as={:origin}
      id="origin-form"
      class="td-receive-origin"
      style={@hidden && "display: none"}
      phx-change="check_origin"
    >
      <.td_input
        id="origin-gln"
        name="origin[gln]"
        value={@origin_gln}
        label="Sender GLN"
        inputmode="numeric"
        phx-debounce="300"
        state={origin_state(@origin_check)}
        hint={origin_hint(@origin_check)}
      />
    </.form>
    """
  end

  defp documents_field(assigns) do
    ~H"""
    <div class="td-receive-documents" id="receive-documents">
      <p class="td-receive-documents-label">
        Supporting documents <span>· optional</span>
      </p>
      <form id="documents-form" phx-change="validate_docs" phx-submit="validate_docs">
        <label
          class="td-dropzone"
          for={@uploads.documents.ref}
          phx-drop-target={@uploads.documents.ref}
        >
          <span><strong>Drop files</strong> or click to browse</span>
          <span class="td-note">Delivery note, invoice, CoA · PDF or photo</span>
          <.live_file_input upload={@uploads.documents} class="sr-only" />
        </label>
        <p :for={err <- upload_errors(@uploads.documents)} class="td-field-error">
          {upload_error(err)}
        </p>
      </form>

      <form
        :if={@uploads.documents.entries != []}
        id="doc-types-form"
        phx-change="set_doc_type"
        class="td-receive-doc-list"
      >
        <div :for={entry <- @uploads.documents.entries} id={"doc-#{entry.ref}"} class="td-receive-doc">
          <div class="td-receive-doc-name">
            <span>{entry.client_name}</span>
            <span :for={err <- upload_errors(@uploads.documents, entry)} class="td-field-error">
              {upload_error(err)}
            </span>
          </div>
          <.td_select
            id={"doc-type-#{entry.ref}"}
            name={"doc_types[#{entry.ref}]"}
            value={Map.get(@doc_types, entry.ref, "other")}
            options={@doc_type_options}
          />
          <.td_icon_button
            id={"remove-doc-#{entry.ref}"}
            label="Remove"
            phx-click={JS.push("cancel_doc", value: %{ref: entry.ref})}
          >
            <:icon><.td_icon name="x" /></:icon>
          </.td_icon_button>
        </div>
      </form>
    </div>
    """
  end
end
