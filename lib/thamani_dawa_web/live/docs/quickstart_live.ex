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

  @doc "The steps of a quickstart, for tests and the search index."
  def steps(role), do: Map.fetch!(@steps, role)

  @impl true
  def mount(_params, _session, socket) do
    role = socket.assigns.live_action
    page = Nav.page!(:"#{role}_quickstart")

    {:ok,
     assign(socket,
       role: role,
       page: page,
       page_title: Strings.t("#{role}_quickstart_title"),
       canonical_url: Hosts.url(:docs, page.path),
       steps: build_steps(role),
       sandbox_host: host_path(:sandbox_api, ""),
       agent_marks: agent_marks()
     )}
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

  @agent_marks [
    {"Cursor", "cursor_light.svg"},
    {"Claude", "claude-ai-icon.svg"},
    {"Codex", "codex_light.svg"},
    {"ChatGPT", "openai.svg"},
    {"Gemini", "gemini.svg"},
    {"Grok", "grok-light.svg"}
  ]

  defp agent_marks do
    for {alt, file} <- @agent_marks do
      %{alt: alt, src: "/images/docs/clients/" <> file}
    end
  end

  defp location?(op, status) do
    op.responses[status] |> Spec.resolve() |> Map.get("headers", %{}) |> Map.has_key?("Location")
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.docs_shell docs_prefix={@docs_prefix}>
      <.docs_layout docs_prefix={@docs_prefix} current={@page.id}>
        <div class="ah">
          <.crumbs section={Strings.t("crumb_get_started")} current={@page_title} />
          <h1 class="h1 page-t">{@page_title}</h1>
          <p class="lead page-l">{Strings.t("#{@role}_quickstart_intro")}</p>
        </div>
        <aside :if={Nav.ai_mcp_visible?()} class="docs-agent-callout">
          <div class="docs-agent-head">
            <h3 class="h3">Build with your AI agent</h3>
            <div class="docs-agent-marks" aria-label="Cursor, Claude, Codex, ChatGPT, Gemini, Grok">
              <img
                :for={mark <- @agent_marks}
                alt={mark.alt}
                src={mark.src}
                width="18"
                height="18"
              />
            </div>
          </div>
          <p class="p">
            Connect your agent to the docs and Partner API, then use this quickstart to guide your integration.
          </p>
          <.link navigate={Nav.path("/mcp-server", @docs_prefix)} class="btn pri">
            Connect your agent <.d_icon name="arrow-right" size={14} />
          </.link>
        </aside>
        <div class="page-chips">
          <span class="chip">
            <.d_icon name={if @role == :manufacturer, do: "factory", else: "truck"} size={12} />{@role}
          </span>
          <span class="chip"><span class="dot dot-sandbox"></span>{@sandbox_host}</span>
          <span class="chip">{Strings.t("#{@role}_quickstart_calls")}</span>
        </div>
        <ol class="qs-steps">
          <li :for={step <- @steps} id={"step-#{step.index}"} class="dsec qs-step">
            <h3 class="h3 qs-h">
              <span class="qs-call">
                <.method_tag method={step.op.method} />
                <.link
                  navigate={Nav.path(Nav.operation_path(step.op.id), @docs_prefix)}
                  class="mono qs-path"
                >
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
            <div class="codegrp">
              <.code_panel
                id={"qs-sample-#{step.index}"}
                title={"#{step.method} #{step.op.path}"}
                code={step.code}
              />
              <.json_panel
                :if={step.response}
                id={"qs-response-#{step.index}"}
                title={Strings.t("label_response")}
                body={step.response}
                status={step.status}
              />
            </div>
          </li>
        </ol>
      </.docs_layout>
    </.docs_shell>
    """
  end
end
