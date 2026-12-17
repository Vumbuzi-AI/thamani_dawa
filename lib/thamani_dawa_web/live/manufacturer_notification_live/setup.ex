defmodule ThamaniDawaWeb.ManufacturerNotificationLive.Setup do
  @moduledoc """
  Sets up one email rule, one question at a time, then shows a review with
  the real email as it will be sent. Every answer is saved as a draft.
  """

  use ThamaniDawaWeb, :live_view

  alias ThamaniDawa.Notifications

  import ThamaniDawaWeb.NotificationLive.Helpers
  alias ThamaniDawa.Notifications.{Content, Email, EmailCheck, Wording}

  @steps ~w(when products who files review)
  @journey [
    {"serials_created", "Serials created", "A batch gets its serial numbers", "qr-code"},
    {"shipper_packed", "Shipper packed", "A shipper is sealed", "package"},
    {"pallet_built", "Pallet built", "Shippers are stacked on a pallet", "stack"},
    {"dispatched", "Dispatched", "A shipment leaves your site", "truck"}
  ]

  defp distributor_journey do
    [
      {"stock_received", "Stock received", "Stock is posted at your site", "download-simple"},
      {"shipment_dispatched", "Shipment dispatched", "A shipment leaves your site", "truck"}
    ]
  end

  def mount(%{"id" => id}, session, socket) do
    org_id = socket.assigns.current_scope.organization_id
    portal = notification_portal(session)
    rule = Notifications.get_rule!(org_id, id, portal)

    {:ok,
     socket
     |> assign(:notification_portal, portal)
     |> assign(:page_title, "Email rule")
     |> assign(:rule, rule)
     |> assign(:org_name, Notifications.organization_name(org_id))
     |> assign(:products, Notifications.list_products(org_id, portal))
     |> assign(:product_query, "")
     |> assign(:email_input, "")
     |> assign(:email_error, nil)
     |> assign(:email_suggestion, nil)
     |> assign(:modal, nil)
     |> assign(:modal_snapshot, nil)
     |> assign(:confirming_delete, false)
     |> assign(:done, false)
     |> assign(:journey, if(portal == :distributor, do: distributor_journey(), else: @journey))
     |> assign_preview()}
  end

  def handle_params(params, _url, socket) do
    step =
      if params["step"] in @steps, do: params["step"], else: initial_step(socket.assigns.rule)

    flow = if params["flow"] == "quick", do: ~w(who files review), else: @steps
    {:noreply, assign(socket, step: step, flow: flow, quick?: params["flow"] == "quick")}
  end

  defp initial_step(%{status: "draft", recipients: []}), do: "who"
  defp initial_step(_rule), do: "review"

  def handle_event("set_trigger", %{"choice" => trigger}, socket) do
    if trigger in Notifications.triggers(socket.assigns.notification_portal),
      do: {:noreply, save(socket, %{trigger: trigger})},
      else: {:noreply, socket}
  end

  def handle_event("set_grouping", %{"choice" => grouping}, socket) do
    {:noreply, save(socket, %{grouping: grouping})}
  end

  def handle_event("products_all", _, socket), do: {:noreply, save(socket, %{all_products: true})}

  def handle_event("products_some", _, socket),
    do: {:noreply, save(socket, %{all_products: false})}

  def handle_event("product_search", %{"q" => q}, socket) do
    {:noreply, assign(socket, :product_query, q)}
  end

  def handle_event("add_product", %{"id" => id}, socket) do
    ids = Enum.uniq(socket.assigns.rule.product_ids ++ [String.to_integer(id)])
    {:noreply, socket |> assign(:product_query, "") |> save(%{product_ids: ids})}
  end

  def handle_event("remove_product", %{"id" => id}, socket) do
    ids = List.delete(socket.assigns.rule.product_ids, String.to_integer(id))
    {:noreply, save(socket, %{product_ids: ids})}
  end

  def handle_event("email_change", %{"email" => email}, socket) do
    {:noreply, assign(socket, email_input: email, email_error: nil, email_suggestion: nil)}
  end

  def handle_event("add_email", %{"email" => raw}, socket) do
    emails =
      raw |> String.split([",", ";", " ", "\n"], trim: true) |> Enum.map(&String.downcase/1)

    cond do
      emails == [] ->
        {:noreply, socket}

      bad = Enum.find(emails, &(not EmailCheck.valid?(&1))) ->
        {:noreply,
         assign(socket,
           email_input: raw,
           email_error: "#{bad} doesn't look like an email address. Check the spelling."
         )}

      suggestion = Enum.find_value(emails, &EmailCheck.suggestion/1) ->
        {:noreply, assign(socket, email_input: raw, email_suggestion: suggestion)}

      true ->
        {:noreply, add_recipients(socket, emails)}
    end
  end

  def handle_event("use_suggestion", _, socket) do
    {:noreply, add_recipients(socket, [socket.assigns.email_suggestion])}
  end

  def handle_event("keep_typed", _, socket) do
    emails =
      socket.assigns.email_input
      |> String.split([",", ";", " ", "\n"], trim: true)
      |> Enum.map(&String.downcase/1)

    {:noreply, add_recipients(socket, emails)}
  end

  def handle_event("remove_email", %{"email" => email}, socket) do
    {:noreply, save(socket, %{recipients: List.delete(socket.assigns.rule.recipients, email)})}
  end

  def handle_event("set_csv", %{"choice" => value}, socket) do
    attach? = value == "true" or socket.assigns.rule.trigger == "serials_created"
    {:noreply, save(socket, %{attach_csv: attach?})}
  end

  def handle_event("message_change", %{"message" => message}, socket) do
    rule = socket.assigns.rule
    default = Wording.default_message(rule.trigger, rule.grouping)
    value = if String.trim(message) == String.trim(default), do: nil, else: message
    {:noreply, save(socket, %{message: value})}
  end

  def handle_event("reset_message", _, socket) do
    {:noreply, save(socket, %{message: nil})}
  end

  def handle_event("go", %{"step" => step}, socket) when step in @steps do
    {:noreply, patch_step(socket, step)}
  end

  def handle_event("next", _, socket) do
    case next_block(socket.assigns.step, socket.assigns.rule) do
      nil -> {:noreply, patch_step(socket, next_step(socket.assigns.flow, socket.assigns.step))}
      message -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("change", %{"step" => step}, socket)
      when step in @steps or step == "message" do
    {:noreply, assign(socket, modal: step, modal_snapshot: socket.assigns.rule)}
  end

  def handle_event("modal_done", _, socket) do
    case next_block(socket.assigns.modal, socket.assigns.rule) do
      nil -> {:noreply, assign(socket, modal: nil)}
      message -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("modal_cancel", _, socket) do
    snapshot = socket.assigns.modal_snapshot

    attrs =
      Map.take(snapshot, [
        :trigger,
        :grouping,
        :all_products,
        :product_ids,
        :recipients,
        :attach_csv,
        :message
      ])

    {:noreply, socket |> assign(:modal, nil) |> save(attrs)}
  end

  def handle_event("activate", _, socket) do
    scope = socket.assigns.current_scope

    case Notifications.activate_rule(scope, socket.assigns.rule) do
      {:ok, rule} ->
        {:noreply, socket |> assign(rule: rule, done: true) |> assign_preview()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, put_flash(socket, :error, first_error(changeset))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "You don't have permission to turn rules on.")}
    end
  end

  def handle_event("confirm_delete", _, socket) do
    {:noreply, assign(socket, :confirming_delete, true)}
  end

  def handle_event("cancel_delete", _, socket) do
    {:noreply, assign(socket, :confirming_delete, false)}
  end

  def handle_event("delete", _, socket) do
    {:ok, _} = Notifications.delete_rule(socket.assigns.current_scope, socket.assigns.rule)

    {:noreply,
     socket
     |> put_flash(:info, "Rule deleted.")
     |> push_navigate(to: notification_path(socket.assigns.notification_portal))}
  end

  defp add_recipients(socket, emails) do
    recipients = Enum.uniq(socket.assigns.rule.recipients ++ emails)

    socket
    |> assign(email_input: "", email_error: nil, email_suggestion: nil)
    |> save(%{recipients: recipients})
  end

  defp save(socket, attrs) do
    scope = socket.assigns.current_scope
    rule = socket.assigns.rule

    case Notifications.update_draft(scope, rule, attrs) do
      {:ok, rule} ->
        socket |> assign(:rule, rule) |> assign_preview()

      {:error, %Ecto.Changeset{} = changeset} ->
        put_flash(socket, :error, first_error(changeset))

      {:error, _} ->
        put_flash(socket, :error, "You don't have permission to change email rules.")
    end
  end

  defp assign_preview(socket) do
    %{rule: rule, org_name: org_name, current_scope: scope} = socket.assigns
    sample = Notifications.preview_sample(scope.organization_id, rule)
    socket |> assign(:sample, sample) |> assign(:preview, Email.preview(rule, org_name, sample))
  end

  defp patch_step(socket, step) do
    params = if socket.assigns.quick?, do: [step: step, flow: "quick"], else: [step: step]

    push_patch(socket,
      to:
        notification_path(
          socket.assigns.notification_portal,
          "/#{socket.assigns.rule.id}?#{URI.encode_query(params)}"
        )
    )
  end

  defp next_step(flow, step) do
    index = Enum.find_index(flow, &(&1 == step)) || -1
    Enum.at(flow, index + 1, "review")
  end

  defp prev_step(flow, step) do
    index = Enum.find_index(flow, &(&1 == step)) || 0
    if index > 0, do: Enum.at(flow, index - 1)
  end

  defp question_number(flow, step), do: (Enum.find_index(flow, &(&1 == step)) || 0) + 1

  defp next_block("products", %{all_products: false, product_ids: []}),
    do: "Pick at least one product, or choose All products."

  defp next_block("who", %{recipients: []}), do: "Add at least one email address."
  defp next_block(_step, _rule), do: nil

  defp first_error(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, _} -> msg end)
    |> Enum.flat_map(fn {_k, v} -> v end)
    |> List.first()
    |> Kernel.||("Something needs fixing.")
    |> String.capitalize()
  end

  def render(assigns) do
    ~H"""
    <.notification_shell
      portal={@notification_portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={notification_path(@notification_portal)}
    >
      <section class="td-recipe">
        <.td_page_header
          title={if @rule.status == "draft", do: "New email rule", else: "Email rule"}
          back={notification_path(@notification_portal)}
        >
          <:status>
            <.td_badge
              tone={if @rule.status == "active", do: "success", else: "neutral"}
              label={status_label(@rule.status)}
            />
          </:status>
          <:actions>
            <.td_button
              id="delete-rule"
              variant="danger"
              label="Delete"
              phx-click="confirm_delete"
            />
          </:actions>
        </.td_page_header>

        <div class="td-detail-body">
          <div :if={@step != "review"} class="td-card td-notif-card td-notif-q">
            <div class="td-notif-progress">
              <.td_button
                :if={prev_step(@flow, @step)}
                id="step-back"
                glyph="arrow-left"
                label="Back"
                phx-click="go"
                phx-value-step={prev_step(@flow, @step)}
              />
              <span class="td-note">
                Question {question_number(@flow, @step)} of {length(@flow) - 1}
              </span>
              <span :if={@rule.status == "draft"} class="td-note td-notif-saved">Saved as you go</span>
            </div>

            <.question
              step={@step}
              rule={@rule}
              products={@products}
              product_query={@product_query}
              email_input={@email_input}
              email_error={@email_error}
              email_suggestion={@email_suggestion}
              journey={@journey}
              preview={@preview}
              sample={@sample}
              org_name={@org_name}
            />

            <div class="td-notif-next">
              <.td_button
                id="step-next"
                variant="primary"
                label={if next_step(@flow, @step) == "review", do: "Review", else: "Next"}
                phx-click="next"
              />
            </div>
          </div>

          <div :if={@step == "review"} class="td-notif-review">
            <div class="td-card td-notif-summary">
              <.td_card_header
                title={
                  if @rule.status == "draft",
                    do: "Review your rule",
                    else: "What this rule does"
                }
                subtitle={
                  if @rule.status == "draft",
                    do:
                      "The preview shows the email people will get. Change anything, then turn it on."
                }
              />
              <.summary_row label="Sends when" step="when" value={Notifications.when_text(@rule)} />
              <.summary_row label="Products" step="products" value={products_text(@rule, @products)} />
              <.summary_row label="To" step="who" value={Enum.join(@rule.recipients, ", ")} />
              <.summary_row
                label="Files"
                step="files"
                value={if @rule.attach_csv, do: file_label(@rule), else: "No files"}
              />
              <div class="td-notif-row">
                <span class="td-notif-row-label">Subject</span>
                <span class="td-notif-row-value">{@preview.subject}</span>
              </div>
              <.summary_row
                label="Message"
                step="message"
                value={if @rule.message, do: "Your own wording", else: "Our standard wording"}
              />

              <div :if={@rule.status == "draft"} class="td-notif-next">
                <.td_button id="activate-rule" variant="primary" label="Turn on" phx-click="activate" />
              </div>
            </div>

            <div class="td-notif-preview">
              <p class="td-note">Subject: <strong>{@preview.subject}</strong></p>
              <iframe
                id="email-preview"
                title="Email preview"
                sandbox=""
                srcdoc={@preview.html}
                class="td-notif-frame"
              ></iframe>
            </div>
          </div>
        </div>
      </section>

      <.td_modal
        :if={@modal}
        id="change-modal"
        show
        title={modal_title(@modal)}
        width={620}
        on_cancel={JS.push("modal_cancel")}
      >
        <:body>
          <.question
            in_modal
            step={@modal}
            rule={@rule}
            products={@products}
            product_query={@product_query}
            email_input={@email_input}
            email_error={@email_error}
            email_suggestion={@email_suggestion}
            journey={@journey}
            preview={@preview}
            sample={@sample}
            org_name={@org_name}
          />
        </:body>
        <:footer>
          <.td_button id="modal-cancel" label="Cancel" phx-click="modal_cancel" />
          <.td_button id="modal-done" variant="primary" label="Done" phx-click="modal_done" />
        </:footer>
      </.td_modal>

      <.td_confirm
        :if={@confirming_delete}
        id="delete-rule-confirm"
        title={if @rule.status == "draft", do: "Delete this draft rule?", else: "Delete this rule?"}
        subtitle={Notifications.when_text(@rule)}
        body={
          if @rule.status == "draft",
            do: "This draft will be removed. Nothing was ever sent.",
            else: "No more emails will be sent."
        }
        confirm="Delete"
        confirm_click="delete"
        confirm_id="confirm-delete-rule"
        on_cancel={JS.push("cancel_delete")}
      />

      <.td_modal
        :if={@done}
        id="done-modal"
        show
        title="Rule turned on"
        subtitle={"The next email goes to #{length(@rule.recipients)} #{if length(@rule.recipients) == 1, do: "person", else: "people"} when #{String.downcase(Notifications.when_text(@rule))}."}
        width={460}
        on_cancel={JS.navigate(notification_path(@notification_portal))}
      >
        <:body>
          <p class="td-note">You can pause or change it at any time from Email rules.</p>
        </:body>
        <:footer>
          <.td_button
            id="done-back"
            label="Back to rules"
            navigate={notification_path(@notification_portal)}
          />
          <.td_button
            id="done-another"
            variant="primary"
            label="Set up another rule"
            navigate={notification_path(@notification_portal, "/new")}
          />
        </:footer>
      </.td_modal>
    </.notification_shell>
    """
  end

  attr :label, :string, required: true
  attr :step, :string, required: true
  attr :value, :string, required: true

  defp summary_row(assigns) do
    ~H"""
    <div class="td-notif-row">
      <span class="td-notif-row-label">{@label}</span>
      <span class="td-notif-row-value">{@value}</span>
      <.td_button id={"change-#{@step}"} label="Change" phx-click="change" phx-value-step={@step} />
    </div>
    """
  end

  attr :in_modal, :boolean, default: false
  attr :step, :string, required: true
  attr :rule, :any, required: true
  attr :products, :list, default: []
  attr :product_query, :string, default: ""
  attr :email_input, :string, default: ""
  attr :email_error, :string, default: nil
  attr :email_suggestion, :string, default: nil
  attr :journey, :list, default: []
  attr :preview, :map, default: nil
  attr :sample, :map, default: nil
  attr :org_name, :string, default: nil

  defp question(%{step: "when"} = assigns) do
    ~H"""
    <h2 :if={!@in_modal} class="td-notif-title">When should this email go out?</h2>
    <p class="td-note">Pick one step. You can email the same people at other steps afterwards.</p>

    <div class="td-notif-options">
      <.td_option_card
        :for={{key, title, body, _icon} <- @journey}
        id={"trigger-#{key}"}
        title={title}
        body={body}
        selected={@rule.trigger == key}
        phx-click="set_trigger"
        phx-value-choice={key}
      />
    </div>

    <div :if={Notifications.Rule.groupable?(@rule.trigger)} class="td-notif-group">
      <h3 class="td-notif-subq">How often should it send?</h3>
      <div class="td-notif-options">
        <.td_option_card
          id="grouping-together"
          title="Once, when the shipment leaves"
          body={"One email listing every #{unit(@rule)} on the shipment. Recommended."}
          selected={@rule.grouping == "together"}
          phx-click="set_grouping"
          phx-value-choice="together"
        />
        <.td_option_card
          id="grouping-each"
          title={"Every time a #{unit(@rule)} is #{if unit(@rule) == "shipper", do: "packed", else: "built"}"}
          body={"One email per #{unit(@rule)}. A big batch can send many emails."}
          selected={@rule.grouping == "each"}
          phx-click="set_grouping"
          phx-value-choice="each"
        />
      </div>
    </div>

    <p :if={Enum.any?(@journey, &(elem(&1, 0) == "serials_created"))} class="td-notif-sub">
      Or when something goes wrong
    </p>
    <div :if={Enum.any?(@journey, &(elem(&1, 0) == "serials_created"))} class="td-notif-options">
      <.td_option_card
        id="trigger-damaged"
        title="Packs are removed as damaged"
        body="Damaged or destroyed packs"
        selected={@rule.trigger == "damaged"}
        phx-click="set_trigger"
        phx-value-choice="damaged"
      />
    </div>
    """
  end

  defp question(%{step: "products"} = assigns) do
    assigns =
      assign(assigns, :matches, matches(assigns.products, assigns.product_query, assigns.rule))

    ~H"""
    <h2 :if={!@in_modal} class="td-notif-title">Which products?</h2>
    <p class="td-note">The email only lists the products you pick.</p>

    <div class="td-notif-options">
      <.td_option_card
        id="products-all"
        title="All products"
        body="Including products you add later"
        selected={@rule.all_products}
        phx-click="products_all"
      />
      <.td_option_card
        id="products-some"
        title="Only some products"
        body="Search and pick them"
        selected={not @rule.all_products}
        phx-click="products_some"
      />
    </div>

    <div :if={not @rule.all_products} class="td-notif-picker">
      <form id="product-search-form" phx-change="product_search" phx-submit="product_search">
        <.td_input
          id="product-search"
          name="q"
          value={@product_query}
          placeholder="Search by name or GTIN"
          autocomplete="off"
          phx-debounce="200"
        />
      </form>

      <div :if={@matches != []} id="product-matches" class="td-notif-matches">
        <button
          :for={p <- @matches}
          type="button"
          id={"add-product-#{p.id}"}
          class="td-notif-match"
          phx-click="add_product"
          phx-value-id={p.id}
        >
          <span>{p.name}</span> <span class="td-mono td-sub">{p.gtin}</span>
        </button>
      </div>

      <div class="td-notif-chips">
        <span :for={p <- picked(@products, @rule.product_ids)} class="td-notif-chip">
          {p.name}
          <button
            type="button"
            id={"remove-product-#{p.id}"}
            aria-label={"Remove #{p.name}"}
            phx-click="remove_product"
            phx-value-id={p.id}
          >
            <.td_icon name="x" class="size-3" />
          </button>
        </span>
      </div>
    </div>
    """
  end

  defp question(%{step: "who"} = assigns) do
    ~H"""
    <h2 :if={!@in_modal} class="td-notif-title">Who should get it?</h2>
    <p class="td-note">Type their email address and double-check the spelling.</p>

    <form id="email-form" phx-change="email_change" phx-submit="add_email" class="td-notif-add">
      <.td_input
        id="email-input"
        name="email"
        value={@email_input}
        placeholder="name@company.com"
        autocomplete="off"
        state={if @email_error, do: "error", else: "default"}
        errors={List.wrap(@email_error)}
      />
      <.td_button id="add-email" type="submit" label="Add" />
    </form>

    <div :if={@email_suggestion} id="email-suggestion" class="td-notif-suggest">
      <span>Did you mean <strong>{@email_suggestion}</strong>?</span>
      <.td_button
        id="use-suggestion"
        label="Yes, fix it"
        phx-click="use_suggestion"
      />
      <.td_button id="keep-typed" label="No, keep what I typed" phx-click="keep_typed" />
    </div>

    <div class="td-notif-chips">
      <span :for={email <- @rule.recipients} class="td-notif-chip">
        {email}
        <button
          type="button"
          aria-label={"Remove #{email}"}
          phx-click="remove_email"
          phx-value-email={email}
        >
          <.td_icon name="x" class="size-3" />
        </button>
      </span>
    </div>
    """
  end

  defp question(%{step: "files"} = assigns) do
    ~H"""
    <h2 :if={!@in_modal} class="td-notif-title">Should the email include a file?</h2>
    <p class="td-note">
      Files come as a download link in the email, not an attachment. The link works for 14 days.
    </p>

    <div class="td-notif-options">
      <.td_option_card
        id="file-csv"
        title={file_label(@rule)}
        body={file_body(@rule)}
        selected={@rule.attach_csv}
        phx-click="set_csv"
        phx-value-choice="true"
      />
      <.td_option_card
        :if={@rule.trigger != "serials_created"}
        id="file-none"
        title="No files"
        body="Just the details in the email: product, batch and quantity"
        selected={not @rule.attach_csv}
        phx-click="set_csv"
        phx-value-choice="false"
      />
    </div>

    <div :if={@rule.attach_csv && @sample} id="csv-sample" class="td-notif-sample">
      <p class="td-note">What the file looks like (example rows)</p>
      <div class="td-list-table">
        <table class="td-rows">
          <thead>
            <tr>
              <th :for={col <- Content.columns(@rule)}>{col}</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- Content.sample_rows(@rule, @sample)}>
              <td
                :for={{cell, col} <- Enum.zip(row, Content.columns(@rule))}
                class={col in ~w(serial gtin batch shipper_sscc pallet_sscc) && "td-mono"}
              >
                {cell}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p class="td-note">One row per {file_unit(@rule)}. Opens in Excel or Google Sheets.</p>
    </div>
    """
  end

  defp question(%{step: "message"} = assigns) do
    assigns = assign(assigns, :message, Wording.message(assigns.rule))

    ~H"""
    <div id="message-outline" class="td-notif-message">
      <p class="td-note">
        This appears at the top of the email. The product details and download link are added automatically.
      </p>

      <div class="td-notif-subject">
        <span class="td-notif-row-label">Subject</span>
        <span class="td-notif-row-value">{@preview.subject}</span>
      </div>

      <form id="message-form" phx-change="message_change" class="td-notif-outline-edit">
        <.td_textarea
          id="message-input"
          name="message"
          label="Message"
          value={@message}
          rows="7"
          phx-debounce="400"
        />
      </form>

      <div :if={@rule.message} class="td-notif-msgfoot">
        <span class="td-note">You changed our wording.</span>
        <.td_button id="reset-message" label="Use our wording" phx-click="reset_message" />
      </div>
    </div>
    """
  end

  defp question(assigns), do: ~H""

  defp matches(_products, "", _rule), do: []

  defp matches(products, query, rule) do
    q = String.downcase(String.trim(query))

    products
    |> Enum.reject(&(&1.id in rule.product_ids))
    |> Enum.filter(
      &(String.contains?(String.downcase(&1.name), q) or String.contains?(&1.gtin || "", q))
    )
    |> Enum.take(8)
  end

  defp picked(products, ids), do: Enum.filter(products, &(&1.id in ids))

  defp products_text(%{all_products: true}, _), do: "All products"

  defp products_text(rule, products) do
    case picked(products, rule.product_ids) do
      [] -> "None picked yet"
      [one] -> one.name
      [one | rest] -> "#{one.name} and #{length(rest)} more"
    end
  end

  defp file_label(%{trigger: "shipper_packed", grouping: "together"}), do: "Shipper list (CSV)"
  defp file_label(%{trigger: "pallet_built", grouping: "together"}), do: "Pallet list (CSV)"
  defp file_label(%{trigger: "stock_received"}), do: "Received stock (CSV)"
  defp file_label(_), do: "Serial numbers (CSV)"

  defp file_body(%{trigger: "shipper_packed", grouping: "together"}),
    do: "Every shipper on the shipment, with its batch and quantity"

  defp file_body(%{trigger: "pallet_built", grouping: "together"}),
    do: "Every pallet on the shipment, with its shipper count"

  defp file_body(%{trigger: "stock_received"}),
    do: "Received products, batches, quantities and any serial numbers"

  defp file_body(%{trigger: trigger}) when trigger in ["dispatched", "shipment_dispatched"],
    do: "Every serial number, with product, batch, expiry, shipper and pallet"

  defp file_body(_),
    do:
      "Every serial number, with product, batch, production date, expiry and the GS1 human-readable code"

  defp unit(%{trigger: "shipper_packed"}), do: "shipper"
  defp unit(_), do: "pallet"

  defp file_unit(%{trigger: "shipper_packed", grouping: "together"}), do: "shipper"
  defp file_unit(%{trigger: "pallet_built", grouping: "together"}), do: "pallet"
  defp file_unit(_), do: "serial number"

  defp modal_title("when"), do: "When it sends"
  defp modal_title("products"), do: "Products"
  defp modal_title("who"), do: "Who gets it"
  defp modal_title("files"), do: "Files"
  defp modal_title("message"), do: "Message"
  defp modal_title(_), do: "Change"

  defp status_label("active"), do: "On"
  defp status_label("paused"), do: "Paused"
  defp status_label(_), do: "Draft"
end
