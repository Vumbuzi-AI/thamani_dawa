defmodule ThamaniDawaWeb.Docs.ReferenceLive do
  @moduledoc """
  The API reference on the docs host: the index of every operation by group,
  and one page per operation (Doop frame Ru52NpOn2F) built by
  `ThamaniDawaWeb.Docs.Reference` from the OpenAPI spec.

  Live operations show request samples on the sandbox host and a Try in
  sandbox button that copies the visible sample. Planned operations show the
  planned notice, no samples, and a disabled button.
  """

  use Phoenix.LiveView

  import ThamaniDawaWeb.DocsComponents

  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawaWeb.Docs.{Nav, Reference, Strings}
  alias ThamaniDawaWeb.Hosts

  defmodule NotFoundError do
    defexception message: "unknown operation", plug_status: 404
  end

  # Where a group sits in the home page work sequence (manufacturer steps).
  @sequence %{
    "account" => {1, "manufacturer_step_1_title"},
    "serialisation" => {2, "manufacturer_step_2_title"},
    "orders" => {3, "manufacturer_step_3_title"},
    "events" => {4, "manufacturer_step_4_title"},
    "webhooks" => {4, "manufacturer_step_4_title"}
  }

  @impl true
  def mount(params, _session, socket) do
    {:ok, mount_action(socket.assigns.live_action, params, socket)}
  end

  defp mount_action(:index, _params, socket) do
    assign(socket,
      page_title: Strings.t("reference_index_title"),
      canonical_url: Hosts.url(:docs, "/reference"),
      groups: Nav.groups()
    )
  end

  defp mount_action(:show, %{"operation_id" => id}, socket) do
    op =
      case Spec.operation(id) do
        {:ok, op} -> op
        _ -> raise NotFoundError
      end

    ref = Reference.build(op)

    assign(socket,
      page_title: ref.title,
      canonical_url: Hosts.url(:docs, Nav.operation_path(op.id)),
      ref: ref,
      seq: @sequence[ref.group.id],
      sandbox_host: host_path(:sandbox_api, ""),
      key_url: Hosts.url(:app, "/onboarding/api-keys")
    )
  end

  @impl true
  def render(%{live_action: :index} = assigns) do
    ~H"""
    <.docs_shell>
      <.docs_layout current={:reference}>
        <div class="ah">
          <.crumbs
            section={Strings.t("nav_api_reference")}
            current={Strings.t("reference_index_title")}
          />
          <h1 class="h1 page-t">{Strings.t("reference_index_title")}</h1>
          <p class="lead page-l">{Strings.t("reference_index_lead")}</p>
        </div>
        <section :for={group <- @groups} id={group.id} class="dsec ref-group">
          <div class="ref-gh">
            <span class="mono ref-gn">{group.number}</span>
            <h2 class="h3">{group.title}</h2>
          </div>
          <p class="p ref-gs">{group.summary}</p>
          <div :if={group.operations == []} class="tl-empty" id={"#{group.id}-empty"}>
            <p>{Strings.t("empty_group_operations")}</p>
          </div>
          <div :if={group.operations != []} class="ref-list">
            <.link
              :for={op <- group.operations}
              navigate={Nav.operation_path(op.id)}
              class="ref-row"
              id={"ref-row-#{op.id}"}
            >
              <.method_tag method={op.method} />
              <span class="mono ref-path">{op.path}</span>
              <span class="ref-sum">{op.summary}</span>
              <.status_badge status={op.status} />
            </.link>
          </div>
        </section>
      </.docs_layout>
    </.docs_shell>
    """
  end

  def render(assigns) do
    ~H"""
    <.docs_shell>
      <.docs_layout current={{:operation, @ref.op.id}}>
        <div class="ah">
          <.crumbs section={Strings.t("nav_api_reference")} current={@ref.group.title} />
          <div :if={@seq} class="seqbar">
            <span class="ticks"><i :for={n <- 1..4} class={n <= elem(@seq, 0) && "on"}></i></span>
            <span>0{elem(@seq, 0)} / 04</span>
            <span class="seqbar-t">{Strings.t(elem(@seq, 1))}</span>
          </div>
          <h1 class="h1 page-t">{@ref.title}</h1>
        </div>
        <div class="ref-call">
          <.method_tag method={@ref.op.method} />
          <span class="mono ref-full">/partner/v1{@ref.op.path}</span>
          <.copy_button id="ref-path-copy" value={"/partner/v1" <> @ref.op.path} />
        </div>
        <div class="ref-chips">
          <span class="chip">operationId <b>{@ref.op.id}</b></span>
          <span :if={@ref.op.grant} class="chip">grant <b>{@ref.op.grant}</b></span>
          <span :for={role <- @ref.op.roles} class="chip">
            <.d_icon name={role_icon(role)} size={12} />{role}
          </span>
          <.status_badge status={@ref.op.status} size={:lg} />
        </div>
        <div :if={@ref.op.status == :planned} class="ref-planned" id="planned-notice" role="note">
          <b>{Strings.t("planned_notice_title")}</b>
          <p>{Strings.t("planned_notice_body")}</p>
        </div>
        <p :if={@ref.op.description} class="p ref-desc">{@ref.op.description}</p>

        <div class="dsec" id="ref-headers">
          <h3 class="h3">{Strings.t("section_headers")}</h3>
          <.field_table rows={@ref.headers} />
        </div>
        <div :if={@ref.path_params != []} class="dsec" id="ref-path-params">
          <h3 class="h3">{Strings.t("section_path_parameters")}</h3>
          <.field_table rows={@ref.path_params} />
        </div>
        <div :if={@ref.query_params != []} class="dsec" id="ref-query-params">
          <h3 class="h3">{Strings.t("section_query_parameters")}</h3>
          <.field_table rows={@ref.query_params} />
        </div>
        <div :if={@ref.body != []} class="dsec" id="ref-body">
          <h3 class="h3">{Strings.t("section_body")}</h3>
          <details :for={{variant, i} <- Enum.with_index(@ref.body)} class="ref-variant" open={i == 0}>
            <summary :if={length(@ref.body) > 1} class="mono">{variant.name}</summary>
            <.field_table rows={variant.rows} />
          </details>
        </div>
        <div class="dsec" id="ref-response">
          <h3 class="h3">{Strings.t("section_response")}</h3>
          <div class="ref-chips">
            <span :for={r <- @ref.responses} class="chip" data-status={r.status}>
              <b>{r.status}</b> {reason(r.status)}
            </span>
          </div>
          <dl class="ref-resp">
            <div :for={r <- @ref.responses} :if={r.description}>
              <dt class="mono">{r.status}</dt>
              <dd>{r.description}</dd>
            </div>
          </dl>
          <details
            :for={{{name, rows}, i} <- Enum.with_index(@ref.response_fields)}
            :if={rows != []}
            class="ref-variant"
            open={i == 0}
          >
            <summary :if={length(@ref.response_fields) > 1} class="mono">{name}</summary>
            <.field_table rows={rows} />
          </details>
        </div>
        <div :if={@ref.errors != []} class="dsec" id="ref-errors">
          <h3 class="h3">{Strings.t("section_errors")}</h3>
          <table class="tb2">
            <tr>
              <th class="ref-st">{Strings.t("col_status")}</th>
              <th>{Strings.t("col_values")}</th>
            </tr>
            <tr :for={e <- @ref.errors}>
              <td class="k">{e.status}</td>
              <td>{e.meaning}</td>
            </tr>
          </table>
          <p class="ref-cap">{Strings.t("response_error_envelope_caption")}</p>
          <div class="ref-chips">
            <span class="chip">429 · Retry-After</span>
            <span class="chip">TD_PARTNER_WRITE_LIMIT 600/min</span>
            <span class="chip">TD_PARTNER_REQUEST_BYTES 1 MiB</span>
          </div>
        </div>

        <:rail>
          <div class="rail-eh">
            <span class="eyebrow">{Strings.t("label_request")}</span>
            <span class="chip"><span class="dot dot-sandbox"></span>{@sandbox_host}</span>
          </div>
          <%= if @ref.samples == [] do %>
            <p class="ref-cap">{Strings.t("planned_notice_short")}</p>
          <% else %>
            <div :for={{sample, i} <- Enum.with_index(@ref.samples)} class="ref-sample">
              <span :if={sample.variant} class="mono ref-vn">{sample.variant}</span>
              <.code_panel id={"ref-sample-#{i}"} title={@ref.op.id} code={sample.code} />
            </div>
          <% end %>
          <%= if @ref.response_example do %>
            <span class="eyebrow rail-e2">{Strings.t("label_response")}</span>
            <.json_panel
              id="ref-response-example"
              title="application/json"
              body={@ref.response_example.json}
              status={@ref.response_example.status}
            />
            <p class="ref-cap">{Strings.t("response_example_caption")}</p>
          <% end %>
          <%= if @ref.samples == [] do %>
            <button
              type="button"
              id="try-sandbox"
              class="btn pri ref-try"
              disabled
              aria-disabled="true"
              title={Strings.t("try_sandbox_disabled_tooltip")}
            >
              <.d_icon name="play" size={14} />{Strings.t("try_sandbox_label")}
            </button>
          <% else %>
            <button
              type="button"
              id="try-sandbox"
              class="btn pri ref-try"
              phx-hook="DocsCopy"
              data-copy-from="#ref-sample-0"
              data-copied-label={Strings.t("copied_label")}
              data-toast="try-sandbox-toast"
              aria-label={Strings.t("try_sandbox_tooltip")}
              title={Strings.t("try_sandbox_tooltip")}
            >
              <.d_icon name="play" size={14} />{Strings.t("try_sandbox_label")}
            </button>
            <p id="try-sandbox-toast" class="ref-toast" role="status" hidden>
              {Strings.t("try_sandbox_toast_success")}
            </p>
          <% end %>
          <a :if={@ref.samples != []} href={@key_url} class="ref-key" id="sandbox-key-link">
            {Strings.t("try_sandbox_get_key")} <.d_icon name="arrow-up-right" size={12} />
          </a>
        </:rail>
      </.docs_layout>
    </.docs_shell>
    """
  end

  attr :rows, :list, required: true

  defp field_table(assigns) do
    ~H"""
    <table class="tb2">
      <tr>
        <th class="ref-k">{Strings.t("col_name")}</th>
        <th class="ref-t">{Strings.t("col_type")}</th>
        <th>{Strings.t("col_constraint")}</th>
      </tr>
      <tr :for={row <- @rows}>
        <td class="k">
          {row.name}<span :if={row.required?} class="req">{Strings.t("label_required")}</span>
        </td>
        <td class="ty">{row.type}</td>
        <td>{row.constraint}</td>
      </tr>
    </table>
    """
  end

  defp reason(status), do: status |> String.to_integer() |> Plug.Conn.Status.reason_phrase()

  defp role_icon("manufacturer"), do: "factory"
  defp role_icon(_), do: "truck"
end
