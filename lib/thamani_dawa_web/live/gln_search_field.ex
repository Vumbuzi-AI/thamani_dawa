defmodule ThamaniDawaWeb.GlnSearchField do
  @moduledoc """
  A GLN picker backed by the GS1 all-GLN directory search
  (`GlnLookup.search_destination/2`). Users never type a GLN by hand: they
  search by GLN, company or address and pick a result. The chosen GLN is
  submitted with the surrounding form through a hidden input named `name`,
  and the parent LiveView is told via `{:gln_selected, id, party}` (or
  `{:gln_selected, id, nil}` once the search is edited again).

  A LiveComponent because each picker owns its own async search state and
  several pages embed it.
  """

  use ThamaniDawaWeb, :live_component

  alias ThamaniDawa.Distributor.GlnLookup

  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:label, fn -> "GLN" end)
      |> assign_new(:required, fn -> false end)
      |> assign_new(:selected, fn -> assigns[:selected] end)
      |> assign_new(:results, fn -> [] end)
      |> assign_new(:status, fn -> :idle end)
      |> assign_new(:open?, fn -> false end)
      |> assign_new(:extra_results, fn -> [] end)

    {:ok, assign_new(socket, :query, fn -> label_for(socket.assigns.selected) end)}
  end

  def handle_event("search", %{"value" => query}, socket) do
    query = String.trim(query)
    if socket.assigns.selected, do: notify(socket, nil)

    socket = assign(socket, query: query, results: [], selected: nil, open?: true)

    if String.length(query) < 2 do
      {:noreply, assign(socket, :status, :idle)}
    else
      api_token = socket.assigns.api_token
      extra_results = socket.assigns.extra_results

      {:noreply,
       socket
       |> assign(:status, :searching)
       |> start_async(:search, fn ->
         {query,
          merge_results(extra_results, query, GlnLookup.search_destination(api_token, query))}
       end)}
    end
  end

  def handle_event("dismiss", _params, socket),
    do: {:noreply, assign(socket, :open?, false)}

  def handle_event("reopen", _params, socket),
    do: {:noreply, assign(socket, :open?, true)}

  def handle_event("select", %{"gln" => gln}, socket) do
    case Enum.find(socket.assigns.results, &(&1.gln == gln)) do
      nil ->
        {:noreply, socket}

      party ->
        notify(socket, party)

        {:noreply,
         assign(socket, selected: party, query: label_for(party), results: [], status: :selected)}
    end
  end

  def handle_async(:search, {:ok, {query, {:ok, results}}}, socket) do
    if socket.assigns.query == query,
      do: {:noreply, assign(socket, results: results, status: :complete)},
      else: {:noreply, socket}
  end

  def handle_async(:search, _result, socket),
    do: {:noreply, assign(socket, results: [], status: :unavailable)}

  defp notify(socket, party), do: send(self(), {:gln_selected, socket.assigns.id, party})

  defp merge_results(extra_results, query, {:ok, directory_results}) do
    term = String.downcase(query)

    local =
      Enum.filter(extra_results, fn party ->
        [party.gln, party.company, Map.get(party, :description), party.address]
        |> Enum.reject(&is_nil/1)
        |> Enum.any?(fn value -> String.contains?(String.downcase(value), term) end)
      end)

    (local ++ directory_results)
    |> Enum.uniq_by(& &1.gln)
    |> Enum.take(25)
    |> then(&{:ok, &1})
  end

  defp merge_results(_extra_results, _query, result), do: result

  defp label_for(nil), do: ""
  defp label_for(party), do: "#{party_gln(party)} · #{GlnLookup.party_label(party)}"

  defp party_gln(nil), do: nil
  defp party_gln(party), do: Map.get(party, :gln) || Map.get(party, :owning_party_gln)

  def render(assigns) do
    assigns = assign(assigns, :showing?, assigns.open? and assigns.results != [])

    ~H"""
    <div id={@id} class="space-y-2">
      <label for={"#{@id}-input"} class="thamani-label">
        {@label}<span :if={@required} aria-hidden="true" class="ml-0.5 text-red-700">*</span>
      </label>
      <input type="text" class="hidden" name={@name} value={party_gln(@selected)} />
      <div
        id={"#{@id}-combobox"}
        class="relative"
        phx-click-away={@showing? && "dismiss"}
        phx-window-keydown={@showing? && "dismiss"}
        phx-key="escape"
        phx-target={@myself}
      >
        <input
          id={"#{@id}-input"}
          type="search"
          value={@query}
          phx-keyup="search"
          phx-debounce="300"
          phx-focus="reopen"
          phx-target={@myself}
          autocomplete="off"
          placeholder="Search the GS1 directory by GLN, company, or address"
          class="thamani-input w-full"
        />
        <div
          :if={@showing?}
          id={"#{@id}-results"}
          role="listbox"
          class="absolute z-[70] mt-1 max-h-56 w-full overflow-y-auto rounded-xl border border-thamani-stone bg-td-surface py-1 shadow-lg"
        >
          <button
            :for={party <- @results}
            id={"#{@id}-option-#{party.gln}"}
            type="button"
            role="option"
            phx-click="select"
            phx-value-gln={party.gln}
            phx-target={@myself}
            class="block w-full px-3 py-2 text-left text-sm transition hover:bg-td-hover"
          >
            <span class="block font-mono font-semibold text-thamani-forest">{party.gln}</span>
            <span class="block text-xs text-thamani-pewter">
              {GlnLookup.party_label(party)} · {party.address || "—"}
            </span>
          </button>
        </div>
      </div>
      <p :if={String.length(@query) == 1} class="text-xs text-thamani-pewter">
        Type at least 2 characters to search the GS1 GLN directory.
      </p>
      <p :if={@status == :searching} class="text-xs text-thamani-pewter">
        <.icon name="hero-arrow-path" class="inline size-3.5 motion-safe:animate-spin" />
        Searching GS1 GLNs…
      </p>
      <p
        :if={@status == :complete and @results == []}
        class="rounded-lg bg-amber-50 px-3 py-2 text-xs font-semibold text-amber-800"
      >
        No GS1 GLNs match this search.
      </p>
      <p :if={@status == :unavailable} class="text-xs text-red-700">
        The GS1 GLN directory is unavailable. Try again in a moment.
      </p>
      <p
        :if={@selected}
        class="inline-flex items-center gap-1.5 rounded-lg bg-thamani-lime/30 px-3 py-2 text-xs font-semibold text-thamani-forest"
      >
        <.icon name="hero-check-circle" class="size-4" /> Selected from the GS1 directory
      </p>
    </div>
    """
  end
end
