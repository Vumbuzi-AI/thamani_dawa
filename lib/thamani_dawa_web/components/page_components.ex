defmodule ThamaniDawaWeb.PageComponents do
  @moduledoc """
  Layout components for public marketing and legal pages.

  Imported globally via `html_helpers/0` in `ThamaniDawaWeb`, so all components
  are available in every template and LiveView without additional imports.

  ## Components

  - `site_footer/1`    — Shared marketing site footer (landing + contact pages)
  - `page_footer/1`    — Shared site footer with active-link pattern matching
  - `legal_hero/1`     — Dark hero band used by Privacy and Terms pages
  - `legal_toc/1`      — Numbered table of contents
  - `legal_section/1`  — Numbered prose section scaffold (anchor + badge + h2 + slot)
  - `legal_page_nav/1` — "← Back / Back to top ↑" navigation strip
  """

  use Phoenix.Component

  alias Phoenix.LiveView.JS

  import ThamaniDawaWeb.TDComponents, only: [td_button: 1, td_icon: 1]

  alias ThamaniDawa.Accounts.Scope

  # ============================================================
  # site_footer
  # ============================================================

  @doc """
  Renders the shared marketing site footer.

  Used by the landing page and the contact page so both render the exact
  same footer. Styles come from the marketing stylesheet (`.site-footer`
  and friends in `assets/css/landing.css`).

  ## Examples

      <.site_footer />
  """
  def site_footer(assigns) do
    ~H"""
    <footer class="site-footer">
      <div class="container footer-lead">
        <a class="footer-logo" href="/" aria-label="Thamani Dawa home"><img
          src="/images/logo-transparent.png"
          alt=""
          width="156"
          height="112"
        /></a><p>Pharmacy, lab, distribution, and warehouse, finally in one place.</p>
      </div><div class="container footer-grid">
        <div>
          <p class="footer-label">Product</p><a href="/#platform">Platform</a><a href="/#features">Features</a><a href="/login">Log in</a><a href="/signup">Create account</a>
        </div><div>
          <p class="footer-label">Company</p><a href="/#results">Why Thamani</a><a
            href={ThamaniDawaWeb.Hosts.url(:docs)}
            target="_blank"
            rel="noopener noreferrer"
          >Developers</a><a href="/contact">Contact</a>
        </div><div>
          <p class="footer-label">Legal</p><a href="/privacy">Privacy policy</a><a href="/terms">Terms of service</a>
        </div>
      </div><div class="container footer-bottom">
        <p>© 2026 Thamani Dawa</p><p>Healthcare software for Kenya</p>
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

  attr :back_href, :string, default: "/", doc: "href for the back link"

  def legal_hero(assigns) do
    ~H"""
    <section style="background: var(--thamani-forest); padding: 72px 24px 64px;">
      <div class="max-w-3xl mx-auto">
        <a
          href={@back_href}
          style="font-size: 13px; color: rgba(252,252,247,0.45); text-decoration: none; display: inline-flex; align-items: center; gap: 6px; margin-bottom: 32px;"
        >
          ← Home
        </a>
        <div class="flex items-center gap-3 mb-5">
          <span
            class="thamani-badge"
            style="background: var(--color-td-accent-tint); color: var(--thamani-forest); font-size: 11px;"
          >
            {@badge_label}
          </span>
          <span style="font-size: 12px; color: rgba(252,252,247,0.45);">
            {@date_label}
          </span>
        </div>
        <h1 style="font-size: clamp(32px, 4vw, 48px); font-weight: 350; letter-spacing: -0.72px; line-height: 1.1; color: var(--thamani-on-accent); text-wrap: balance; margin-bottom: 16px;">
          {@title}
        </h1>
        <p style="font-size: 17px; line-height: 1.65; color: rgba(252,252,247,0.6); max-width: 560px;">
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
    <div style="margin-bottom: 56px;">
      <p style="font-size: 11px; font-weight: 500; color: var(--thamani-subtle); letter-spacing: 0.09em; text-transform: uppercase; margin-bottom: 16px;">
        Table of Contents
      </p>
      <ol style="list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: 8px;">
        <%= for {{anchor, label}, idx} <- Enum.with_index(@entries, 1) do %>
          <li style="display: flex; align-items: baseline; gap: 10px;">
            <span style="font-size: 11px; font-weight: 500; color: var(--thamani-on-accent); background: var(--thamani-forest); border-radius: 1000px; padding: 2px 8px; flex-shrink: 0; font-variant-numeric: tabular-nums;">
              {idx}
            </span>
            <a
              href={"##{anchor}"}
              style="font-size: 15px; color: var(--thamani-forest); text-decoration: underline; text-underline-offset: 3px;"
            >
              {label}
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
    <div id={@id} style="margin-bottom: 56px; scroll-margin-top: 80px;">
      <div class="flex items-center gap-3 mb-4">
        <span class="thamani-badge">{@number}</span>
        <h2 style="font-size: 22px; font-weight: 400; color: var(--thamani-forest); letter-spacing: -0.3px; margin: 0;">
          {@title}
        </h2>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end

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
  attr :back_label, :string, default: "← Back to Thamani Dawa", doc: "back link text"

  def legal_page_nav(assigns) do
    ~H"""
    <div style="border-top: 1px solid var(--thamani-stone); padding-top: 32px; display: flex; align-items: center; justify-content: space-between;">
      <a
        href={@back_href}
        style="font-size: 14px; color: var(--thamani-pewter); text-decoration: underline; text-underline-offset: 3px;"
      >
        {@back_label}
      </a>
      <a
        href="#"
        style="font-size: 14px; color: var(--thamani-pewter); text-decoration: underline; text-underline-offset: 3px;"
      >
        Back to top ↑
      </a>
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
          <a href="/#features">Features</a>
          <a href={ThamaniDawaWeb.Hosts.url(:docs)} target="_blank" rel="noopener noreferrer">Developers</a>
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
