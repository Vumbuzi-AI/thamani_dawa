defmodule ThamaniDawaWeb.UserManualLive do
  @moduledoc """
  In-app user manual for the manufacturer and distributor portals: how each
  part of the portal is used, with screenshots, and how the portal connects to
  the mobile app, GS1 Kenya, TNT reporting and the partner API.
  """
  use ThamaniDawaWeb, :live_view

  alias ThamaniDawaWeb.UserManual
  alias ThamaniDawaWeb.ManufacturerAggregationLive.PalletLabel
  alias ThamaniDawaWeb.ManufacturerSsccLive.Label, as: ShipperLabel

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
  def render(%{portal: :headquarters} = assigns) do
    ~H"""
    <Layouts.org_shell flash={@flash} current_scope={@current_scope} current_path={~p"/org/manual"}>
      {manual(assigns)}
    </Layouts.org_shell>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.portal_shell
      portal={@portal}
      flash={@flash}
      current_scope={@current_scope}
      current_path={"/#{@portal}/manual"}
    >
      {manual(assigns)}
    </Layouts.portal_shell>
    """
  end

  defp manual(assigns) do
    ~H"""
    <section id="user-manual" class="td-recipe td-manual" phx-hook="ManualScroll">
      <.td_page_header title="User manual" subtitle={UserManual.intro(@portal)}>
        <:actions>
          <.td_button
            id="manual-download-pdf"
            variant="primary"
            href={pdf_path(@portal)}
            download={"thamani-dawa-#{@portal}-manual.pdf"}
            glyph="download-simple"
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
        <nav
          id="manual-contents"
          class="td-manual-toc"
          phx-update="ignore"
          aria-label="Manual contents"
        >
          <p class="td-manual-toc-title">On this page</p>

          <a :for={{section, n} <- @sections} href={"#manual-" <> section.id}>
            <span class="td-manual-toc-num">{pad(n)}</span> {section.title}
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
                  <span class="td-manual-num">{i}</span> <span>{step}</span>
                </li>
              </ol>

              <dl :if={section[:terms]} class="td-manual-terms">
                <div :for={{term, meaning} <- section.terms}>
                  <dt>{term}</dt>

                  <dd>{meaning}</dd>
                </div>
              </dl>

              <div
                :for={{title, phones} <- section[:phone_flows] || []}
                class="td-manual-phone-flow"
              >
                <h3 :if={title}>{title}</h3>

                <div class="td-manual-phones">
                  <figure :for={{screen, caption} <- phones} class="td-manual-phone">
                    <div class="td-manual-handset">
                      <div class="td-app-phone-glass">
                        <img
                          :if={is_binary(screen)}
                          src={screen}
                          alt={"Thamani Dawa mobile app screen. " <> caption}
                          loading="lazy"
                        /> <.phone_label :if={is_atom(screen)} screen={screen} />
                      </div>

                      <img
                        class="td-app-phone-chassis"
                        src={~p"/images/app-promo/iphone-chassis.png"}
                        alt=""
                        loading="lazy"
                      />
                    </div>

                    <figcaption>{caption}</figcaption>
                  </figure>
                </div>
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
    """
  end

  attr :screen, :atom, required: true

  defp phone_label(assigns) do
    {heading, kind, label} = UserManual.mobile_label(assigns.screen)
    assigns = assign(assigns, heading: heading, kind: kind, label: label)

    ~H"""
    <div class="td-manual-label-screen">
      <p class="td-manual-label-heading">{@heading}</p>
      <PalletLabel.sheet :if={@kind == :pallet} pallet={@label} id_prefix="manual-pallet" />
      <ShipperLabel.sheet
        :if={@kind == :shipper}
        sscc={@label}
        product_name="Ceftriaxone 1 g"
        id_prefix="manual-shipper"
      />
    </div>
    """
  end

  defp pdf_path(:headquarters), do: ~p"/org/manual/pdf"
  defp pdf_path(portal), do: "/#{portal}/manual/pdf"

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
end
