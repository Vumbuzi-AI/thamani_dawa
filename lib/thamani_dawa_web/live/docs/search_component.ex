defmodule ThamaniDawaWeb.Docs.SearchComponent do
  @moduledoc """
  The docs Cmd-K search dialog (Doop frame 1bc1S7fg4a).

  Opening and closing are client-side (`DocsComponents.open_search/2`), so the
  dialog appears without a round trip. Typing runs `ThamaniDawaWeb.Docs.Search`
  on the server. The `DocsSearch` hook in `assets/js/docs.js` handles the
  keyboard: Cmd-K or Ctrl-K and "/" open, arrows move, Enter opens, Esc closes,
  and Tab cycles the All / Pages / API filters through `next_filter`.
  """

  use Phoenix.LiveComponent

  import ThamaniDawaWeb.DocsComponents

  alias ThamaniDawaWeb.Docs.{Nav, Search, Strings}

  @impl true
  def mount(socket) do
    {:ok, assign(socket, query: "", filter: :all, groups: [])}
  end

  @impl true
  def update(assigns, socket),
    do: {:ok, assign(socket, id: assigns.id, docs_prefix: assigns[:docs_prefix] || "")}

  @impl true
  def handle_event("search", %{"q" => query}, socket) do
    {:noreply, socket |> assign(:query, query) |> run()}
  end

  def handle_event("filter", %{"filter" => filter}, socket) do
    filter = Enum.find(Search.filters(), :all, &(Atom.to_string(&1) == filter))
    {:noreply, socket |> assign(:filter, filter) |> run()}
  end

  def handle_event("next_filter", _params, socket) do
    {:noreply, socket |> assign(:filter, Search.next_filter(socket.assigns.filter)) |> run()}
  end

  def handle_event("clear", _params, socket) do
    {:noreply, socket |> assign(:query, "") |> run()}
  end

  defp run(socket) do
    assign(socket, :groups, Search.search(socket.assigns.query, socket.assigns.filter))
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        blank?: String.trim(assigns.query) == "",
        filters: [
          all: Strings.t("search_filter_all"),
          pages: Strings.t("search_filter_pages"),
          api: Strings.t("search_filter_api")
        ]
      )

    ~H"""
    <div
      id={"#{@id}-dialog"}
      class="ck-scrim"
      style="display: none"
      phx-hook="DocsSearch"
      data-close={close_search(@id)}
      data-open={open_search(@id)}
      data-target={@myself}
    >
      <div
        class="ck"
        role="dialog"
        aria-modal="true"
        aria-label={Strings.t("search_aria_label")}
        phx-click-away={close_search(@id)}
      >
        <form
          id={"#{@id}-form"}
          class="ck-h"
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
          role="search"
        >
          <.d_icon name="magnifying-glass" size={18} class="ck-ic" />
          <input
            id={"#{@id}-input"}
            name="q"
            type="search"
            value={@query}
            class="ck-in"
            placeholder={Strings.t("search_placeholder")}
            aria-label={Strings.t("search_aria_label")}
            aria-controls={"#{@id}-results"}
            autocomplete="off"
            spellcheck="false"
            phx-debounce="80"
          />
          <div class="seg" role="radiogroup" aria-label={Strings.t("search_hint_filter")}>
            <button
              :for={{value, label} <- @filters}
              type="button"
              role="radio"
              aria-checked={to_string(value == @filter)}
              class={value == @filter && "on"}
              phx-click="filter"
              phx-value-filter={value}
              phx-target={@myself}
            >
              {label}
            </button>
          </div>
          <button type="button" class="kbd ck-esc" phx-click={close_search(@id)}>esc</button>
        </form>

        <div id={"#{@id}-results"} class="ck-b" role="listbox">
          <p :if={@blank?} class="ck-note">{Strings.t("search_initial_state")}</p>

          <div :if={not @blank? and @groups == []} class="ck-empty">
            <p class="ck-empty-t">{Strings.t("search_empty_title", query: String.trim(@query))}</p>
            <p class="ck-note">{Strings.t("search_empty_body")}</p>
            <button type="button" class="btn sec" phx-click="clear" phx-target={@myself}>
              {Strings.t("search_empty_action")}
            </button>
          </div>

          <%= for {group, results} <- @groups do %>
            <div class="ck-g mono">{Search.group_label(group)}</div>
            <a
              :for={result <- results}
              href={Nav.path(result.href, @docs_prefix)}
              class="ck-r"
              role="option"
              data-result
              id={"#{@id}-#{result.id}"}
            >
              <span class="ck-ri"><.d_icon name={result.icon} size={16} /></span>
              <span class="ck-rt" phx-no-format><%= for {text, hit?} <- result.segments do %><b :if={hit?}>{text}</b><span :if={not hit?}>{text}</span><% end %></span>
              <span class="ck-rm mono">{result.meta}</span>
              <span :if={result.status} class={["bdg", result.status == :planned && "bdg-planned"]}>
                <i></i>{if result.status == :live,
                  do: Strings.t("status_live"),
                  else: Strings.t("planned_badge")}
              </span>
              <span class="kbd ck-enter" aria-hidden="true">↵</span>
            </a>
          <% end %>
        </div>

        <div class="ck-f">
          <div class="ck-f1">
            <span class="ck-keys" title={Strings.t("search_tooltip_move")}>
              <span class="kbd" aria-label={Strings.t("search_hint_navigate")}>↑</span>
              <span class="kbd" aria-hidden="true">↓</span>
            </span>
            <span class="ck-keys" title={Strings.t("search_tooltip_open")}>
              <span class="kbd" aria-label={Strings.t("search_hint_open")}>↵</span>
            </span>
            <span class="ck-sp"></span>
            <span :if={Nav.ai_mcp_visible?()} class="mono ck-mcp">search_docs · {host_path(
              :docs,
              "/mcp"
            )}</span>
          </div>
          <div class="ck-f2">
            <span class="kbd">Tab</span>
            <span class="ck-hint">{Strings.t("search_hint_filter")}</span>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
