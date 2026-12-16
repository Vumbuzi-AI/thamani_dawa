defmodule ThamaniDawaWeb.Docs.PageLive do
  @moduledoc """
  The concept and guide pages on the docs host. The route's live action is the
  page id in `ThamaniDawaWeb.Docs.Nav`; the content comes from
  `ThamaniDawaWeb.Docs.Pages` (the repo's Markdown guides and the R2 strings).
  """

  use Phoenix.LiveView

  import ThamaniDawaWeb.DocsComponents

  alias ThamaniDawaWeb.Docs.{Nav, Pages}
  alias ThamaniDawaWeb.Hosts

  @impl true
  def mount(_params, _session, socket) do
    id = socket.assigns.live_action
    {:ok, page} = Pages.fetch(id)
    nav = Nav.page!(id)

    {:ok,
     assign(socket,
       page: page,
       nav: nav,
       section: Nav.section_label(nav.section),
       page_title: page.title,
       canonical_url: Hosts.url(:docs, nav.path)
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.docs_shell docs_prefix={@docs_prefix}>
      <.docs_layout docs_prefix={@docs_prefix} current={@nav.id}>
        <div class="ah">
          <.crumbs section={@section} current={@page.title} />
          <h1 class="h1 page-t">{@page.title}</h1>
          <p :if={@page.lead} class="lead page-l">{@page.lead}</p>
        </div>
        <.toc toc={@page.toc} />
        <article class="md">
          {Phoenix.HTML.raw(String.replace(@page.html, ~s(href="/), ~s(href="#{@docs_prefix}/)))}
        </article>
      </.docs_layout>
    </.docs_shell>
    """
  end
end
