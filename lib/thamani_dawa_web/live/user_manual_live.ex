defmodule ThamaniDawaWeb.UserManualLive do
  @moduledoc """
  In-app user manual for the manufacturer and distributor portals: how each
  part of the portal is used, with screenshots, and how the portal connects to
  the mobile app, GS1 Kenya, TNT reporting and the partner API.
  """
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawaWeb.UserManual

  @impl true
  def mount(_params, _session, socket) do
    portal = socket.assigns.live_action
    [overview | sections] = UserManual.sections(portal)

    {:ok,
     socket
     |> assign(:portal, portal)
     |> assign(:page_title, "User manual")
     |> assign(:overview, overview)
     |> assign(:sections, Enum.with_index(sections, 1))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.portal_shell
      portal={@portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={"/#{@portal}/manual"}
    >
      <section id="user-manual" class="td-recipe td-manual">
        <.td_page_header title="User manual" subtitle={UserManual.intro(@portal)}>
          <:actions>
            <.td_button
              id="manual-download-pdf"
              variant="primary"
              href={"/#{@portal}/manual/pdf"}
              download={"thamani-dawa-#{@portal}-manual.pdf"}
              label="Download PDF"
            />
          </:actions>
        </.td_page_header>

        <div id="manual-overview" class="td-manual-intro">
          <p :for={paragraph <- @overview.paragraphs}>{paragraph}</p>

          <ol class="td-manual-flow" aria-label={@overview.title}>
            <li :for={{step, n} <- Enum.with_index(@overview.steps, 1)}>
              <span class="td-manual-flow-num">{n}</span>
              <span class="td-manual-flow-text">{step}</span>
            </li>
          </ol>
        </div>

        <div class="td-manual-layout">
          <nav id="manual-contents" class="td-manual-toc" aria-label="Manual contents">
            <p class="td-manual-toc-title">On this page</p>
            <a :for={{section, n} <- @sections} href={"#manual-" <> section.id}>
              <span class="td-manual-toc-num">{pad(n)}</span>
              {section.title}
            </a>
          </nav>

          <div class="td-manual-content">
            <article
              :for={{section, n} <- @sections}
              id={"manual-" <> section.id}
              class="td-manual-section"
            >
              <header class="td-manual-section-head">
                <span class="td-manual-section-num">{pad(n)}</span>
                <div class="td-manual-section-title">
                  <h2>{section.title}</h2>
                  <p :if={section[:summary]}>{section.summary}</p>
                </div>
                <.td_button
                  :if={section[:path]}
                  id={"manual-open-" <> section.id}
                  variant="secondary"
                  navigate={section.path}
                  glyph="arrow-up-right"
                  label="Open"
                />
              </header>

              <div class="td-manual-body">
                <p :for={paragraph <- section[:paragraphs] || []}>{paragraph}</p>

                <ol :if={section[:steps]} class="td-manual-steps">
                  <li :for={{step, i} <- Enum.with_index(section.steps, 1)}>
                    <span class="td-manual-num">{i}</span>
                    <span>{step}</span>
                  </li>
                </ol>

                <dl :if={section[:terms]} class="td-manual-terms">
                  <div :for={{term, meaning} <- section.terms}>
                    <dt>{term}</dt>
                    <dd>{meaning}</dd>
                  </div>
                </dl>

                <div :if={section[:phones]} class="td-manual-phones">
                  <img
                    :for={src <- section.phones}
                    src={src}
                    alt="Thamani Dawa mobile app screen"
                    loading="lazy"
                  />
                </div>

                <figure :if={section[:image]} class="td-manual-shot">
                  <div class="td-manual-shot-bar" aria-hidden="true">
                    <span class="td-manual-dots"><i></i><i></i><i></i></span>
                    <span class="td-manual-shot-url">{section[:path]}</span>
                  </div>
                  <img src={section.image} alt={section.title <> " screenshot"} loading="lazy" />
                </figure>
              </div>
            </article>
          </div>
        </div>
      </section>
    </Layouts.portal_shell>
    """
  end

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
end
