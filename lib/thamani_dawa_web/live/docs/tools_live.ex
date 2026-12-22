defmodule ThamaniDawaWeb.Docs.ToolsLive do
  @moduledoc """
  The docs pages built from code rather than prose: Webhooks (frame
  8a6x4xt1Oo), Sandbox and keys (D_3F9KOZ6O, revoke state vyJT0bcHTP) and
  Changelog (6Jw7DuKBPJ).

  Every number and name comes from the code: event types from
  `Partners.Webhooks`, the retry schedule from the webhook worker's backoff,
  hosts from `ThamaniDawaWeb.Hosts`, and changelog entries from
  `PartnerDocs.Changelog`.
  """

  use Phoenix.LiveView

  import ThamaniDawaWeb.DocsComponents

  alias ThamaniDawa.PartnerDocs.{Changelog, Samples, Spec}
  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawa.Partners.Webhooks.{Catalog, Worker}
  alias ThamaniDawaWeb.Docs.{Highlight, Nav, Reference, Strings}
  alias ThamaniDawaWeb.Hosts

  @page_ids %{
    webhooks: :webhooks,
    sandbox: :sandbox,
    changelog: :changelog
  }

  # Illustrative keys for the Sandbox page (frame D_3F9KOZ6O). Shown under a
  # "Sample data" chip and caption; none of them is a real credential.
  @sample_keys [
    {"Kitengela ERPNext sync", "td_test_9f2c41ab…", "test",
     "orders:write · shipments:write · shipments:dispatch", "2026-12-01", "2 min ago"},
    {"Mombasa Road WMS bridge for SAP S/4HANA cold-chain warehouse, Embakasi",
     "td_test_51d0e7c3…", "test", "receipts:write · events:read", "2026-11-24", "Yesterday"},
    {"Frappe nightly import", "td_live_c07b9a12…", "live", "imports:write · orders:write",
     "2026-11-17", "3 days ago"}
  ]

  @signature_secret "whsec_example"
  @signature_time 1_765_193_404

  @doc "The retry schedule: `[{attempt_number, seconds_before_it}]` and the total."
  def retry_schedule do
    max = max_attempts()

    rows =
      for attempt <- 1..(max - 1) do
        {attempt + 1, Worker.backoff(%Oban.Job{attempt: attempt})}
      end

    {rows, rows |> Enum.map(&elem(&1, 1)) |> Enum.sum()}
  end

  @doc "The webhook worker's attempt limit."
  def max_attempts, do: %{} |> Worker.new() |> Ecto.Changeset.get_field(:max_attempts)

  @impl true
  def mount(_params, _session, socket) do
    action = socket.assigns.live_action
    nav = Nav.page!(@page_ids[action])

    socket =
      assign(socket,
        nav: nav,
        section: Nav.section_label(nav.section),
        page_title: nav.title,
        canonical_url: Hosts.url(:docs, nav.path)
      )

    {:ok, assign(socket, assigns_for(action))}
  end

  defp assigns_for(:webhooks) do
    {rows, total} = retry_schedule()
    body = ~s({"id":"wd_01JEX8C2P6","type":"shipment.dispatched","data":{}})

    %{
      events: Webhooks.event_types(),
      max_attempts: max_attempts(),
      retries: rows,
      retry_total: total,
      signature: Webhooks.sign(@signature_secret, @signature_time, body),
      verify: verify_samples(),
      redeliver: op!("redeliverWebhook"),
      toc: [
        {"events", "webhooks_section_events"},
        {"signature", "webhooks_section_signature"},
        {"retries", "webhooks_section_retries"},
        {"delivery-log", "webhooks_section_delivery_log"}
      ]
    }
  end

  defp assigns_for(:sandbox) do
    me = op!("getMe")
    base = Reference.api_base()

    code =
      for lang <- Samples.languages(), into: %{} do
        {:ok, code} = Samples.generate(me, lang, base_url: base)
        {lang, code}
      end

    %{
      keys: @sample_keys,
      keys_url: Hosts.url(:app, "/onboarding/api-keys"),
      base_url: base,
      me: me,
      me_code: code,
      me_response: Reference.example(me, "200"),
      toc: [{"base-urls", "sandbox_section_base_urls"}, {"keys", "sandbox_section_keys"}]
    }
  end

  defp assigns_for(:changelog) do
    %{entries: Changelog.entries(), rss: Hosts.url(:docs, "/changelog.rss"), toc: []}
  end

  defp op!(id) do
    {:ok, op} = Spec.operation(id)
    op
  end

  defp verify_samples do
    %{
      curl: """
      # Request your endpoint receives
      POST /your/webhook/path
      Thamani-Signature: t=1765193404,v1=<hex HMAC-SHA256>
      Content-Type: application/json

      {"id": "wd_01JEX8C2P6", "type": "shipment.dispatched", ...}
      """,
      python: """
      import hmac, hashlib, time

      def verify(header, body, secret):
          parts = dict(p.split("=", 1) for p in header.split(","))
          signed = f"{parts['t']}.{body}".encode()
          mac = hmac.new(secret.encode(), signed, hashlib.sha256).hexdigest()
          fresh = abs(time.time() - int(parts["t"])) < 300
          return fresh and hmac.compare_digest(mac, parts["v1"])
      """,
      node: """
      import crypto from "node:crypto";

      export function verify(header, body, secret) {
        const p = Object.fromEntries(header.split(",").map((s) => s.split("=")));
        const mac = crypto.createHmac("sha256", secret).update(`${p.t}.${body}`).digest("hex");
        const fresh = Math.abs(Date.now() / 1000 - Number(p.t)) < 300;
        return fresh && mac.length === p.v1.length &&
          crypto.timingSafeEqual(Buffer.from(mac), Buffer.from(p.v1));
      }
      """,
      java: """
      static boolean verify(String header, String body, String secret) throws Exception {
          var p = Arrays.stream(header.split(","))
              .map(s -> s.split("=", 2))
              .collect(Collectors.toMap(a -> a[0], a -> a[1]));
          var mac = Mac.getInstance("HmacSHA256");
          mac.init(new SecretKeySpec(secret.getBytes(), "HmacSHA256"));
          var sig = HexFormat.of().formatHex(mac.doFinal((p.get("t") + "." + body).getBytes()));
          var fresh = Math.abs(Instant.now().getEpochSecond() - Long.parseLong(p.get("t"))) < 300;
          return fresh && MessageDigest.isEqual(sig.getBytes(), p.get("v1").getBytes());
      }
      """
    }
  end

  @doc "A duration in the frame's style: `30 s`, `2 min`, `4 h`."
  def duration(seconds) when seconds < 60, do: "#{seconds} s"
  def duration(seconds) when seconds < 3600 * 4, do: "#{div(seconds, 60)} min"
  def duration(seconds), do: "#{(seconds / 3600) |> Float.round(1) |> trim_float()} h"

  defp trim_float(f), do: if(f == trunc(f), do: trunc(f), else: f)

  @impl true
  def render(assigns) do
    ~H"""
    <.docs_shell docs_prefix={@docs_prefix}>
      <.docs_layout docs_prefix={@docs_prefix} current={@nav.id}>
        <div class="ah">
          <.crumbs section={@section} current={@nav.title} />
          <h1 class="h1 page-t">{@nav.title}</h1>
        </div>
        {page(assigns)}
      </.docs_layout>
    </.docs_shell>
    """
  end

  # --- Webhooks ----------------------------------------------------------------

  defp page(%{live_action: :webhooks} = assigns) do
    ~H"""
    <p class="lead page-l">{Strings.html("webhooks_page_lead")}</p>
    <div class="page-chips">
      <span class="chip">grant <b>webhooks:manage</b></span>
      <span class="chip">max_attempts <b>{@max_attempts}</b></span>
      <span class="chip">HMAC-SHA256</span>
    </div>
    {rail(assigns)}
    <section class="dsec" id="events">
      <h2 class="h3">{Strings.t("webhooks_section_events")}</h2>
      <table class="tb2">
        <tr>
          <th>{Strings.t("webhooks_col_type")}</th>
          <th>{Strings.t("webhooks_col_sent_when")}</th>
          <th>{Strings.t("webhooks_col_status")}</th>
        </tr>
        <tr :for={type <- @events} id={"event-" <> String.replace(type, ".", "-")}>
          <td class="k">{type}</td>
          <td>{Catalog.description(type)}</td>
          <td><.status_badge status={:live} /></td>
        </tr>
      </table>
    </section>
    <section class="dsec" id="signature">
      <h2 class="h3">{Strings.t("webhooks_section_signature")}</h2>
      <div class="cp tl-sig">
        <pre class="code"><code>{Highlight.to_html("Thamani-Signature: " <> @signature, :http)}</code></pre>
        <div class="cp-f">v1 = hex(HMAC-SHA256(secret, "&lt;t&gt;.&lt;body&gt;"))</div>
      </div>
    </section>
    <section class="dsec" id="retries">
      <h2 class="h3">{Strings.t("webhooks_section_retries")}</h2>
      <div class="tl-retries">
        <div :for={{attempt, seconds} <- @retries} class="tl-retry">
          <span class="mono">#{attempt}</span><b>{duration(seconds)}</b>
        </div>
      </div>
      <div class="page-chips">
        <span class="chip">{Strings.t("webhooks_retry_backoff")} <b>30 s × 2ⁿ, cap 4 h</b></span>
        <span class="chip" id="retry-total">
          {Strings.t("webhooks_retry_total")} <b>≈ {round(@retry_total / 3600)} h</b>
        </span>
      </div>
    </section>
    <section class="dsec" id="delivery-log">
      <h2 class="h3">{Strings.t("webhooks_section_delivery_log")}</h2>
      <.link
        navigate={Nav.path(Nav.operation_path(@redeliver.id), @docs_prefix)}
        class="chip chip-op tl-op"
      >
        <.method_tag method={@redeliver.method} size={:chip} />{@redeliver.path}
      </.link>
      <div class="tl-empty" id="delivery-log-empty">
        <.d_icon name="tray" size={20} />
        <b>{Strings.t("empty_webhook_deliveries_title")}</b>
        <p>{Strings.t("empty_webhook_deliveries_body")}</p>
      </div>
    </section>
    """
  end

  # --- Sandbox -----------------------------------------------------------------

  defp page(%{live_action: :sandbox} = assigns) do
    ~H"""
    <p class="lead page-l">{Strings.t("sandbox_page_lead")}</p>
    {rail(assigns)}
    <section class="dsec" id="base-urls">
      <h2 class="h3">{Strings.t("sandbox_section_base_urls")}</h2>
      <p class="mono tl-host" id="api-base">{@base_url}</p>
      <div class="tl-scroll">
        <table class="tb2 tl-base">
          <tr>
            <th>{Strings.t("sandbox_envs_col_environment")}</th>
            <th>{Strings.t("sandbox_envs_col_base_url")}</th>
            <th>{Strings.t("sandbox_col_gs1")}</th>
          </tr>
          <tr>
            <td class="k">td_test_</td>
            <td id="test-mode-row">Checked, simulated and rolled back</td>
            <td>{Strings.t("sandbox_gs1_simulated")}</td>
          </tr>
          <tr>
            <td class="k">td_live_</td>
            <td id="live-mode-row">Saved, sent and charged</td>
            <td>{Strings.t("sandbox_gs1_live")}</td>
          </tr>
        </table>
      </div>
      <p class="ref-cap">
        {Strings.t("sandbox_envs_caption")} {Strings.t("sandbox_mode_caption")}
      </p>
      <p class="p tl-p">{Strings.t("sandbox_data_caption")}</p>
      <p class="p tl-p">{Strings.t("sandbox_reset_note")}</p>
    </section>
    <section class="dsec" id="keys">
      <div class="tl-kh">
        <h2 class="h3">{Strings.t("sandbox_section_keys")}</h2>
        <span class="chip tl-sample" id="sample-data-chip">{Strings.t("sandbox_keys_label")}</span>
        <a href={Nav.path(@keys_url, @docs_prefix)} class="btn pri tl-new" id="new-key">
          <.d_icon name="plus" size={14} />{Strings.t("sandbox_new_key")}
        </a>
      </div>
      <p class="mono tl-host">
        Authorization: Bearer td_test_&lt;credential_id&gt;.&lt;secret&gt; or td_live_… · stored as a SHA-256 hash
      </p>
      <div class="tl-scroll">
        <table class="tb2 tl-keys">
          <tr>
            <th>{Strings.t("sandbox_col_name")}</th>
            <th>{Strings.t("sandbox_col_credential")}</th>
            <th>{Strings.t("sandbox_col_env")}</th>
            <th>{Strings.t("sandbox_col_grants")}</th>
            <th>{Strings.t("sandbox_keys_col_created")}</th>
            <th>{Strings.t("sandbox_col_last_used")}</th>
            <th></th>
          </tr>
          <tr :for={{name, prefix, env, grants, created, used} <- @keys}>
            <td class="cut tl-name" title={name}>{name}</td>
            <td class="k">{prefix}</td>
            <td class="ty">{env}</td>
            <td class="ty cut tl-grants" title={grants}>{grants}</td>
            <td class="ty">{created}</td>
            <td class="ty">{used}</td>
            <td>
              <a href={Nav.path(@keys_url, @docs_prefix)} class="tl-revoke">{Strings.t(
                "sandbox_revoke"
              )}</a>
            </td>
          </tr>
        </table>
      </div>
      <p class="ref-cap" id="sample-data-caption">{Strings.t("sandbox_keys_caption")}</p>
      <p class="p tl-p">{Strings.t("sandbox_keys_note")}</p>
    </section>
    """
  end

  # --- Changelog -------------------------------------------------------------------

  defp page(%{live_action: :changelog} = assigns) do
    ~H"""
    <div class="page-chips">
      <a class="chip" href={Nav.path(@rss, @docs_prefix)} id="rss-link"><.d_icon name="rss" size={12} />{host_path(
        :docs,
        "/changelog.rss"
      )}</a>
      <span class="chip">{Strings.t("changelog_policy")}</span>
    </div>
    <div :if={@entries == []} class="tl-empty">
      <b>{Strings.t("empty_changelog_title")}</b>
      <p>{Strings.t("empty_changelog_body")}</p>
    </div>
    <section :for={{entry, i} <- Enum.with_index(@entries)} class="dsec tl-entry" id={"entry-#{i}"}>
      <div class="tl-eh">
        <span class="mono">
          {if entry.date, do: Date.to_iso8601(entry.date), else: Strings.t("changelog_planned")}
        </span>
        <span class="chip">{entry.version}</span>
      </div>
      <div :for={{label, routes} <- entry.changes} class="tl-change">
        <span class={["bdg", entry.kind == :planned && "bdg-planned"]}><i></i>{label}</span>
        <span class="tl-routes">
          <%= for route <- routes do %>
            <% op = Changelog.operation(route) %>
            <.link
              :if={op}
              navigate={Nav.path(Nav.operation_path(op.id), @docs_prefix)}
              class="chip chip-op"
            >{route}</.link>
            <span :if={!op} class="chip">{route}</span>
          <% end %>
        </span>
      </div>
      <p class="p tl-p">{entry.summary}</p>
    </section>
    """
  end

  defp rail(%{live_action: :webhooks} = assigns) do
    ~H"""
    <div class="codegrp">
      <.code_panel id="verify-signature" title={Strings.t("webhooks_verify_label")} code={@verify} />
    </div>
    <.toc toc={for {id, key} <- @toc, do: %{id: id, title: Strings.t(key)}} />
    """
  end

  defp rail(%{live_action: :sandbox} = assigns) do
    ~H"""
    <div class="codegrp">
      <.code_panel id="sandbox-me" title={"GET " <> @me.path} code={@me_code} />
      <p class="ref-cap">{Strings.html("sandbox_sample_request_caption")}</p>
      <.json_panel
        :if={@me_response}
        id="sandbox-me-response"
        title={Strings.t("label_response")}
        body={@me_response}
        status="200"
      />
    </div>
    <.toc toc={for {id, key} <- @toc, do: %{id: id, title: Strings.t(key)}} />
    """
  end
end
