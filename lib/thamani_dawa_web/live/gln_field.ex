defmodule ThamaniDawaWeb.GlnField do
  @moduledoc """
  TD GlnField (Doop `ckg2o1xqxy`): the one shared GLN search field for every
  form that picks a party. Typing a name or a GLN searches the organization's
  own sites, then the GS1 directory, in that order.

  States: `:idle`, `:searching`, `:results`, `:verified` (an own site, or a
  party from the GS1 directory) and `:error` (GS1 unreachable; own sites
  still show).

  The chosen GLN is submitted with the surrounding form through a hidden
  input named `name`. The parent is told `{:gln_selected, id, party}` (nil
  when the search is edited again), as a message to the LiveView, or through
  `send_update/3` when `notify` is `{component_module, component_id}`.

  Options: `scope` (`:all`, default, `:sites` for own sites only, or `:gs1`
  for the GS1 directory only, as when adding a customer) and
  `exclude_gln` (hide one GLN, such as the ship-from site).
  """

  use ThamaniDawaWeb, :live_component

  alias ThamaniDawa.Distributor.GlnLookup

  @limit 6

  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:label, fn -> "GLN" end)
      |> assign_new(:hint, fn -> nil end)
      |> assign_new(:required, fn -> false end)
      |> assign_new(:optional, fn -> false end)
      |> assign_new(:scope, fn -> :all end)
      |> assign_new(:exclude_gln, fn -> nil end)
      |> assign_new(:notify, fn -> nil end)
      |> assign_new(:readonly_selected, fn -> false end)
      |> assign_new(:placeholder, fn -> "Search by name or GLN" end)
      |> assign_new(:results, fn -> [] end)
      |> assign_new(:gs1_error?, fn -> false end)
      |> assign_new(:selected_party, fn -> assigns[:selected] end)

    socket =
      if Map.has_key?(assigns, :selected) and
           selected_changed?(assigns[:selected], socket.assigns[:selected_party]) do
        socket
        |> assign(selected_party: assigns[:selected])
        |> assign(party: assigns[:selected])
        |> assign(state: if(assigns[:selected], do: :verified, else: :idle))
        |> assign(query: label_for(assigns[:selected]))
        |> assign(results: [])
      else
        socket
      end

    socket =
      socket
      |> assign_new(:party, fn -> socket.assigns.selected_party end)
      |> assign_new(:state, fn -> if socket.assigns.selected_party, do: :verified, else: :idle end)

    {:ok, assign_new(socket, :query, fn -> label_for(socket.assigns.party) end)}
  end

  def handle_event("search", %{"value" => query}, socket) do
    query = String.trim(query)

    socket =
      assign(socket,
        query: query,
        results: [],
        state: if(String.length(query) < 2, do: :idle, else: :searching),
        gs1_error?: false
      )

    if String.length(query) < 2 do
      {:noreply, socket}
    else
      %{organization_id: org_id, api_token: token, scope: scope, exclude_gln: exclude} =
        socket.assigns

      {:noreply,
       socket
       |> start_async(:search, fn -> {query, search(org_id, token, scope, exclude, query)} end)}
    end
  end

  def handle_event("select", %{"gln" => gln}, socket) do
    case Enum.find(socket.assigns.results, &(&1.gln == gln)) do
      nil ->
        {:noreply, socket}

      party ->
        notify(socket, party)

        {:noreply,
         socket
         |> assign(selected_party: party, party: party)
         |> assign(query: label_for(party), results: [], state: :verified)}
    end
  end

  def handle_event("clear", _params, socket) do
    if socket.assigns.selected_party, do: notify(socket, nil)

    {:noreply,
     assign(socket,
       selected_party: nil,
       party: nil,
       query: "",
       results: [],
       state: :idle
     )}
  end

  def handle_async(:search, {:ok, {query, {results, gs1_error?}}}, socket) do
    if socket.assigns.query == query do
      state =
        cond do
          results != [] -> :results
          gs1_error? -> :error
          true -> :results
        end

      {:noreply, assign(socket, results: results, gs1_error?: gs1_error?, state: state)}
    else
      {:noreply, socket}
    end
  end

  def handle_async(:search, _result, socket),
    do: {:noreply, assign(socket, results: [], gs1_error?: true, state: :error)}

  @doc false
  def search(_organization_id, api_token, :gs1, _exclude_gln, query) do
    case GlnLookup.search_destination(api_token, query, @limit) do
      {:ok, results} ->
        {Enum.map(results, &Map.merge(&1, %{source: :gs1, gs1_verified: true})), false}

      {:error, _reason} ->
        {[], true}
    end
  end

  def search(organization_id, api_token, scope, exclude_gln, query) do
    sites =
      organization_id
      |> GlnLookup.search_origin(query, @limit)
      |> Enum.map(
        &%{
          gln: &1.gln,
          company: &1.name,
          address: &1.address,
          po_box: nil,
          site_id: &1.id,
          source: :site,
          gs1_verified: true
        }
      )

    if scope == :sites do
      {reject(sites, exclude_gln), false}
    else
      {gs1, gs1_error?} =
        case GlnLookup.search_destination(api_token, query, @limit) do
          {:ok, results} ->
            {Enum.map(results, &Map.merge(&1, %{source: :gs1, gs1_verified: true})), false}

          {:error, _reason} ->
            {[], true}
        end

      results =
        (sites ++ gs1)
        |> Enum.uniq_by(& &1.gln)
        |> reject(exclude_gln)

      {results, gs1_error?}
    end
  end

  @doc "Resolves a GLN from own sites first, then the GS1 directory."
  def resolve_party(organization_id, api_token, gln) when is_binary(gln) do
    case GlnLookup.resolve_origin(organization_id, gln) do
      {:ok, party} ->
        {:ok, Map.merge(party, %{source: :site, gs1_verified: true})}

      {:error, :not_found} ->
        resolve_party_from_gs1(api_token, gln)
    end
  end

  def resolve_party(_organization_id, _api_token, _gln), do: {:error, :not_found}

  defp resolve_party_from_gs1(api_token, gln) do
    case GlnLookup.resolve_destination(api_token, gln) do
      {:ok, party} -> {:ok, Map.merge(party, %{source: :gs1, gs1_verified: true})}
      error -> error
    end
  end

  defp reject(results, nil), do: results
  defp reject(results, gln), do: Enum.reject(results, &(&1.gln == gln))

  defp selected_changed?(selected, current),
    do: selected_key(selected) != selected_key(current)

  defp selected_key(%{gln: gln, company: company, address: address}),
    do: {gln, company, address}

  defp selected_key(_party), do: nil

  defp notify(%{assigns: %{notify: {module, id}}} = socket, party),
    do: send_update(module, id: id, gln_selected: {socket.assigns.id, party})

  defp notify(socket, party), do: send(self(), {:gln_selected, socket.assigns.id, party})

  defp label_for(nil), do: ""
  defp label_for(party), do: party.company || party.gln

  defp source_label(:site), do: "Your site"
  defp source_label(_source), do: "GS1 directory"

  defp status_text(:verified, %{source: :site}), do: "Your site"
  defp status_text(:verified, _p), do: "Verified"
  defp status_text(:error, _p), do: "GS1 unavailable"

  defp hint_text(:verified, _party, hint, _scope) when is_binary(hint), do: hint
  defp hint_text(:verified, %{source: :site}, nil, _scope), do: "One of your own sites."
  defp hint_text(:verified, _party, nil, _scope), do: "GS1 confirmed this GLN."

  defp hint_text(:error, _party, _hint, :gs1),
    do: "The GS1 directory is unavailable. Try again in a moment."

  defp hint_text(:error, _party, _hint, _scope),
    do: "The GS1 directory is unavailable. Your sites still show. Try again in a moment."

  defp hint_text(_state, _party, nil, _scope),
    do: "Your sites are searched first, then the GS1 directory."

  defp hint_text(_state, _party, hint, _scope), do: hint

  def render(assigns) do
    ~H"""
    <div id={@id} class="td-gln-field" data-state={@state}>
      <label for={"#{@id}-input"} class="td-gln-lb">
        {@label}<span :if={@required} aria-hidden="true" class="td-req">*</span><ThamaniDawaWeb.TDComponents.td_optional_tag :if={
          @optional
        } />
      </label>
      <input
        type="hidden"
        name={@name}
        value={@selected_party && @selected_party.gln}
      />
      <%= if @readonly_selected and @selected_party do %>
        <div id={"#{@id}-selected"} class="td-picked">
          <div class="td-picked-body">
            <span class="td-picked-title">{GlnLookup.party_label(@selected_party)}</span>
            <span :if={@selected_party.address} class="td-picked-sub">
              {@selected_party.address}
            </span>
            <span class="td-picked-sub">
              GLN <span class="font-mono">{@selected_party.gln}</span>
            </span>
          </div>
          <.td_button
            id={"#{@id}-change"}
            type="button"
            label="Change"
            phx-click="clear"
            phx-target={@myself}
          />
        </div>
      <% else %>
        <div class="td-gln-box">
          <span class="td-gln-ic"><.td_icon name="magnifying-glass" /></span>
          <input
            id={"#{@id}-input"}
            type="search"
            value={@query}
            phx-keyup="search"
            phx-debounce="300"
            phx-target={@myself}
            autocomplete="off"
            placeholder={@placeholder}
            class="td-gln-v"
            role="combobox"
            aria-expanded={to_string(@state == :results)}
            aria-controls={"#{@id}-results"}
          />
          <span
            :if={@state == :searching}
            id={"#{@id}-spinner"}
            class="td-gln-spinner"
            role="status"
            aria-label="Searching"
          ></span>
          <span :if={@state in [:verified, :error]} class="td-gln-pill">
            <i class="td-gln-dot"></i><span>{status_text(@state, @party)}</span>
          </span>
        </div>
        <div :if={@state == :results} id={"#{@id}-results"} class="td-gln-res" role="listbox">
          <button
            :for={party <- @results}
            id={"#{@id}-option-#{party.gln}"}
            type="button"
            role="option"
            class="td-gln-result"
            phx-click="select"
            phx-value-gln={party.gln}
            phx-target={@myself}
          >
            <span class="td-gln-result-g">
              <b>{GlnLookup.party_label(party)}</b>
              <span>{party.address || "No address on file"}</span>
            </span>
            <span class="td-gln-result-r">
              <span class="td-mono">{party.gln}</span>
              <span class="td-gln-src">{source_label(party.source)}</span>
            </span>
          </button>
          <p :if={@results == []} class="td-gln-none">
            Nothing matches “{@query}” in {if(@scope == :gs1, do: "GS1", else: "your sites or GS1")}.
          </p>
          <p :if={@gs1_error? and @results != []} class="td-gln-none">
            GS1 is unavailable, so only your sites are shown.
          </p>
        </div>
        <div :if={@state in [:verified, :error] and @party} class="td-gln-party">
          <span>{GlnLookup.party_label(@party)}{@party.address && " · #{@party.address}"}</span>
          <span class="td-mono">{@party.gln}</span>
        </div>
      <% end %>
      <span
        :if={hint_text(@state, @party, @hint, @scope) != ""}
        id={"#{@id}-hint"}
        class="td-gln-hint"
      >
        {hint_text(@state, @party, @hint, @scope)}
      </span>
    </div>
    """
  end
end
