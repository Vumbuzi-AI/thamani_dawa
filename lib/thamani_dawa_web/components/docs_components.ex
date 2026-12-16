defmodule ThamaniDawaWeb.DocsComponents do
  @moduledoc """
  The shell and building blocks of the public developer docs (Doop canvas
  LQFIZlhE35, page "Developers", Variant 2 Merged).

  Styles live in `assets/css/docs.css`, which only the docs root layout loads.
  Class names follow the canvas frames so a frame and its component can be read
  side by side. Every string comes from `ThamaniDawaWeb.Docs.Strings`.
  """

  use Phoenix.Component

  alias Phoenix.LiveView.JS
  alias ThamaniDawaWeb.Docs.{Highlight, Nav, Strings}

  @doc "A Phosphor icon (regular weight, as on the canvas)."
  attr :name, :string, required: true
  attr :size, :integer, default: 14
  attr :class, :string, default: nil

  def d_icon(assigns) do
    assigns =
      assign(assigns, :class, Enum.join(["d-ic", assigns.class] |> Enum.reject(&is_nil/1), " "))

    ~H"""
    <Phosphor.icon
      name={@name}
      weight="regular"
      class={@class}
      style={"width:#{@size}px;height:#{@size}px"}
      aria-hidden="true"
    />
    """
  end

  @theme_options [
    {"system", "desktop", "theme_option_system"},
    {"light", "sun", "theme_option_light"},
    {"dark", "moon", "theme_option_dark"}
  ]

  @doc """
  The System / Light / Dark control. `variant` :bar is the icon-only control in
  the top bar (frame `.seg.thm`); :menu is the full-width control with labels in
  the mobile menu sheet (`.seg.thm-m`). The selected option is drawn by CSS from
  `<html data-theme>`; the root layout's script handles `phx:set-theme`.
  """
  attr :variant, :atom, default: :bar, values: [:bar, :menu]

  def theme_control(assigns) do
    assigns = assign(assigns, :options, @theme_options)

    ~H"""
    <div
      class={["seg", @variant == :bar && "thm", @variant == :menu && "thm-m"]}
      role="group"
      aria-label={Strings.t("theme_switch_label")}
    >
      <button
        :for={{value, icon, key} <- @options}
        type="button"
        data-phx-theme={value}
        phx-click={JS.dispatch("phx:set-theme")}
        title={Strings.t(key)}
        aria-label={@variant == :bar && Strings.t(key)}
        aria-pressed={to_string(value == "system")}
      >
        <.d_icon name={icon} size={if @variant == :bar, do: 14, else: 16} />
        <span :if={@variant == :menu}>{Strings.t(key)}</span>
      </button>
    </div>
    """
  end

  @doc """
  A client logo. Logos that are dark on light get a second, light-on-dark file
  (`cursor_dark.svg`, ...) that the dark theme swaps in.
  """
  attr :src, :string, required: true
  attr :class, :string, default: nil
  attr :size, :integer, default: 16

  def client_img(assigns) do
    assigns = assign(assigns, :dark, dark_logo(assigns.src))

    ~H"""
    <img
      class={["lg-l", @dark && "lg-has-dark", @class]}
      src={@src}
      alt=""
      width={@size}
      height={@size}
    /><img :if={@dark} class={["lg-d", @class]} src={@dark} alt="" width={@size} height={@size} />
    """
  end

  defp dark_logo(src) do
    cond do
      String.ends_with?(src, "/cursor_light.svg") ->
        String.replace(src, "cursor_light", "cursor_dark")

      String.ends_with?(src, "/codex_light.svg") ->
        String.replace(src, "codex_light", "codex_dark")

      String.ends_with?(src, "/grok-light.svg") ->
        String.replace(src, "grok-light", "grok-dark")

      String.ends_with?(src, "/openai.svg") ->
        String.replace(src, "openai.svg", "openai_dark.svg")

      true ->
        nil
    end
  end

  @doc "HTTP method tag. `size` :chip is the small tag inside a path chip."
  attr :method, :atom, required: true
  attr :size, :atom, default: :default, values: [:default, :chip, :side]

  def method_tag(assigns) do
    assigns = assign(assigns, :label, assigns.method |> Atom.to_string() |> String.upcase())

    ~H"""
    <span class={["m", @label, @size == :chip && "m-chip", @size == :side && "m-side"]}>{@label}</span>
    """
  end

  @doc "A method and path chip, linking to the operation's reference page."
  attr :operation, :map, required: true

  def op_chip(assigns) do
    ~H"""
    <span class="chip chip-op">
      <.method_tag method={@operation.method} size={:chip} />{@operation.path}
    </span>
    """
  end

  @doc "Copy-to-clipboard button. `value` is the text copied."
  attr :value, :string, required: true
  attr :id, :string, required: true
  attr :label, :string, default: nil

  def copy_button(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      class="cbtn"
      phx-hook="DocsCopy"
      data-copy={@value}
      data-copied-label={Strings.t("copied_label")}
      title={Strings.t("copy_label")}
      aria-label={@label || Strings.t("copy_label")}
    >
      <.d_icon name="copy" size={14} class="ic-copy" />
      <.d_icon name="check" size={14} class="ic-check" />
      <span class="tip" aria-live="polite">{Strings.t("copied_label")}</span>
    </button>
    """
  end

  @doc "The shared shell: top bar, page body, footer and the search dialog."
  attr :search_id, :string, default: "docs-search"
  attr :search?, :boolean, default: true, doc: "false outside a LiveView (the 404 page)"
  slot :inner_block, required: true

  attr :docs_prefix, :string, default: ""

  def docs_shell(assigns) do
    ~H"""
    <a class="skip" href="#main">{Strings.t("mobile_skip_link")}</a>
    <div class="col">
      <.top_bar docs_prefix={@docs_prefix} search_id={@search_id} search?={@search?} />
      <main id="main">
        {render_slot(@inner_block)}
      </main>
      <.docs_footer docs_prefix={@docs_prefix} />
    </div>
    <.mobile_menu docs_prefix={@docs_prefix} />
    <.live_component
      :if={@search?}
      module={ThamaniDawaWeb.Docs.SearchComponent}
      id={@search_id}
      docs_prefix={@docs_prefix}
    />
    """
  end

  attr :search_id, :string, required: true
  attr :search?, :boolean, default: true

  attr :docs_prefix, :string, default: ""

  defp top_bar(assigns) do
    assigns = assign(assigns, :links, Nav.top_links())

    ~H"""
    <header id="docs-site-header" class="tb">
      <div class="tb-l">
        <a href={Nav.app_url("/")} class="wm">
          <img src="/images/logo-transparent.png" alt="Thamani Dawa" width="205" height="32" />
        </a>
        <nav class="hn" aria-label="Primary">
          <a
            :for={link <- @links}
            href={Nav.path(link.href, @docs_prefix)}
            class={link[:current?] && "on"}
            aria-current={link[:current?] && "page"}
          >
            <ThamaniDawaWeb.CoreComponents.icon
              :if={link[:current?]}
              name="hero-code-bracket"
              class="site-code-icon"
            />
            {link.label}
            <span :if={link[:current?]} class="site-new">New</span>
          </a>
          <a href={Nav.app_url("/login")}>{Strings.t("top_log_in")}</a>
        </nav>
      </div>
      <div class="tb-r">
        <button
          :if={@search?}
          type="button"
          class="srch"
          phx-click={open_search(@search_id)}
          aria-label={Strings.t("search_aria_label")}
          aria-keyshortcuts="Meta+K Control+K"
        >
          <.d_icon name="magnifying-glass" size={14} />
          <span class="ph">{Strings.t("top_search")}</span>
          <span
            class="kbd"
            data-kbd-mod
            data-kbd-other={Strings.t("search_open_hint_other")}
          >
            {Strings.t("search_open_hint_mac")}
          </span>
        </button>
        <a id="docs-signup" class="site-signup" href={Nav.app_url("/signup")}>
          Get compliant
          <ThamaniDawaWeb.CoreComponents.icon name="hero-arrow-right" class="site-arrow" />
        </a>
        <.theme_control variant={:bar} />
        <button
          :if={@search?}
          type="button"
          class="cbtn tb-mobile"
          phx-click={open_search(@search_id)}
          aria-label={Strings.t("mobile_menu_search")}
        >
          <.d_icon name="magnifying-glass" size={18} />
        </button>
        <button
          type="button"
          class="cbtn tb-mobile"
          phx-click={open_menu()}
          aria-label={Strings.t("mobile_menu_open")}
          aria-controls="docs-menu"
        >
          <.d_icon name="list" size={18} />
        </button>
      </div>
    </header>
    """
  end

  attr :docs_prefix, :string, default: ""

  defp docs_footer(assigns) do
    assigns = assign(assigns, :columns, Nav.footer_columns())

    ~H"""
    <footer id="docs-site-footer" class="ft">
      <div class="ft-cols">
        <div>
          <a href={Nav.app_url("/")} class="wm">
            <img
              src="/images/logo-transparent.png"
              alt="Thamani Dawa"
              width="205"
              height="32"
              loading="lazy"
            />
          </a>
          <p>GS1-based traceability for the medicine supply chain.</p>
        </div>
        <div :for={{heading, links} <- @columns}>
          <div class="h">{heading}</div>
          <a :for={link <- links} class="l" href={Nav.path(link.href, @docs_prefix)}>{link.label}</a>
        </div>
      </div>
      <div class="ft-b">
        <span>{Strings.t("footer_copyright")}</span>
      </div>
    </footer>
    """
  end

  attr :docs_prefix, :string, default: ""

  defp mobile_menu(assigns) do
    assigns =
      assigns
      |> assign(:sections, Nav.sections())
      |> assign(:pages, Nav.visible_pages())

    ~H"""
    <div
      id="docs-menu"
      class="mm"
      style="display: none"
      role="dialog"
      aria-modal="true"
      aria-label={Strings.t("mobile_menu_title")}
      phx-window-keydown={close_menu(false)}
      phx-key="Escape"
    >
      <div class="mm-h">
        <.link navigate={Nav.path("/", @docs_prefix)} class="wm">Thamani Dawa</.link>
        <button
          id="docs-menu-close"
          type="button"
          class="cbtn"
          phx-click={close_menu()}
          aria-label={Strings.t("mobile_menu_close")}
        >
          <.d_icon name="x" size={18} />
        </button>
      </div>
      <nav class="mm-b" aria-label={Strings.t("mobile_menu_title")}>
        <a
          :for={link <- Nav.top_links()}
          href={Nav.path(link.href, @docs_prefix)}
          class={["mm-top", link[:current?] && "on"]}
          aria-current={link[:current?] && "page"}
        >
          {link.label}
        </a>
        <div :for={{section, label} <- @sections} class="mm-s">
          <div class="sl">{label}</div>
          <a
            :for={page <- Enum.filter(@pages, &(&1.section == section))}
            href={Nav.path(page.path, @docs_prefix)}
            class="pg"
          >
            {page.title}
          </a>
          <%= if section == :api_reference do %>
            <a
              :for={group <- Nav.groups()}
              href={Nav.path(Nav.group_path(group), @docs_prefix)}
              class="pg"
            >
              {group.title}
            </a>
          <% end %>
        </div>
      </nav>
      <div class="mm-f">
        <.theme_control variant={:menu} />
        <a class="btn sec mm-login" href={Nav.app_url("/login")}>{Strings.t("top_log_in")}</a>
      </div>
    </div>
    """
  end

  @doc """
  The two-column docs page (Doop usability round, 9 December 2026): a 256px
  sidebar and the article. There is no right rail; code panels sit inline in
  the article, in a `.codegrp`. `current` is the nav page id, or
  `{:operation, id}`.
  """
  attr :current, :any, required: true
  slot :inner_block, required: true

  attr :docs_prefix, :string, default: ""

  def docs_layout(assigns) do
    pages =
      Nav.visible_pages() |> Enum.filter(&(&1.built? and &1.id not in [:openapi, :llms_txt]))

    next =
      if assigns.current in [:manufacturer_quickstart, :distributor_quickstart] do
        Nav.page!(:authentication)
      else
        case Enum.find_index(pages, &(&1.id == assigns.current)) do
          nil -> nil
          index -> Enum.at(pages, index + 1)
        end
      end

    assigns = assign(assigns, :next_page, next)

    ~H"""
    <div class="dbody">
      <.sidebar docs_prefix={@docs_prefix} current={@current} />
      <div class="art">
        {render_slot(@inner_block)}
        <nav :if={@next_page} class="docs-next" aria-label="Next page">
          <.link navigate={Nav.path(@next_page.path, @docs_prefix)} class="btn sec lg">
            Next: {@next_page.title} <.d_icon name="arrow-right" size={14} />
          </.link>
        </nav>
      </div>
    </div>
    """
  end

  attr :current, :any, required: true

  attr :docs_prefix, :string, default: ""

  defp sidebar(assigns) do
    current_group =
      case assigns.current do
        {:operation, id} ->
          Enum.find_value(Nav.groups(), fn group ->
            Enum.any?(group.operations, &(&1.id == id)) && group.id
          end)

        {:group, id} ->
          id

        _ ->
          nil
      end

    assigns =
      assigns
      |> assign(:sections, Nav.sections())
      |> assign(:pages, Nav.visible_pages())
      |> assign(:current_group, current_group)

    ~H"""
    <nav class="side" aria-label={Strings.t("nav_api_reference")}>
      <%= for {section, label} <- @sections do %>
        <div class="sl">{label}</div>
        <%= if section == :api_reference do %>
          <details :for={group <- Nav.groups()} class="gd" open={group.id == @current_group}>
            <summary class="gt">
              <span class="gt-t">{group.title}</span>
              <.d_icon name="caret-right" size={12} class="gt-c" />
            </summary>
            <.link
              :for={op <- group.operations}
              navigate={Nav.path(Nav.operation_path(op.id), @docs_prefix)}
              class={["it", @current == {:operation, op.id} && "on"]}
              aria-current={@current == {:operation, op.id} && "page"}
            >
              <.method_tag method={op.method} size={:side} />
              <span class="t mono">{op.path}</span>
              <.status_badge status={op.status} />
            </.link>
          </details>
        <% else %>
          <.link
            :for={page <- Enum.filter(@pages, &(&1.section == section))}
            navigate={Nav.path(page.path, @docs_prefix)}
            class={["pg", @current == page.id && "on"]}
            aria-current={@current == page.id && "page"}
          >
            {page.title}
          </.link>
        <% end %>
      <% end %>
    </nav>
    """
  end

  @doc "Live or Planned badge."
  attr :status, :atom, required: true
  attr :size, :atom, default: :default

  def status_badge(assigns) do
    ~H"""
    <span class={["bdg", @size == :lg && "bdg-lg", @status == :planned && "bdg-planned"]}>
      <i></i>{if @status == :live, do: Strings.t("status_live"), else: Strings.t("planned_badge")}
    </span>
    """
  end

  @doc "Breadcrumbs: `Section / Current`."
  attr :section, :string, required: true
  attr :current, :string, required: true

  def crumbs(assigns) do
    ~H"""
    <div class="crumbs"><span>{@section}</span> <span>/</span> <b>{@current}</b></div>
    """
  end

  @doc "\"On this page\" links for a prose page."
  attr :toc, :list, required: true

  def toc(assigns) do
    ~H"""
    <nav :if={@toc != []} class="toc" aria-label={Strings.t("section_on_this_page")}>
      <span class="eyebrow">{Strings.t("section_on_this_page")}</span>
      <a :for={entry <- @toc} href={"#" <> entry.id}>{entry.title}</a>
    </nav>
    """
  end

  @doc """
  A code panel with a cURL / Python / Node / Java switch. `code` maps each
  language to its sample. Switching is client-side; the copy button copies the
  visible sample.
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :code, :map, required: true
  attr :tabs, :list, default: nil, doc: "`[{key, label}]` in place of the four languages"

  def code_panel(assigns) do
    tabs =
      assigns.tabs || Enum.map(ThamaniDawa.PartnerDocs.Samples.languages(), &{&1, lang_label(&1)})

    assigns =
      assigns
      |> assign(:languages, Enum.map(tabs, &elem(&1, 0)))
      |> assign(:labels, Map.new(tabs))

    ~H"""
    <div class="cp" id={@id}>
      <div class="cp-h">
        <div class="seg" role="tablist">
          <button
            :for={{lang, i} <- Enum.with_index(@languages)}
            type="button"
            role="tab"
            id={"#{@id}-tab-#{lang}"}
            class={i == 0 && "on"}
            aria-selected={to_string(i == 0)}
            phx-click={show_language(@id, lang, @languages)}
          >
            {@labels[lang]}
          </button>
        </div>
        <span class="fn">{@title}</span>
        <button
          type="button"
          id={"#{@id}-copy"}
          class="cbtn"
          phx-hook="DocsCopy"
          data-copy-from={"##{@id}"}
          data-copied-label={Strings.t("copied_label")}
          aria-label={Strings.t("copy_label")}
          title={Strings.t("copy_label")}
        >
          <.d_icon name="copy" size={14} class="ic-copy" />
          <.d_icon name="check" size={14} class="ic-check" />
          <span class="tip" aria-live="polite">{Strings.t("copied_label")}</span>
        </button>
      </div>
      <pre
        :for={{lang, i} <- Enum.with_index(@languages)}
        id={"#{@id}-#{lang}"}
        class="code"
        data-lang={lang}
        style={i > 0 && "display: none"}
      ><code>{Highlight.to_html(@code[lang], Highlight.tab_language(lang, @code[lang]))}</code></pre>
    </div>
    """
  end

  defp lang_label(:node), do: "Node"
  defp lang_label(lang), do: ThamaniDawa.PartnerDocs.Samples.label(lang)

  defp show_language(id, lang, languages) do
    Enum.reduce(languages, %JS{}, fn other, js ->
      if other == lang do
        js
        |> JS.show(to: "##{id}-#{other}")
        |> JS.show(to: "##{id}-connect-#{other}", display: "inline-flex")
        |> JS.add_class("on", to: "##{id}-tab-#{other}")
        |> JS.set_attribute({"aria-selected", "true"}, to: "##{id}-tab-#{other}")
      else
        js
        |> JS.hide(to: "##{id}-#{other}")
        |> JS.hide(to: "##{id}-connect-#{other}")
        |> JS.remove_class("on", to: "##{id}-tab-#{other}")
        |> JS.set_attribute({"aria-selected", "false"}, to: "##{id}-tab-#{other}")
      end
    end)
  end

  @doc "A JSON (or other) block with a title, a status chip and a copy button."
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :body, :string, required: true
  attr :status, :string, default: nil

  def json_panel(assigns) do
    ~H"""
    <div class="cp" id={@id}>
      <div class="cp-h">
        <span class="fn">{@title}</span>
        <div class="cp-r">
          <span :if={@status} class="chip"><span class="dot"></span><b>{@status}</b></span>
          <.copy_button id={"#{@id}-copy"} value={@body} />
        </div>
      </div>
      <pre class="code"><code>{Highlight.to_html(@body, :json)}</code></pre>
    </div>
    """
  end

  @doc "A host and path without the scheme, as the canvas prints URLs: `docs.example.com/mcp`."
  def host_path(surface, path),
    do: surface |> ThamaniDawaWeb.Hosts.url(path) |> String.replace(~r{^https?://}, "")

  @doc "Opens the search dialog and focuses its input."
  def open_search(js \\ %JS{}, id) do
    js
    |> JS.push_focus()
    |> JS.show(to: "##{id}-dialog", display: "flex")
    |> JS.add_class("d-lock", to: "body")
    |> JS.dispatch("docs:search-open", to: "##{id}-dialog")
    |> JS.focus(to: "##{id}-input")
  end

  @doc "Closes the search dialog."
  def close_search(js \\ %JS{}, id) do
    js
    |> JS.hide(to: "##{id}-dialog")
    |> JS.remove_class("d-lock", to: "body")
    |> JS.pop_focus()
  end

  defp open_menu(js \\ %JS{}) do
    js
    |> JS.push_focus()
    |> JS.show(to: "#docs-menu", display: "flex")
    |> JS.add_class("d-lock", to: "body")
    |> JS.focus(to: "#docs-menu-close")
  end

  # The Escape handler (restore? false) leaves the focus stack alone: the
  # search dialog shares it and also closes on Escape.
  defp close_menu(restore? \\ true) do
    js =
      %JS{}
      |> JS.hide(to: "#docs-menu")
      |> JS.remove_class("d-lock", to: "body")

    if restore?, do: JS.pop_focus(js), else: js
  end
end
