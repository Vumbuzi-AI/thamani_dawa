defmodule ThamaniDawaWeb.PageComponents do
  @moduledoc """
  Layout components for public marketing and legal pages.

  Imported globally via `html_helpers/0` in `ThamaniDawaWeb`, so all components
  are available in every template and LiveView without additional imports.

  ## Components

  - `site_header/1`    — Shared marketing navbar (matches the static home page)
  - `site_footer/1`    — Shared marketing footer (matches the static home page)
  - `page_footer/1`    — Shared site footer with active-link pattern matching
  - `legal_hero/1`     — Header band used by Privacy and Terms pages
  - `legal_toc/1`      — Numbered table of contents
  - `legal_section/1`  — Numbered prose section scaffold (anchor + badge + h2 + slot)
  - `legal_page_nav/1` — "← Back / Back to top ↑" navigation strip
  """

  use Phoenix.Component

  alias Phoenix.LiveView.JS

  import ThamaniDawaWeb.TDComponents, only: [td_button: 1, td_icon: 1]

  alias ThamaniDawa.Accounts.Scope

  # ============================================================
  # site_header / site_footer
  # ============================================================

  @arrow_path "m221.66 133.66l-72 72a8 8 0 0 1-11.32-11.32L196.69 136H40a8 8 0 0 1 0-16h156.69l-58.35-58.34a8 8 0 0 1 11.32-11.32l72 72a8 8 0 0 1 0 11.32"

  @doc """
  Renders the shared marketing header: the same navbar as the static home
  page (`priv/static/landing/home.html`), so every public page matches it.

  Styles live in `priv/static/landing/site-chrome.css`. The theme buttons
  (`data-site-theme`) and the menu toggle (`data-site-nav-toggle`) are wired
  by the theme script in the root and site layouts.

  ## Examples

      <.site_header current="simulator" />
  """
  attr :current, :string, default: nil, doc: "the nav link to mark as the current page"

  def site_header(assigns) do
    assigns = assign(assigns, :arrow, @arrow_path)

    ~H"""
    <header class="tds-nav" id="site-header">
      <div class="tds-wrap">
        <a class="tds-brand" href="/" aria-label="Thamani Dawa home">
          <img src="/images/logo-transparent.png" alt="Thamani Dawa" width="205" height="32" />
        </a>
        <div class="tds-actions">
          <a class="tds-btn" href="/signup">
            Get compliant<svg viewBox="0 0 256 256" aria-hidden="true"><path
              fill="currentColor"
              d={@arrow}
            /></svg>
          </a>
          <button
            class="tds-toggle"
            type="button"
            data-site-nav-toggle
            aria-expanded="false"
            aria-controls="site-nav"
            aria-label="Menu"
          >
            <svg width="16" height="16" viewBox="0 0 256 256" aria-hidden="true">
              <path
                fill="currentColor"
                d="M224 128a8 8 0 0 1-8 8H40a8 8 0 0 1 0-16h176a8 8 0 0 1 8 8M40 72h176a8 8 0 0 0 0-16H40a8 8 0 0 0 0 16m176 112H40a8 8 0 0 0 0 16h176a8 8 0 0 0 0-16"
              />
            </svg>
          </button>
        </div>
        <nav class="tds-nav-r" id="site-nav" aria-label="Primary">
          <a class="tds-link" href="/#manufacturers">Manufacturers</a>
          <a class="tds-link" href="/#distributors">Distributors</a>
          <a class="tds-link" href="/#compliance">Compliance</a>
          <a class="tds-link" href="/docs" aria-current={@current == "docs" && "page"}>
            <svg width="14" height="14" viewBox="0 0 256 256" aria-hidden="true"><path
                fill="currentColor"
                d="M69.12 94.15L28.5 128l40.62 33.85a8 8 0 1 1-10.24 12.29l-48-40a8 8 0 0 1 0-12.29l48-40a8 8 0 0 1 10.24 12.3m176 27.7l-48-40a8 8 0 1 0-10.24 12.3L227.5 128l-40.62 33.85a8 8 0 1 0 10.24 12.29l48-40a8 8 0 0 0 0-12.29m-82.39-89.37a8 8 0 0 0-10.25 4.79l-64 176a8 8 0 0 0 4.79 10.26A8.1 8.1 0 0 0 96 224a8 8 0 0 0 7.52-5.27l64-176a8 8 0 0 0-4.79-10.25"
              /></svg>Developers<span class="tds-new">New</span>
          </a>
          <div class="tds-thm" role="group" aria-label="Theme">
            <button
              type="button"
              data-site-theme="system"
              aria-label="Use system theme"
              title="System"
            >
              <svg
                width="14"
                height="14"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                stroke-linecap="round"
                stroke-linejoin="round"
                aria-hidden="true"
              ><rect x="3" y="4" width="18" height="12" rx="1" /><path d="M8 20h8M12 16v4" /></svg>
            </button>
            <button type="button" data-site-theme="light" aria-label="Use light theme" title="Light">
              <svg
                width="14"
                height="14"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                stroke-linecap="round"
                stroke-linejoin="round"
                aria-hidden="true"
              ><circle cx="12" cy="12" r="4" /><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4" /></svg>
            </button>
            <button type="button" data-site-theme="dark" aria-label="Use dark theme" title="Dark">
              <svg
                width="14"
                height="14"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                stroke-linecap="round"
                stroke-linejoin="round"
                aria-hidden="true"
              ><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z" /></svg>
            </button>
          </div>
          <a class="tds-link" href="/simulator" aria-current={@current == "simulator" && "page"}>
            Simulator
          </a>
          <a class="tds-link" href="/contact" aria-current={@current == "contact" && "page"}>
            Contact
          </a>
          <a class="tds-link tds-login" href="/login">Log in</a>
          <a class="tds-btn tds-cta" href="/signup">
            Get compliant<svg viewBox="0 0 256 256" aria-hidden="true"><path
              fill="currentColor"
              d={@arrow}
            /></svg>
          </a>
        </nav>
      </div>
    </header>
    """
  end

  @doc """
  Renders the shared marketing footer, the same as the static home page's.

  ## Examples

      <.site_footer />
  """
  def site_footer(assigns) do
    ~H"""
    <footer class="tds-footer">
      <div class="tds-wrap">
        <div class="tds-fcols">
          <div class="tds-fbrand">
            <a class="tds-fname" href="/">Thamani Dawa</a>
            <p>GS1-based traceability for the medicine supply chain.</p>
          </div>
          <div class="tds-fcol">
            <h3>Platform</h3>
            <a href="/#manufacturers">Manufacturers</a>
            <a href="/#distributors">Distributors</a>
            <a href="/docs">Developers</a>
            <a href="/login">Log in</a>
            <a href="/signup">Create account</a>
            <a href="/simulator">Simulator</a>
          </div>
          <div class="tds-fcol">
            <h3>Company</h3>
            <a href="/contact">Contact</a>
          </div>
          <div class="tds-fcol">
            <h3>Legal</h3>
            <a href="/privacy">Privacy policy</a>
            <a href="/terms">Terms of service</a>
          </div>
        </div>
        <div class="tds-fbottom">
          <div>&copy; 2026 Thamani Dawa</div>
          <div class="tds-fthm" role="group" aria-label="Theme">
            <button type="button" data-site-theme="light">Light</button>
            <button type="button" data-site-theme="dark">Dark</button>
            <button type="button" data-site-theme="system">System</button>
          </div>
        </div>
      </div>
    </footer>
    """
  end

  # ============================================================
  # page_footer
  # ============================================================

  @doc """
  Renders the shared site footer.

  Accepts `active_link` to mark the current page's link in the Legal column.
  The name is 16px medium ink. Labels, links, and the copyright use the
  product type scale on a calm surface (`--color-td-surface`) with a hairline.

  ## Examples

      <.page_footer active_link={:privacy} />
      <.page_footer active_link={:terms} />
      <.page_footer />
  """
  attr :active_link, :atom,
    values: [:privacy, :terms, :contact, :none],
    default: :none,
    doc: "which legal link is the current page (highlights it in the footer)"

  attr :theme_toggle, :boolean,
    default: false,
    doc: "show the system, light, and dark theme control beside the copyright"

  def page_footer(assigns) do
    ~H"""
    <footer class="w-full border-t border-solid border-td-hairline bg-td-surface px-td-6 pt-td-8 pb-td-6 font-sans text-td-ink">
      <div class="mx-auto max-w-6xl">
        <div class="mb-td-8 grid grid-cols-2 gap-td-8 md:grid-cols-4">
          <%!-- Brand --%>
          <div class="col-span-2 md:col-span-1">
            <a href="/" class="text-td-16 font-td-medium tracking-td text-td-ink no-underline">
              Thamani Dawa
            </a>

            <p class="mt-td-3 max-w-[200px] text-td-14 leading-normal text-td-ink-2">
              Seamless pharmacy management for Kenya.
            </p>
          </div>
          <%!-- Product --%>
          <div>
            <p class="mb-td-4 text-td-12 font-td-medium tracking-td text-td-ink-2 normal-case">
              Product
            </p>

            <ul class="m-0 flex list-none flex-col gap-td-3 p-0">
              <li><a href="/login" class={footer_link_classes(false)}>Log In</a></li>

              <li><a href="/signup" class={footer_link_classes(false)}>Sign Up</a></li>

              <li><a href="/#features" class={footer_link_classes(false)}>Features</a></li>
            </ul>
          </div>
          <%!-- Company --%>
          <div>
            <p class="mb-td-4 text-td-12 font-td-medium tracking-td text-td-ink-2 normal-case">
              Company
            </p>

            <ul class="m-0 flex list-none flex-col gap-td-3 p-0">
              <li><a href="/contact" class={footer_link_classes(false)}>Contact</a></li>
            </ul>
          </div>
          <%!-- Legal — active link is pattern-matched --%>
          <div>
            <p class="mb-td-4 text-td-12 font-td-medium tracking-td text-td-ink-2 normal-case">
              Legal
            </p>

            <ul class="m-0 flex list-none flex-col gap-td-3 p-0">
              <li>
                <a href="/privacy" class={footer_link_classes(@active_link == :privacy)}>
                  <%= if @active_link == :privacy do %>
                    Privacy Policy ←
                  <% else %>
                    Privacy Policy
                  <% end %>
                </a>
              </li>

              <li>
                <a href="/terms" class={footer_link_classes(@active_link == :terms)}>
                  <%= if @active_link == :terms do %>
                    Terms of Service ←
                  <% else %>
                    Terms of Service
                  <% end %>
                </a>
              </li>
            </ul>
          </div>
        </div>

        <div class={[
          "border-t border-solid border-td-hairline pt-td-6",
          @theme_toggle && "flex flex-wrap items-center justify-between gap-td-4"
        ]}>
          <p class="m-0 text-td-14 text-td-ink-2">
            © 2025 Thamani Dawa. All rights reserved. · Licensed healthcare software · Kenya
          </p>
          <.footer_theme_toggle :if={@theme_toggle} />
        </div>
      </div>
    </footer>
    """
  end

  # Same preference store as the account menu (`phx:set-theme` in root.html.heex).
  attr :id, :string, default: "footer-theme"

  defp footer_theme_toggle(assigns) do
    ~H"""
    <div id={@id} class="td-theme" role="group" aria-label="Appearance">
      <button
        :for={
          {pref, label, icon} <- [
            {"system", "Use system theme", "desktop"},
            {"light", "Use light theme", "sun"},
            {"dark", "Use dark theme", "moon"}
          ]
        }
        type="button"
        id={"#{@id}-#{pref}"}
        class="td-icon-btn"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme={pref}
        aria-label={label}
        aria-pressed="false"
      >
        <.td_icon name={icon} />
      </button>
    </div>
    """
  end

  # Current legal link is medium ink. The others stay muted body text.
  defp footer_link_classes(true),
    do: "text-td-14 font-td-medium tracking-td text-td-ink no-underline"

  defp footer_link_classes(false),
    do: "text-td-14 font-td-regular tracking-td text-td-ink-2 no-underline hover:text-td-ink"

  # ============================================================
  # legal_hero
  # ============================================================

  @doc """
  Renders the dark Forest-green hero band used on Privacy and Terms pages.

  ## Examples

      <.legal_hero
        title="Privacy Notice"
        subtitle="This notice describes how Thamani Dawa collects, uses, and protects your personal information."
        date_label="Last updated: April 17, 2026"
      />

      <.legal_hero
        title="Terms of Service"
        subtitle="Please read these Terms carefully before using the platform."
        date_label="Effective: April 17, 2026"
      />
  """
  attr :title, :string, required: true, doc: "main page heading"
  attr :subtitle, :string, required: true, doc: "subtitle paragraph under the heading"
  attr :badge_label, :string, default: "Legal", doc: "pill badge text"

  attr :date_label, :string,
    required: true,
    doc: "date string, e.g. 'Last updated: April 17, 2026'"

  def legal_hero(assigns) do
    ~H"""
    <section class="border-b border-td-line">
      <div class="mx-auto max-w-3xl px-5 pb-14 pt-16 lg:pt-24">
        <p class="font-mono text-xs text-td-ink3">{@badge_label} · {@date_label}</p>

        <h1 class="mt-3 text-4xl font-medium tracking-tight sm:text-5xl">
          {@title}
        </h1>

        <p class="mt-5 max-w-xl text-lg text-td-ink2">
          {@subtitle}
        </p>
      </div>
    </section>
    """
  end

  # ============================================================
  # legal_toc
  # ============================================================

  @doc """
  Renders a numbered table of contents for legal pages.

  Accepts a list of `{anchor, label}` string tuples.
  Renders each as a green pill-number + underlined anchor link.

  ## Examples

      <.legal_toc entries={[
        {"what-we-collect", "What information do we collect?"},
        {"how-we-process",  "How do we process your information?"}
      ]} />
  """
  attr :entries, :list,
    required: true,
    doc: "list of {anchor_string, label_string} tuples"

  def legal_toc(assigns) do
    ~H"""
    <div class="mb-14">
      <p class="mb-3 font-mono text-xs text-td-ink3">Contents</p>

      <ol class="grid border-t border-td-line">
        <%= for {{anchor, label}, idx} <- Enum.with_index(@entries, 1) do %>
          <li class="border-b border-td-line">
            <a href={"##{anchor}"} class="flex gap-4 py-3 text-sm hover:text-td-ink2">
              <span class="w-6 shrink-0 font-mono text-xs leading-5 text-td-ink3">
                {idx |> Integer.to_string() |> String.pad_leading(2, "0")}
              </span>
              <span>{label}</span>
            </a>
          </li>
        <% end %>
      </ol>
    </div>
    """
  end

  # ============================================================
  # legal_section
  # ============================================================

  @doc """
  Renders a numbered prose section for legal pages.

  Wraps the repeated pattern: scroll anchor div → section-number badge →
  h2 title → inner content slot.

  ## Examples

      <.legal_section id="what-we-collect" number={1} title="What Information Do We Collect?">
        <p>...</p>
        <ul>...</ul>
      </.legal_section>
  """
  attr :id, :string, required: true, doc: "DOM id used as scroll anchor"
  attr :number, :any, required: true, doc: "section number displayed in the badge"
  attr :title, :string, required: true, doc: "section heading text"

  slot :inner_block, required: true

  def legal_section(assigns) do
    ~H"""
    <div id={@id} class="mb-14 scroll-mt-24">
      <div class="mb-4 flex items-baseline gap-4">
        <span class="font-mono text-xs text-td-ink3">{format_legal_number(@number)}</span>
        <h2 class="text-2xl font-medium tracking-tight">{@title}</h2>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end

  defp format_legal_number(n) when is_integer(n),
    do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  defp format_legal_number(n), do: to_string(n)

  # ============================================================
  # legal_page_nav
  # ============================================================

  @doc """
  Renders the "← Back to Thamani Dawa / Back to top ↑" navigation strip
  at the bottom of legal pages.

  ## Examples

      <.legal_page_nav />
      <.legal_page_nav back_href="/" back_label="← Back to Thamani Dawa" />
  """
  attr :back_href, :string, default: "/", doc: "href for the back link"
  attr :back_label, :string, default: "← Back to home", doc: "back link text"

  def legal_page_nav(assigns) do
    ~H"""
    <div class="flex items-center justify-between border-t border-td-line pt-8 text-sm">
      <a href={@back_href} class="text-td-ink2 hover:text-td-ink">{@back_label}</a>
      <a href="#main" class="text-td-ink2 hover:text-td-ink">Back to top ↑</a>
    </div>
    """
  end

  # ============================================================
  # page_navbar
  # ============================================================

  @doc """
  Full-width bar for public pages that use the app layout.
  Accepts `@current_scope` to route Dashboard to the signed-in portal.
  """
  attr :current_scope, :map, default: nil, doc: "The current scope for the user, if authenticated"

  def page_navbar(assigns) do
    ~H"""
    <header class="td-public-nav">
      <div class="td-public-nav-row">
        <a id="navbar-logo" href="/" class="td-public-nav-brand" aria-label="Thamani Dawa Home">
          <img src="/images/logo-transparent.png" alt="Thamani Dawa" class="td-public-nav-mark" />
        </a>

        <nav class="td-public-nav-links" aria-label="Primary">
          <a href="/#features">Features</a> <a href="/docs">Developers</a>
          <a href="/contact">Contact</a>
        </nav>

        <div class="td-public-nav-actions">
          <%= if @current_scope do %>
            <div
              class="flex items-center justify-center shrink-0 w-[36px] h-[36px] min-w-[36px] min-h-[36px] aspect-square rounded-full font-semibold text-sm transition-transform hover:scale-105"
              style="border-radius: 9999px; overflow: hidden;"
              title={@current_scope.user.name}
            >
              <ThamaniDawaWeb.GlassOrb.glass_orb
                seed={@current_scope.user.email || @current_scope.user.name || ""}
                id="navbar"
                class="orb"
                style="width:36px;height:36px;border-radius:50%"
              />
            </div>

            <.td_button variant="primary" href={dashboard_path(@current_scope)}>
              Dashboard
            </.td_button>

            <.link href="/logout" method="delete" class="td-public-nav-logout">
              Log out
            </.link>
          <% else %>
            <.td_button variant="secondary" href="/login">Log in</.td_button>
            <.td_button variant="primary" href="/signup">Sign up</.td_button>
          <% end %>
        </div>
      </div>
    </header>
    """
  end

  def dashboard_path(nil), do: "/login"
  def dashboard_path(%Scope{user: nil}), do: "/login"

  def dashboard_path(%Scope{} = scope), do: ThamaniDawaWeb.Portals.default_path(scope)

  def dashboard_path(_), do: "/login"
end
