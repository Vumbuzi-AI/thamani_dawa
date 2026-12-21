defmodule ThamaniDawaWeb.Docs.HomeLive do
  @moduledoc """
  The docs home on the docs host (Doop frame I66ARiWGAi, mobile KXm73cRpX1):
  the hero with the base URLs, the work sequence for each role, the seven
  reference groups with their operation counts, and the MCP section.

  Hosts come from `ThamaniDawaWeb.Hosts`; counts come from the spec through
  `ThamaniDawa.PartnerDocs.Groups` and include planned operations.
  """

  use Phoenix.LiveView

  import ThamaniDawaWeb.DocsComponents

  alias Phoenix.LiveView.JS
  alias ThamaniDawa.PartnerDocs.{Groups, Spec}
  alias ThamaniDawaWeb.Docs.{Nav, Strings}
  alias ThamaniDawaWeb.Hosts

  # The home page work sequence (copy deck, "Role rows for the home page
  # switch"): each step's strings and the operations it shows as chips.
  @sequence [
    manufacturer: [
      {"manufacturer_step_1", ~w(getMe listProducts parseScan)},
      {"manufacturer_step_2", ~w(createSerialBatch packLogisticUnit)},
      {"manufacturer_step_3", ~w(createOrder createShipment dispatchShipment)},
      {"manufacturer_step_4", ~w(listEvents createWebhook)}
    ],
    distributor: [
      {"distributor_row_1", ~w(getMe listLocations lookupGln)},
      {"distributor_row_2", ~w(listIncomingReceipts createReceipt listStock)},
      {"distributor_row_3", ~w(createShipment createImport)},
      {"distributor_row_4", ~w(listEvents createWebhook)}
    ]
  ]

  @clients [
    {"mcp_client_cursor_button", "cursor_light.svg", "cursor"},
    {"mcp_client_claude_button", "claude-ai-icon.svg", "claude"},
    {"mcp_client_claude_code_button", "claude-code.svg", "claude-code"},
    {"mcp_client_codex_button", "codex_light.svg", "codex"},
    {"mcp_client_chatgpt_button", "openai.svg", "chatgpt"},
    {"mcp_client_gemini_button", "gemini.svg", "gemini"},
    {"mcp_client_grok_button", "grok-light.svg", "grok"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: nil,
       canonical_url: Hosts.url(:docs, "/"),
       groups: Groups.all(),
       sequence: sequence(),
       clients: clients(),
       api_base: host_path(:api, "/partner/v1"),
       sandbox_base: host_path(:sandbox_api, "/partner/v1"),
       docs_mcp: Hosts.url(:docs, "/mcp"),
       api_mcp: Hosts.url(:api, "/mcp")
     )}
  end

  defp sequence do
    for {role, steps} <- @sequence do
      {role,
       steps
       |> Enum.map(fn {key, ids} ->
         %{
           title: Strings.t(key <> "_title"),
           body: Strings.t(key <> "_body"),
           operations: Enum.map(ids, &(&1 |> Spec.operation() |> elem(1)))
         }
       end)}
    end
  end

  defp clients do
    for {key, logo, anchor} <- @clients do
      %{
        label: Strings.t(key),
        logo: "/images/docs/clients/" <> logo,
        href: Nav.page!(:mcp_server).path <> "#client-" <> anchor
      }
    end
  end

  defp quickstart_path(:manufacturer), do: Nav.page!(:manufacturer_quickstart).path
  defp quickstart_path(:distributor), do: Nav.page!(:distributor_quickstart).path

  defp show_role(role) do
    other = if role == :manufacturer, do: :distributor, else: :manufacturer

    JS.show(to: "#seq-#{role}", display: "grid")
    |> JS.hide(to: "#seq-#{other}")
    |> JS.add_class("on", to: "#role-#{role}")
    |> JS.remove_class("on", to: "#role-#{other}")
    |> JS.set_attribute({"aria-selected", "true"}, to: "#role-#{role}")
    |> JS.set_attribute({"aria-selected", "false"}, to: "#role-#{other}")
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.docs_shell docs_prefix={@docs_prefix}>
      <section class="hero">
        <div class="hero-copy">
          <h1 class="h1 display hero-t">{Strings.t("home_hero_title")}</h1>

          <p class="lead hero-l">{Strings.t("home_hero_lead")}</p>

          <div class="hero-cta">
            <.link
              id="docs-quickstart"
              navigate={Nav.path(quickstart_path(:manufacturer), @docs_prefix)}
              class="btn pri lg"
            >
              {Strings.t("home_cta_quickstart")} <.d_icon name="arrow-right" size={14} />
            </.link>

            <.link navigate={Nav.path("/reference", @docs_prefix)} class="btn sec lg">{Strings.t(
              "home_cta_reference"
            )}</.link>
          </div>

          <div class="hero-chips">
            <span class="chip"><span class="dot"></span><b>{@api_base}</b></span>
            <span class="chip"><span class="dot dot-sandbox"></span>{@sandbox_base}</span>
            <span class="chip"><.d_icon name="plugs-connected" size={12} />{host_path(:docs, "/mcp")}</span>
          </div>
        </div>
        <img
          class="hero-art hero-art-light"
          src="/images/docs/hero-pallet-light.webp"
          alt={Strings.t("hero_image_alt")}
          width="960"
          height="220"
        />
        <img
          class="hero-art hero-art-dark"
          src="/images/docs/hero-pallet-dark.webp"
          alt={Strings.t("hero_image_alt")}
          width="960"
          height="220"
        />
      </section>

      <section class="band" aria-labelledby="seq-title">
        <div class="band-h">
          <div>
            <h2 class="h2" id="seq-title">{Strings.t("home_sequence_title")}</h2>
          </div>

          <div class="seg lg" role="tablist" aria-label={Strings.t("home_sequence_title")}>
            <button
              type="button"
              id="role-manufacturer"
              role="tab"
              class="on"
              aria-selected="true"
              aria-controls="seq-manufacturer"
              phx-click={show_role(:manufacturer)}
            >
              <.d_icon name="factory" size={14} />{Strings.t("home_role_manufacturer")}
            </button>

            <button
              type="button"
              id="role-distributor"
              role="tab"
              aria-selected="false"
              aria-controls="seq-distributor"
              phx-click={show_role(:distributor)}
            >
              <.d_icon name="truck" size={14} />{Strings.t("home_role_distributor")}
            </button>
          </div>
        </div>

        <div
          :for={{role, steps} <- @sequence}
          id={"seq-#{role}"}
          class="cards cards-4"
          role="tabpanel"
          aria-labelledby={"role-#{role}"}
          style={role == :distributor && "display: none"}
        >
          <.link
            :for={step <- steps}
            navigate={Nav.path(quickstart_path(role), @docs_prefix)}
            class="cell hvdim"
          >
            <h3 class="h3 cell-h">
              <span>{step.title}</span> <.d_icon name="arrow-right" size={14} class="cell-arrow" />
            </h3>

            <p class="p cell-p">{step.body}</p>

            <div class="cell-chips">
              <.op_chip :for={op <- step.operations} operation={op} />
            </div>
          </.link>
        </div>
      </section>

      <section class="band" aria-labelledby="ref-title">
        <div class="band-h band-h-stack">
          <div>
            <h2 class="h2" id="ref-title">{Strings.t("home_reference_title")}</h2>
          </div>
        </div>

        <div class="cards cards-4">
          <.link
            :for={group <- @groups}
            navigate={Nav.path(Nav.group_path(group), @docs_prefix)}
            class="cell icard"
          >
            <div class="cell-t">{group.title}</div>

            <p class="p cell-p">{group.summary}</p>

            <div class="icard-f">
              <span class="ops">{Strings.count(:operations, length(group.operations))}</span>
              <span class="cta">
                {Strings.t("integration_card_cta")} <.d_icon name="arrow-right" size={14} />
              </span>
            </div>
          </.link>

          <a href={Nav.path("/openapi.yaml", @docs_prefix)} class="cell hvdim cell-file">
            <div class="cell-top cell-top-sm">
              <span class="mono num">openapi.yaml</span>
            </div>

            <div class="cell-file-b">
              <div class="cell-t">{Strings.t("home_openapi_label")}</div>
              <span class="mono cell-u">{host_path(:docs, "/openapi.yaml")}</span>
            </div>
          </a>
        </div>
      </section>

      <section class="band" aria-labelledby="mcp-title">
        <div class="mcp">
          <div>
            <h2 class="h2" id="mcp-title">{Strings.t("home_mcp_title")}</h2>

            <p class="p mcp-p">{Strings.t("home_mcp_intro")}</p>

            <p class="p mcp-p mcp-auth">{Strings.t("home_mcp_auth_line")}</p>
          </div>

          <div>
            <div class="card mcp-urls">
              <div class="mcp-u">
                <span class="mono mcp-k">{Strings.t("home_mcp_docs_label")}</span>
                <span class="mono mcp-v">{@docs_mcp}</span>
                <span class="chip">{Strings.t("home_mcp_docs_chip")}</span>
                <.copy_button id="copy-docs-mcp" value={@docs_mcp} />
              </div>

              <div class="mcp-u">
                <span class="mono mcp-k">{Strings.t("home_mcp_api_label")}</span>
                <span class="mono mcp-v">{@api_mcp}</span>
                <span class="chip">{Strings.t("home_mcp_api_chip")}</span>
                <.copy_button id="copy-api-mcp" value={@api_mcp} />
              </div>
            </div>

            <div class="mcp-clients">
              <.link
                :for={client <- @clients}
                navigate={Nav.path(client.href, @docs_prefix)}
                class="btn sec btn-client"
              >
                <.client_img src={client.logo} />{client.label}
              </.link>
            </div>
          </div>
        </div>
      </section>
    </.docs_shell>
    """
  end
end
