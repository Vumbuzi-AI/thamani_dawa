defmodule ThamaniDawaWeb.Docs.QuickstartLive do
  @moduledoc """
  The two quickstarts on the docs host (Doop frames pJXpEX_SHs and 6eDbsYwR-J):
  each step's call, its explainer and status, with the selected step's sample
  request and response in the right rail. Samples use the sandbox host.

  The distributor quickstart has six steps and puts the bulk import note in its
  intro. A 202 step shows one chip, "202 · Location: /jobs/{id}", not a bare 202.
  """

  use Phoenix.LiveView

  import ThamaniDawaWeb.DocsComponents

  alias ThamaniDawa.PartnerDocs.{Samples, Spec}
  alias ThamaniDawaWeb.Docs.{Nav, Reference, Strings}
  alias ThamaniDawaWeb.Hosts

  # {operation id, explainer key, sample variant, status shown}
  @steps %{
    manufacturer: [
      {"createSerialBatch", "manufacturer_qs_step_1_explainer", nil, "202"},
      {"getJob", "manufacturer_qs_step_2_explainer", nil, "200"},
      {"listSerials", "manufacturer_qs_step_3_explainer", nil, "200"},
      {"packLogisticUnit", "manufacturer_qs_step_4_explainer", "shipper", "202"},
      {"packLogisticUnit", "manufacturer_qs_step_5_explainer", "pallet", "202"},
      {"createOrder", "manufacturer_qs_step_6_explainer", nil, "201"},
      {"createShipment", "manufacturer_qs_step_7_explainer", "manufacturer", "201"},
      {"dispatchShipment", "manufacturer_qs_step_8_explainer", nil, "200"}
    ],
    distributor: [
      {"listIncomingReceipts", "distributor_step_1_explainer", nil, "200"},
      {"createReceipt", "distributor_step_2_explainer", nil, "201"},
      {"listStock", "distributor_step_3_explainer", nil, "200"},
      {"createOrder", "distributor_step_4_explainer", nil, "201"},
      {"createShipment", "distributor_step_5_explainer", "distributor", "202"},
      {"dispatchShipment", "distributor_step_6_explainer", nil, "200"}
    ]
  }

  # Where each quickstart sits in the home page work sequence (02 / 04).
  @sequence %{
    manufacturer: {2, "manufacturer_step_2_title"},
    distributor: {2, "distributor_row_2_title"}
  }

  @doc "The steps of a quickstart, for tests and the search index."
  def steps(role), do: Map.fetch!(@steps, role)

  @impl true
  def mount(_params, _session, socket) do
    role = socket.assigns.live_action
    page = Nav.page!(:"#{role}_quickstart")
    {seq, seq_key} = @sequence[role]

    {:ok,
     assign(socket,
       role: role,
       page: page,
       page_title: Strings.t("#{role}_quickstart_title"),
       canonical_url: Hosts.url(:docs, page.path),
       steps: build_steps(role),
       selected: 1,
       seq: seq,
       seq_title: Strings.t(seq_key),
       sandbox_host: host_path(:sandbox_api, "")
     )}
  end

  @impl true
  def handle_event("select_step", %{"step" => step}, socket) do
    step = String.to_integer(step)
    count = length(socket.assigns.steps)
    {:noreply, assign(socket, :selected, step |> max(1) |> min(count))}
  end

  defp build_steps(role) do
    base_url = Reference.sandbox_base()

    @steps
    |> Map.fetch!(role)
    |> Enum.with_index(1)
    |> Enum.map(fn {{id, explainer, variant, status}, index} ->
      {:ok, op} = Spec.operation(id)
      opts = [base_url: base_url] ++ if(variant, do: [example: variant], else: [])

      code =
        for lang <- Samples.languages(), into: %{} do
          {:ok, code} = Samples.generate(op, lang, opts)
          {lang, code}
        end

      %{
        number: index |> Integer.to_string() |> String.pad_leading(2, "0"),
        index: index,
        op: op,
        method: op.method |> Atom.to_string() |> String.upcase(),
        explainer: Strings.t(explainer),
        status: status,
        location?: status == "202" and location?(op, status),
        code: code,
        response: Reference.example(op, status, variant)
      }
    end)
  end

  defp location?(op, status) do
    op.responses[status] |> Spec.resolve() |> Map.get("headers", %{}) |> Map.has_key?("Location")
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :current, Enum.at(assigns.steps, assigns.selected - 1))

    ~H"""
    <.docs_shell>
      <.docs_layout current={@page.id}>
        <div class="ah">
          <.crumbs section={Strings.t("crumb_get_started")} current={@page_title} />
          <div class="seqbar">
            <span class="ticks"><i :for={n <- 1..4} class={n <= @seq && "on"}></i></span>
            <span>0{@seq} / 04</span>
            <span class="seqbar-t">{@seq_title}</span>
          </div>
          <h1 class="h1 page-t">{@page_title}</h1>
          <p class="lead page-l">{Strings.t("#{@role}_quickstart_intro")}</p>
        </div>
        <div class="page-chips">
          <span class="chip">
            <.d_icon name={if @role == :manufacturer, do: "factory", else: "truck"} size={12} />{@role}
          </span>
          <span class="chip"><span class="dot dot-sandbox"></span>{@sandbox_host}</span>
          <span class="chip">{Strings.t("#{@role}_quickstart_calls")}</span>
        </div>
        <ol class="qs-steps">
          <li
            :for={step <- @steps}
            id={"step-#{step.index}"}
            class={["dsec qs-step", step.index == @selected && "on"]}
            phx-click="select_step"
            phx-value-step={step.index}
          >
            <span class="qs-n">{step.number}</span>
            <div>
              <h3 class="h3 qs-h">
                <span class="qs-call">
                  <.method_tag method={step.op.method} />
                  <.link navigate={Nav.operation_path(step.op.id)} class="mono qs-path">
                    {step.op.path}
                  </.link>
                </span>
                <.status_badge status={step.op.status} size={:lg} />
              </h3>
              <p class="p qs-p">{step.explainer}</p>
              <div class="qs-chips">
                <span :if={step.op.idempotent?} class="chip">Idempotency-Key</span>
                <span :if={step.location?} class="chip" data-status={step.status}>
                  <b>{step.status}</b> · Location: /jobs/{"{id}"}
                </span>
                <span :if={!step.location?} class="chip" data-status={step.status}>
                  <b>{step.status}</b>
                </span>
              </div>
            </div>
          </li>
        </ol>
        <:rail>
          <.code_panel
            id={"qs-sample-#{@current.index}"}
            title={"#{@current.method} #{@current.op.path}"}
            code={@current.code}
          />
          <.json_panel
            :if={@current.response}
            id={"qs-response-#{@current.index}"}
            title={Strings.t("label_response")}
            body={@current.response}
            status={@current.status}
          />
        </:rail>
      </.docs_layout>
    </.docs_shell>
    """
  end
end
