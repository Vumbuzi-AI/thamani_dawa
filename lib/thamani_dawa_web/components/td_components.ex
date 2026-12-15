defmodule ThamaniDawaWeb.TDComponents do
  @moduledoc """
  Thamani Dawa kit. Prop names match Doop: variant, tone, label, crumb, tools, side, content.
  Screens compose these. They do not grow a skin on CoreComponents.
  """
  use Phoenix.Component

  import ThamaniDawa.NumberFormat, only: [display: 1, number: 1]

  alias Phoenix.LiveView.JS

  attr :name, :string, required: true
  attr :weight, :string, default: "regular"
  attr :class, :any, default: "size-4"

  # Doop icons the bundled Phosphor release predates.
  @extra_icons %{
    "tray-arrow-down" =>
      "M208 32H48a16 16 0 0 0-16 16v160a16 16 0 0 0 16 16h160a16 16 0 0 0 16-16V48a16 16 0 0 0-16-16m0 16v104h-28.7a15.86 15.86 0 0 0-11.3 4.69L148.69 176h-41.38L88 156.69A15.86 15.86 0 0 0 76.69 152H48V48Zm0 160H48v-40h28.69L96 187.31a15.86 15.86 0 0 0 11.31 4.69h41.38a15.86 15.86 0 0 0 11.31-4.69L179.31 168H208zM90.34 125.66a8 8 0 0 1 11.32-11.32L120 132.69V72a8 8 0 0 1 16 0v60.69l18.34-18.35a8 8 0 0 1 11.32 11.32l-32 32a8 8 0 0 1-11.32 0Z"
  }

  def td_icon(%{name: name} = assigns) when is_map_key(@extra_icons, name) do
    assigns = assign(assigns, :d, Map.fetch!(@extra_icons, name))

    ~H"""
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" class={@class} aria-hidden="true">
      <path fill="currentColor" d={@d} />
    </svg>
    """
  end

  def td_icon(assigns) do
    assigns = update(assigns, :name, &known_icon/1)

    ~H"""
    <Phosphor.icon name={@name} weight={@weight} class={@class} />
    """
  end

  # The bundled Phosphor set has no squares-plus. Stack is the aggregation mark.
  defp known_icon("squares-plus"), do: "stack"
  defp known_icon(name), do: name

  attr :variant, :string,
    values: ~w(primary secondary danger danger-confirm),
    default: "secondary"

  attr :size, :string, values: ~w(md lg), default: "md"
  attr :label, :string, default: nil
  attr :glyph, :string, default: nil, doc: "Phosphor icon name shown before the label"
  attr :tip, :string, default: nil, doc: "TD Tooltip copy on hover and focus"
  attr :tip_align, :string, values: ~w(center start end), default: "center"
  attr :tip_side, :string, values: ~w(auto top right bottom left), default: "auto"

  attr :rest, :global,
    include:
      ~w(href navigate patch method download name value disabled type id form title onclick target rel phx-click phx-value-id phx-value-index phx-value-product_id phx-value-amount phx-value-tier phx-value-from phx-value-to phx-value-mode phx-value-step phx-value-status phx-disable-with phx-submit phx-target phx-hook aria-pressed aria-haspopup aria-expanded aria-controls data-print-target data-print-container data-label-size data-print-mode data-download-container data-role data-sscc data-gs1-text data-quantity data-gtin data-batch data-production data-expiry data-material-description data-order-number data-from-company data-from-address data-to-company data-to-address data-to-po-box)

  slot :icon
  slot :inner_block

  def td_button(%{rest: rest} = assigns) do
    assigns = assign(assigns, :class, ["td-btn", "is-#{assigns.variant}", "is-#{assigns.size}"])

    inner =
      if rest[:href] || rest[:navigate] || rest[:patch] do
        ~H"""
        <.link class={@class} {@rest}>
          <.td_icon :if={@glyph} name={@glyph} /> {render_slot(@icon)}
          <span :if={@label}>{@label}</span> {render_slot(@inner_block)}
        </.link>
        """
      else
        ~H"""
        <button class={@class} {@rest}>
          <.td_icon :if={@glyph} name={@glyph} /> {render_slot(@icon)}
          <span :if={@label}>{@label}</span> {render_slot(@inner_block)}
        </button>
        """
      end

    if assigns.tip in [nil, ""] do
      inner
    else
      assigns = assign(assigns, :inner, inner)

      ~H"""
      <.td_tooltip label={@tip} align={@tip_align} side={@tip_side}>{@inner}</.td_tooltip>
      """
    end
  end

  @doc """
  Doop `TD Tooltip`. Prefers above the control, then flips to bottom, left, or
  right so the bubble stays inside the viewport. `side` forces one edge.
  `align` is the first try on the cross axis (`end` for a right-edge control).
  """
  attr :label, :string, required: true
  attr :align, :string, values: ~w(center start end), default: "center"
  attr :side, :string, values: ~w(auto top right bottom left), default: "auto"
  slot :inner_block, required: true

  def td_tooltip(assigns) do
    ~H"""
    <span class="td-tip" data-tooltip={@label} data-align={@align} data-side={@side}>
      <span class="td-tip-trigger">{render_slot(@inner_block)}</span>
    </span>
    """
  end

  attr :label, :string, required: true

  attr :rest, :global,
    include: ~w(id type disabled phx-click phx-value-product_id phx-value-to navigate patch href)

  slot :icon, required: true

  def td_icon_button(%{rest: rest} = assigns) do
    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class="td-icon-btn" aria-label={@label} {@rest}>
        {render_slot(@icon)}
      </.link>
      """
    else
      ~H"""
      <button type="button" class="td-icon-btn" aria-label={@label} {@rest}>
        {render_slot(@icon)}
      </button>
      """
    end
  end

  @doc """
  Doop `TD Pagination`. 48px wash table footer: range copy and prev/next
  IconButtons. Hidden when `total` is 0. Always shows both buttons; disables
  them at the ends. No numbered pills.

  Path mode (Scrivener lists): pass `page` and `path`. Event mode (stock,
  earnings, lab orders): pass `from`/`to`/`total`/`current`/`pages` and
  `event="page"` — the live view receives `phx-value-to`.
  """
  attr :id, :string, default: nil
  attr :from, :integer, default: nil
  attr :to, :integer, default: nil
  attr :total, :integer, default: nil
  attr :noun, :string, default: "results"
  attr :current, :integer, default: 1
  attr :pages, :integer, default: 1
  attr :page, :any, default: nil
  attr :path, :string, default: nil
  attr :patch, :boolean, default: false
  attr :query_param, :string, default: "page"
  attr :event, :string, default: nil
  attr :sizes, :list, default: [], doc: "Optional row-count choices, e.g. [10, 20, 30, 40, 50]"
  attr :size, :integer, default: nil, doc: "Selected page size. Defaults to the page's page_size."
  attr :size_event, :string, default: nil, doc: "phx-change event. Payload is %{\"per\" => size}."

  def td_pagination(assigns) do
    assigns = normalize_td_pagination(assigns)
    current = assigns.current
    pages = assigns.pages
    path = assigns.path
    param = assigns.query_param
    event? = assigns.event not in [nil, ""]
    pager_id = assigns.id || "td-pagination"

    assigns =
      assigns
      |> assign(:sizes, assigns.sizes || [])
      |> assign(:size, assigns.size || 10)
      |> assign(:size_id, "#{pager_id}-page-size")
      |> assign(:size_form_id, "#{pager_id}-page-size-form")
      |> assign(
        :prev_url,
        unless(event? || current <= 1, do: td_page_url(path, current - 1, param))
      )
      |> assign(
        :next_url,
        unless(event? || current >= pages, do: td_page_url(path, current + 1, param))
      )

    ~H"""
    <div :if={@total > 0} id={@id} class="td-tfoot">
      <span>
        <b>{number(@from)} to {number(@to)}</b> of {number(@total)} {@noun}
      </span>

      <div class="td-tfoot-end">
        <form
          :if={@sizes != [] and @size_event not in [nil, ""]}
          id={@size_form_id}
          class="td-tfoot-size"
          phx-change={@size_event}
        >
          <label for={@size_id}>Rows</label>
          <select id={@size_id} name="per" aria-label="Rows per page">
            <option :for={size <- @sizes} value={size} selected={size == @size}>{size}</option>
          </select>
        </form>

        <nav class="td-tfoot-pager" aria-label="Pagination">
          <.td_page_btn
            label="Previous page"
            icon="caret-left"
            disabled={@current <= 1}
            url={@prev_url}
            patch={@patch}
            event={@event}
            to={@current - 1}
          />
          <.td_page_btn
            label="Next page"
            icon="caret-right"
            disabled={@current >= @pages}
            url={@next_url}
            patch={@patch}
            event={@event}
            to={@current + 1}
          />
        </nav>
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :icon, :string, required: true
  attr :disabled, :boolean, default: false
  attr :url, :string, default: nil
  attr :patch, :boolean, default: false
  attr :event, :string, default: nil
  attr :to, :integer, default: nil

  defp td_page_btn(assigns) do
    cond do
      assigns.disabled ->
        ~H"""
        <button type="button" class="td-icon-btn" disabled aria-label={@label}>
          <.td_icon name={@icon} />
        </button>
        """

      assigns.event not in [nil, ""] ->
        ~H"""
        <.td_icon_button label={@label} phx-click={@event} phx-value-to={@to}>
          <:icon><.td_icon name={@icon} /></:icon>
        </.td_icon_button>
        """

      assigns.url && assigns.patch ->
        ~H"""
        <.td_icon_button label={@label} patch={@url}>
          <:icon><.td_icon name={@icon} /></:icon>
        </.td_icon_button>
        """

      assigns.url ->
        ~H"""
        <.td_icon_button label={@label} navigate={@url}>
          <:icon><.td_icon name={@icon} /></:icon>
        </.td_icon_button>
        """

      true ->
        ~H"""
        <button type="button" class="td-icon-btn" aria-label={@label}>
          <.td_icon name={@icon} />
        </button>
        """
    end
  end

  defp normalize_td_pagination(%{page: page} = assigns) when is_map(page) do
    current = pagination_current(page, assigns)
    size = Map.get(page, :page_size) || 10
    total = pagination_total(page, assigns)
    pages = pagination_pages(page, assigns)

    from =
      assigns.from || Map.get(page, :from) ||
        if(total == 0, do: 0, else: (current - 1) * size + 1)

    to = assigns.to || Map.get(page, :to) || min(current * size, total)

    assigns
    |> assign(:from, from)
    |> assign(:to, to)
    |> assign(:total, total)
    |> assign(:current, current)
    |> assign(:pages, max(pages, 1))
  end

  defp normalize_td_pagination(assigns) do
    total = assigns.total || 0
    current = assigns.current || 1

    assigns
    |> assign(:from, assigns.from || 0)
    |> assign(:to, assigns.to || 0)
    |> assign(:total, total)
    |> assign(:current, current)
    |> assign(:pages, max(assigns.pages || 1, 1))
  end

  defp pagination_current(page, assigns),
    do: Map.get(page, :page_number) || Map.get(page, :page) || assigns.current || 1

  defp pagination_total(page, assigns),
    do: Map.get(page, :total_entries) || Map.get(page, :total) || assigns.total || 0

  defp pagination_pages(page, assigns),
    do: Map.get(page, :total_pages) || Map.get(page, :pages) || assigns.pages || 1

  defp td_page_url(nil, _page, _param), do: nil

  defp td_page_url(path, page, query_param) do
    separator = if String.contains?(path, "?"), do: "&", else: "?"
    "#{path}#{separator}#{query_param}=#{page}"
  end

  attr :tone, :string,
    values: ~w(success warning expiry danger info neutral),
    default: "neutral"

  attr :label, :string, required: true

  def td_badge(assigns) do
    ~H"""
    <span class={["td-badge", "is-#{@tone}"]}>{@label}</span>
    """
  end

  attr :value, :any, required: true

  def td_count(assigns) do
    ~H"""
    <span class="td-count">{display(@value)}</span>
    """
  end

  def td_optional_tag(assigns) do
    ~H"""
    <span class="td-optional-tag">Optional</span>
    """
  end

  attr :label, :string, default: nil
  attr :name, :string, default: nil
  attr :id, :string, default: nil
  attr :value, :any, default: nil
  attr :hint, :string, default: nil
  attr :state, :string, values: ~w(default error), default: "default"
  attr :type, :string, default: "text"
  attr :field, Phoenix.HTML.FormField, default: nil
  attr :errors, :list, default: []
  attr :optional, :boolean, default: false

  attr :rest, :global,
    include:
      ~w(autocomplete required placeholder disabled autocapitalize phx-debounce min max step inputmode readonly maxlength)

  def td_input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors =
      if Phoenix.Component.used_input?(field),
        do: Enum.map(field.errors, &error_text/1) ++ assigns.errors,
        else: assigns.errors

    assigns
    |> assign(:field, nil)
    |> assign(:id, assigns.id || field.id)
    |> assign(:name, assigns.name || field.name)
    |> assign(:value, Phoenix.HTML.Form.normalize_value(assigns.type, field.value))
    |> assign(:errors, errors)
    |> assign(:state, if(errors == [], do: assigns.state, else: "error"))
    |> td_input()
  end

  # Dates always use the TD date picker, never the browser's native calendar.
  def td_input(%{type: "date"} = assigns) do
    rest = assigns.rest

    assigns =
      assigns
      |> assign(:dp_required, !!rest[:required])
      |> assign(:dp_disabled, !!rest[:disabled])
      |> assign(:dp_max, rest[:max] && to_string(rest[:max]))
      |> assign(:dp_min, rest[:min] && to_string(rest[:min]))
      |> assign(:dp_placeholder, rest[:placeholder] || "Choose a date")

    ~H"""
    <div class="td-field">
      <span :if={@optional} class="td-field-label"><.td_optional_tag /></span>
      <ThamaniDawaWeb.CoreComponents.date_picker
        id={@id}
        name={@name}
        label={@label}
        value={@value}
        errors={@errors}
        required={@dp_required}
        disabled={@dp_disabled}
        max={@dp_max}
        min={@dp_min}
        placeholder={@dp_placeholder}
      /> <span :if={@hint} class="td-field-hint">{@hint}</span>
    </div>
    """
  end

  def td_input(%{type: "password"} = assigns) do
    ~H"""
    <div class="td-field">
      <label :if={@label} class="td-field-label" for={@id}>
        {@label}<.td_optional_tag :if={@optional} />
      </label>

      <div class="td-password-control">
        <input
          id={@id}
          name={@name}
          type="password"
          value={@value}
          class={["td-field-control", @state == "error" && "is-error"]}
          {@rest}
        />
        <button
          type="button"
          class="td-password-toggle"
          data-password-toggle
          aria-label={"Show #{@label || "password"}"}
          aria-pressed="false"
        >
          <span class="td-password-icon is-show">
            <.td_icon name="eye" />
          </span>
          <span class="td-password-icon is-hide">
            <.td_icon name="eye-slash" />
          </span>
        </button>
      </div>
      <span :if={@hint} class="td-field-hint">{@hint}</span>
      <span :for={error <- @errors} class="td-field-error">{error}</span>
    </div>
    """
  end

  def td_input(assigns) do
    ~H"""
    <label class="td-field" for={@id}>
      <span :if={@label} class="td-field-label">
        {@label}<.td_optional_tag :if={@optional} />
      </span>

      <input
        id={@id}
        name={@name}
        type={@type}
        value={@value}
        class={["td-field-control", @state == "error" && "is-error"]}
        {@rest}
      /> <span :if={@hint} class="td-field-hint">{@hint}</span>
      <span :for={error <- @errors} class="td-field-error">{error}</span>
    </label>
    """
  end

  attr :label, :string, default: nil
  attr :name, :string, default: nil
  attr :id, :string, default: nil
  attr :value, :any, default: nil
  attr :prompt, :string, default: nil
  attr :options, :list, default: []
  attr :hint, :string, default: nil
  attr :state, :string, values: ~w(default error), default: "default"
  attr :field, Phoenix.HTML.FormField, default: nil
  attr :errors, :list, default: []
  attr :optional, :boolean, default: false
  attr :rest, :global, include: ~w(required disabled)

  def td_select(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors =
      if Phoenix.Component.used_input?(field), do: Enum.map(field.errors, &error_text/1), else: []

    assigns
    |> assign(:field, nil)
    |> assign(:id, assigns.id || field.id)
    |> assign(:name, assigns.name || field.name)
    |> assign(:value, field.value)
    |> assign(:errors, errors)
    |> assign(:state, if(errors == [], do: assigns.state, else: "error"))
    |> td_select()
  end

  def td_select(assigns) do
    opts = Enum.map(assigns.options || [], &select_option/1)

    current = to_string(assigns.value || "")

    display =
      case Enum.find(opts, fn
             [_label, val | _] -> val == current
             _ -> false
           end) do
        [label | _] -> label
        _ -> assigns.prompt || "Select…"
      end

    assigns =
      assigns
      |> assign(:opts, opts)
      |> assign(:opts_json, Jason.encode!(opts))
      |> assign(:display, display)
      |> assign(:placeholder?, current == "")

    ~H"""
    <div class="td-field">
      <label :if={@label} class="td-field-label" id={"#{@id}-label"} for={"#{@id}-trigger"}>
        {@label}<.td_optional_tag :if={@optional} />
      </label>

      <div
        id={@id}
        class="td-select"
        phx-hook="TdSelect"
        data-options={@opts_json}
        data-prompt={@prompt || ""}
        data-state={if(@placeholder?, do: "placeholder", else: "default")}
      >
        <select
          id={"#{@id}-input"}
          name={@name}
          data-cs-input
          class="hidden"
          {@rest}
        >
          <option :if={@prompt} value="">{@prompt}</option>

          <option
            :for={[label, val | _] <- @opts}
            value={val}
            selected={val == to_string(@value || "")}
          >
            {label}
          </option>
        </select>

        <button
          type="button"
          id={"#{@id}-trigger"}
          class={["td-select-trigger", @state == "error" && "is-error"]}
          data-cs-trigger
          aria-haspopup="listbox"
          aria-expanded="false"
          aria-labelledby={"#{@id}-label #{@id}-trigger"}
          disabled={@rest[:disabled]}
        >
          <span data-cs-display class="truncate">{@display}</span>
          <span data-cs-chevron class="td-select-caret">
            <.td_icon name="caret-down" />
          </span>
        </button>

        <div data-cs-dropdown role="listbox" class="td-select-pop hidden">
          <div class="td-select-pop-search">
            <input data-cs-search type="text" placeholder="Search…" autocomplete="off" />
          </div>

          <div data-cs-list class="td-select-pop-list"></div>
        </div>
      </div>
      <span :if={@hint} class="td-field-hint">{@hint}</span>
      <span :for={error <- @errors} class="td-field-error">{error}</span>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :results, :list, required: true
  attr :status, :atom, default: :idle
  attr :query, :string, default: ""
  attr :select_event, :string, required: true
  attr :close_event, :string, default: nil
  attr :target, :any, default: nil
  attr :option_prefix, :string, required: true

  def td_gln_results(assigns) do
    assigns =
      assign(
        assigns,
        :open?,
        assigns.results != [] or
          (assigns.status in [:searching, :complete, :unavailable] and
             String.length(assigns.query) >= 2)
      )

    ~H"""
    <div
      :if={@open?}
      id={@id}
      role="listbox"
      class="td-select-pop td-combo-pop"
      phx-click-away={@close_event && JS.push(@close_event, target: @target)}
    >
      <p :if={@status == :searching and @results == []} class="td-combo-note">
        Searching the GS1 directory…
      </p>

      <p :if={@status == :complete and @results == []} class="td-combo-note">
        No GS1 GLNs match this search.
      </p>

      <p :if={@status == :unavailable} class="td-combo-note is-error">
        The GS1 GLN directory is unavailable. Try again in a moment.
      </p>

      <div :if={@results != []} class="td-combo-list">
        <button
          :for={party <- @results}
          id={"#{@option_prefix}-#{party.gln}"}
          type="button"
          role="option"
          phx-click={@select_event}
          phx-value-gln={party.gln}
          phx-target={@target}
          class="td-combo-opt"
        >
          <span class="td-combo-top">
            <span class="td-combo-co">{party.company}</span>
            <span class="td-combo-gln">{party.gln}</span>
          </span>
          <span :if={party.address not in [nil, ""]} class="td-combo-addr">{party.address}</span>
        </button>
      </div>
    </div>
    """
  end

  attr :label, :string, default: nil
  attr :name, :string, default: nil
  attr :id, :string, default: nil
  attr :value, :string, default: nil
  attr :field, Phoenix.HTML.FormField, default: nil
  attr :optional, :boolean, default: false
  attr :rest, :global, include: ~w(required placeholder rows disabled)

  def td_textarea(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    assigns
    |> assign(:field, nil)
    |> assign(:id, assigns.id || field.id)
    |> assign(:name, assigns.name || field.name)
    |> assign(:value, field.value || "")
    |> td_textarea()
  end

  def td_textarea(assigns) do
    ~H"""
    <label class="td-field" for={@id}>
      <span :if={@label} class="td-field-label">
        {@label}<.td_optional_tag :if={@optional} />
      </span>
      <textarea id={@id} name={@name} class="td-field-control td-textarea" {@rest}>{@value}</textarea>
    </label>
    """
  end

  attr :on, :boolean, default: false
  attr :label, :string, required: true
  attr :name, :string, default: nil
  attr :id, :string, default: nil
  attr :field, Phoenix.HTML.FormField, default: nil

  def td_checkbox(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    assigns
    |> assign(:field, nil)
    |> assign(:id, assigns.id || field.id)
    |> assign(:name, assigns.name || field.name)
    |> assign(:on, Phoenix.HTML.Form.normalize_value("checkbox", field.value))
    |> td_checkbox()
  end

  def td_checkbox(assigns) do
    ~H"""
    <label class="td-check" for={@id}>
      <input :if={@name} type="hidden" name={@name} value="false" />
      <input id={@id} type="checkbox" name={@name} value="true" checked={@on} /> <span>{@label}</span>
    </label>
    """
  end

  attr :on, :boolean, default: false
  attr :label, :string, default: nil
  attr :rest, :global, include: ~w(id type phx-click phx-target)

  def td_switch(assigns) do
    ~H"""
    <button
      type="button"
      role="switch"
      aria-checked={to_string(@on)}
      aria-label={@label}
      class={["td-switch-ui", @on && "is-on"]}
      {@rest}
    >
      <span></span>
    </button>
    """
  end

  attr :active, :boolean, default: false
  attr :label, :string, required: true
  attr :count, :integer, default: 0
  attr :label_id, :string, default: nil
  attr :icon, :string, required: true
  attr :rest, :global, include: ~w(href navigate patch id data-tour-target data-tooltip)

  def td_nav_item(assigns) do
    ~H"""
    <.link
      class={["td-nav-item", @active && "is-active"]}
      aria-current={@active && "page"}
      aria-label={@label}
      {@rest}
    >
      <.td_icon
        name={ThamaniDawaWeb.CoreComponents.phosphor_name(@icon)}
        weight={if(@active, do: "fill", else: "regular")}
      /> <span id={@label_id} class="nav-label">{@label}</span>
      <.td_count :if={(@count || 0) > 0} value={@count} />
    </.link>
    """
  end

  attr :tone, :string, values: ~w(default danger), default: "default"
  attr :label, :string, required: true
  attr :icon, :string, default: nil
  attr :rest, :global, include: ~w(id type href navigate patch method phx-click phx-value-id)

  def td_menu_item(%{rest: rest} = assigns) do
    class = ["td-menu-item", assigns.tone == "danger" && "is-danger"]
    assigns = assign(assigns, :class, class)

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@class} {@rest}>
        <.td_icon :if={@icon} name={@icon} /> <span>{@label}</span>
      </.link>
      """
    else
      ~H"""
      <button type="button" class={@class} {@rest}>
        <.td_icon :if={@icon} name={@icon} /> <span>{@label}</span>
      </button>
      """
    end
  end

  attr :seed, :string, default: "td"
  attr :size, :integer, default: 28

  def td_orb(assigns) do
    assigns = assign(assigns, :orb, :erlang.phash2(assigns.seed, 6) + 1)

    ~H"""
    <span
      class="td-orb"
      data-seed={@seed}
      data-orb={@orb}
      style={"width: #{@size}px; height: #{@size}px;"}
      aria-hidden="true"
    />
    """
  end

  attr :label, :string, required: true
  attr :value, :any, default: nil
  attr :mono, :boolean, default: false

  def td_key_value(assigns) do
    ~H"""
    <div class="td-kv">
      <span class="td-kv-label">{@label}</span>
      <span class={["td-kv-value", @mono && "is-mono"]}>{display(@value)}</span>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :actions

  def td_card_header(assigns) do
    ~H"""
    <header class="td-card-header">
      <div class="td-card-header-row">
        <h2>{@title}</h2>

        <div :if={@actions != []} class="td-header-actions">{render_slot(@actions)}</div>
      </div>

      <p :if={@subtitle}>{@subtitle}</p>
    </header>
    """
  end

  attr :id, :string, default: nil
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :back, :any, default: nil
  slot :status, doc: "badge or meta beside the title"
  slot :meta, doc: "rich line under the title, in place of subtitle"
  slot :actions

  def td_page_header(assigns) do
    ~H"""
    <header id={@id} class="td-page-header">
      <div class="td-page-title-wrap">
        <.link :if={is_binary(@back)} navigate={@back} aria-label="Go back" class="td-icon-btn">
          <.td_icon name="arrow-left" />
        </.link>

        <button
          :if={@back == true}
          type="button"
          aria-label="Go back"
          onclick="window.history.back()"
          class="td-icon-btn"
        >
          <.td_icon name="arrow-left" />
        </button>

        <div class="td-page-title">
          <div class="td-page-title-row">
            <h1>{@title}</h1>
            {render_slot(@status)}
          </div>

          <p :if={@subtitle && @meta == []}>{@subtitle}</p>
          <div :if={@meta != []} class="td-page-meta">{render_slot(@meta)}</div>
        </div>
      </div>

      <div :if={@actions != []} class="td-header-actions">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc """
  Doop filter-menu chip (Category `RBA4UYrkXr`, Status `TTXzDZPEWP`,
  Expiry `v0UH0bx6L9` and the other Filter menu · * frames): a labelled
  chip that opens a single-select popover. The empty value is shown as
  Any. Options are `{value, label}` pairs supplied by the page.
  """
  attr :id, :string, required: true
  attr :field, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  attr :options, :list, required: true
  attr :event, :string, default: "set_filter"
  attr :searchable, :boolean, default: false

  def td_filter_menu(assigns) do
    current =
      Enum.find_value(assigns.options, assigns.value, fn {v, label} ->
        if v == assigns.value, do: label
      end)

    assigns = assign(assigns, :current_label, current)

    ~H"""
    <div class="td-chip-wrap" phx-click-away={JS.hide(to: "##{@id}-menu-#{@field}")}>
      <button
        type="button"
        id={"#{@id}-chip-#{@field}"}
        class="td-chip"
        phx-click={JS.toggle(to: "##{@id}-menu-#{@field}")}
        aria-haspopup="menu"
        aria-expanded="false"
      >
        <span class="td-chip-label">{@label}</span>
        <span class="td-chip-value">{@current_label}</span> <.td_icon name="caret-down" />
      </button>

      <div
        id={"#{@id}-menu-#{@field}"}
        class="td-popover td-filter-menu hidden"
        role="menu"
        phx-hook={@searchable && "TdMenuSearch"}
      >
        <p class="td-popover-label">{@label}</p>

        <div :if={@searchable} class="td-menu-search">
          <.td_icon name="magnifying-glass" />
          <input
            type="text"
            data-menu-search
            placeholder={"Search #{String.downcase(@label)}s"}
            aria-label={"Search #{String.downcase(@label)}s"}
            autocomplete="off"
            phx-update="ignore"
            id={"#{@id}-search-#{@field}"}
          />
        </div>

        <button
          :for={{value, label} <- @options}
          type="button"
          id={"#{@id}-#{@field}-#{if value == "", do: "any", else: value}"}
          class={["td-menu-item", value == @value && "is-selected"]}
          phx-click={
            JS.push(@event, value: %{field: @field, value: value})
            |> JS.hide(to: "##{@id}-menu-#{@field}")
          }
          role="menuitemradio"
          aria-checked={to_string(value == @value)}
        >
          <span class="flex-1">{label}</span>
          <.td_icon :if={value == @value} name="check" class="size-3.5" />
        </button>

        <p :if={@searchable} data-menu-empty hidden class="td-note td-menu-empty">
          No matches
        </p>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :from_name, :string, default: nil
  attr :from_gln, :string, default: nil
  attr :from_fallback, :string, default: "Manufacturing site"
  attr :to_name, :string, default: nil
  attr :to_gln, :string, default: nil
  attr :to_fallback, :string, default: "Destination not selected"
  attr :from_address, :string, default: nil
  attr :to_address, :string, default: nil
  attr :compact, :boolean, default: true
  attr :class, :any, default: nil
  attr :rest, :global

  def td_route(assigns) do
    assigns =
      assigns
      |> assign(
        :from_label,
        route_party_name(assigns.from_name, assigns.from_gln, assigns.from_fallback)
      )
      |> assign(:to_label, route_party_name(assigns.to_name, assigns.to_gln, assigns.to_fallback))

    ~H"""
    <div id={@id} class={["td-receive-route", @compact && "is-compact", @class]} {@rest}>
      <div class="td-receive-party">
        <span class="td-receive-party-icon is-destination"><.td_icon name="factory" /></span>
        <div>
          <span>Ship from</span> <strong id={"#{@id}-from"} title={@from_label}>{@from_label}</strong>
          <small :if={route_present(@from_gln)} class="td-mono">GLN {@from_gln}</small>
          <small :if={route_present(@from_address)} id={"#{@id}-from-address"}>
            {@from_address}
          </small>
        </div>
      </div>
      <span class="td-receive-route-arrow" aria-hidden="true"><.td_icon name="arrow-right" /></span>
      <div class="td-receive-party">
        <span class="td-receive-party-icon"><.td_icon name="storefront" /></span>
        <div>
          <span>Ship to</span> <strong id={"#{@id}-to"} title={@to_label}>{@to_label}</strong>
          <small :if={route_present(@to_gln)} class="td-mono">GLN {@to_gln}</small>
          <small :if={route_present(@to_address)} id={"#{@id}-to-address"}>
            {@to_address}
          </small>
        </div>
      </div>
    </div>
    """
  end

  defp route_party_name(name, gln, fallback),
    do: route_present(name) || route_present(gln) || fallback

  defp route_present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp route_present(_value), do: nil

  attr :id, :string, default: nil
  attr :shown, :integer, required: true
  attr :total, :integer, required: true
  attr :noun, :string, required: true

  def td_toolbar_count(assigns) do
    ~H"""
    <span id={@id} class="td-toolbar-count"><b>{number(@shown)}</b> of {number(@total)} {@noun}</span>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, default: nil

  def td_filter_chip(assigns) do
    ~H"""
    <span class="td-chip">
      <span class="td-chip-label">{@label}</span>
      <span :if={@value} class="td-chip-value">{@value}</span>
    </span>
    """
  end

  attr :label, :string, required: true
  attr :active, :boolean, default: false

  attr :rest, :global,
    include:
      ~w(id type phx-click phx-value-mode phx-value-tab phx-value-source phx-value-category phx-value-value aria-pressed)

  def td_segment(assigns) do
    ~H"""
    <button type="button" class={["td-segment", @active && "is-active"]} {@rest}>{@label}</button>
    """
  end

  slot :inner_block, required: true

  def td_segmented(assigns) do
    ~H"""
    <div class="td-segmented" role="group">{render_slot(@inner_block)}</div>
    """
  end

  attr :active, :boolean, default: false
  attr :label, :string, required: true
  attr :count, :integer, default: 0

  attr :rest, :global,
    include:
      ~w(href navigate patch type phx-click phx-value-status phx-value-section phx-value-tab)

  def td_tab(assigns) do
    ~H"""
    <.link class={["td-tab", @active && "is-active"]} {@rest}>
      {@label} <.td_count :if={(@count || 0) > 0} value={@count} />
    </.link>
    """
  end

  attr :tone, :string, values: ~w(neutral success warning danger info), default: "neutral"
  attr :value, :any, required: true
  attr :caption, :string, required: true
  attr :icon, :string, default: nil
  attr :id, :string, default: nil

  def td_stat(assigns) do
    ~H"""
    <div id={@id} class={["td-stat", "is-#{@tone}"]}>
      <span class="td-stat-label">{@caption}</span>
      <span class="td-stat-value">{display(@value)}</span>
    </div>
    """
  end

  attr :id, :string, default: nil
  slot :inner_block, required: true

  def td_glance_strip(assigns) do
    ~H"""
    <div id={@id} class="td-glance">{render_slot(@inner_block)}</div>
    """
  end

  attr :tone, :string,
    values: ~w(success warning expiry danger info neutral),
    default: "neutral"

  attr :value, :string, required: true
  attr :caption, :string, required: true
  attr :rest, :global, include: ~w(id href navigate patch)
  slot :icon

  def td_glance_cell(assigns) do
    ~H"""
    <.link :if={@rest[:href] || @rest[:navigate] || @rest[:patch]} class="td-glance-cell" {@rest}>
      <span class={["td-glance-stat", "is-#{@tone}"]}>
        <span class="td-glance-tile">{render_slot(@icon)}</span>
        <span class="td-glance-copy">
          <span class="td-glance-value">{display(@value)}</span>
          <span class="td-glance-caption">{@caption}</span>
        </span>
      </span>
    </.link>

    <div
      :if={!(@rest[:href] || @rest[:navigate] || @rest[:patch])}
      id={@rest[:id]}
      class="td-glance-cell"
    >
      <span class={["td-glance-stat", "is-#{@tone}"]}>
        <span class="td-glance-tile">{render_slot(@icon)}</span>
        <span class="td-glance-copy">
          <span class="td-glance-value">{display(@value)}</span>
          <span class="td-glance-caption">{@caption}</span>
        </span>
      </span>
    </div>
    """
  end

  @doc """
  Doop dashboard recipe (frames 8OjVBGuJw2 / ssU7S65tZF, element y1dna0): a
  68px page header on the surface, then a 16px pad on the canvas holding one
  or more TD Stat strips and rows of cards. The last row grows to fill the
  viewport. Shared by the manufacturer, distributor, lab and pharmacy
  dashboards.

      <.td_dashboard id="x" title="…" subtitle="…">
        <:actions>secondary buttons</:actions>
        <:strip><.td_glance_cell … /> × 4</:strip>
        <.td_dash_row>
          <.td_dash_card title="…" subtitle="…">…</.td_dash_card>
          <.td_dash_card title="…" width={320}>…</.td_dash_card>
        </.td_dash_row>
      </.td_dashboard>
  """
  attr :id, :string, default: nil
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :actions
  slot :status, doc: "badge or meta beside the title"
  slot :notice, doc: "optional banner above the strips"

  slot :strip, doc: "one TD Stat strip; its children are td_glance_cell" do
    attr :id, :string
  end

  slot :inner_block

  def td_dashboard(assigns) do
    ~H"""
    <section id={@id} class="td-dashboard">
      <.td_page_header title={@title} subtitle={@subtitle}>
        <:status :if={@status != []}>{render_slot(@status)}</:status>

        <:actions :if={@actions != []}>{render_slot(@actions)}</:actions>
      </.td_page_header>

      <div class="td-dashboard-pad">
        {render_slot(@notice)}
        <div :for={strip <- @strip} id={strip[:id]} class="td-glance">{render_slot(strip)}</div>
        {render_slot(@inner_block)}
      </div>
    </section>
    """
  end

  attr :class, :any, default: nil
  slot :inner_block, required: true

  def td_dash_row(assigns) do
    ~H"""
    <div class={["td-dash-row", @class]}>{render_slot(@inner_block)}</div>
    """
  end

  attr :id, :string, default: nil
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :width, :integer, default: nil, doc: "fixed width in px; nil fills the row"
  slot :actions
  slot :inner_block

  def td_dash_card(assigns) do
    ~H"""
    <section
      id={@id}
      class={["td-dash-card", @width && "is-fixed"]}
      style={@width && "width: #{@width}px"}
    >
      <.td_card_header title={@title} subtitle={@subtitle}>
        <:actions :if={@actions != []}>{render_slot(@actions)}</:actions>
      </.td_card_header>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc """
  Daily or monthly bar plot: y-axis, one column per point, tooltip on hover.
  `bars` come from `chart_bars/2`.
  """
  attr :id, :string, default: nil
  attr :label, :string, default: nil
  attr :y_labels, :list, default: []
  attr :bars, :list, required: true

  def td_bars(assigns) do
    ~H"""
    <div :if={@bars != []} id={@id} class="td-plot" aria-label={@label} phx-hook="TdChartTip">
      <div :if={@y_labels != []} class="td-y" aria-hidden="true">
        <span :for={y <- @y_labels}>{y}</span>
      </div>

      <div class="td-grid" aria-hidden="true"><i></i><i></i><i></i></div>

      <div class="td-cols">
        <div
          :for={bar <- @bars}
          class={["td-col", bar.recent && "is-now", bar.zero? && "is-zero"]}
          tabindex="0"
          data-tip-title={bar.tip_title}
          data-tip-delta={bar.tip_delta}
          data-tip-align={bar.align}
          aria-label={bar.aria}
        >
          <span class="td-fill"><i style={"height: #{bar.height}"}></i></span>
          <span class="td-x">{if bar.show_label, do: bar.label}</span>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  `{date, amount}` points → bars for `td_bars`.

  `:tick_every` — label every Nth bar counting back from the latest.
  `:grain` — `:day`, `:week`, or `:month` for the comparison line.
  `:format` — `:money` (KSh) or `:count`.
  `:unit` — count noun, e.g. `"orders"`.
  `:label_fun` — x-axis tick.
  """
  def chart_bars(series, opts \\ []) when is_list(series) do
    amounts = Enum.map(series, &elem(&1, 1))
    max = amounts |> Enum.max(fn -> 0 end) |> nice_max()
    total = length(series)
    tick_every = Keyword.get(opts, :tick_every)
    grain = Keyword.get(opts, :grain, :day)
    format = Keyword.get(opts, :format, :money)
    unit = Keyword.get(opts, :unit, "")
    label_fun = Keyword.fetch!(opts, :label_fun)
    recent = Keyword.get(opts, :recent, 7)

    series
    |> Enum.with_index()
    |> Enum.map(fn {{date, amount}, index} ->
      prev = if index > 0, do: elem(Enum.at(series, index - 1), 1)
      last? = index == total - 1
      zero? = to_number(amount) <= 0
      {title, delta, aria} = bar_tip(date, amount, prev, grain, format, unit)

      show_label =
        case tick_every do
          1 -> true
          n when is_integer(n) and n > 0 -> rem(total - 1 - index, n) == 0
          _ -> last?
        end

      %{
        height: bar_height(amount, max),
        zero?: zero?,
        recent: index >= max(0, total - recent),
        label: label_fun.(date),
        show_label: show_label,
        tip_title: title,
        tip_delta: delta,
        align: if(index >= max(0, total - 4), do: "end", else: "center"),
        aria: aria
      }
    end)
  end

  def month_axis_label(date, first) do
    if date == first or date.month == 1 do
      ThamaniDawaWeb.TimeFormat.month_year(date)
    else
      ThamaniDawaWeb.TimeFormat.month_short(date)
    end
  end

  def chart_y_labels(series, format \\ :money) do
    max = series |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 0 end) |> nice_max()

    case format do
      :money ->
        [ThamaniDawaWeb.Money.compact(max), ThamaniDawaWeb.Money.compact(max / 2), "KSh 0"]

      :count ->
        [count_label(max, ""), count_label(max / 2, ""), "0"]
    end
  end

  defp nice_max(n) when n <= 0, do: 0

  defp nice_max(n) do
    n = to_number(n)
    mag = :math.pow(10, Float.floor(:math.log10(n)))
    Enum.find([1.0, 2.0, 2.5, 5.0, 10.0], fn u -> u * mag >= n end) * mag
  end

  defp bar_height(amount, max) do
    n = to_number(amount)

    cond do
      n <= 0 -> "2px"
      max <= 0 -> "2px"
      true -> "#{max(2, round(n / max * 100))}%"
    end
  end

  defp bar_tip(date, amount, prev, grain, format, unit) do
    period = tip_period(date, grain)
    value = format_tip_value(amount, format, unit)
    title = "#{period} · #{value}"
    delta = tip_delta(amount, prev, date, grain, format, unit)
    aria = if delta == "", do: "#{period}, #{value}", else: "#{period}, #{value}, #{delta}"
    {title, delta, aria}
  end

  defp tip_period(date, :month), do: ThamaniDawaWeb.TimeFormat.month_year(date)

  defp tip_period(date, :week),
    do: "W/c " <> ThamaniDawaWeb.TimeFormat.month_day(Date.beginning_of_week(date))

  defp tip_period(date, _grain), do: ThamaniDawaWeb.TimeFormat.weekday_day(date)

  defp format_tip_value(amount, :money, _unit), do: ThamaniDawaWeb.Money.ksh(amount)
  defp format_tip_value(amount, :count, unit), do: count_label(amount, unit)

  defp tip_delta(_amount, nil, _date, grain, _format, _unit), do: no_earlier(grain)

  defp tip_delta(amount, prev, date, grain, format, unit) do
    prev_n = to_number(prev)
    delta = to_number(amount) - prev_n
    prior = prior_period(date, grain)
    prior_value = format_tip_value(prev, format, unit)

    cond do
      prev_n == 0 -> no_before(format, grain)
      delta == 0 -> "Same as #{prior} (#{prior_value})"
      true -> "#{pct_glyph(delta)} #{pct_label(delta, prev_n)} vs #{prior} (#{prior_value})"
    end
  end

  defp no_earlier(:month), do: "No earlier month to compare"
  defp no_earlier(:week), do: "No earlier week to compare"
  defp no_earlier(_), do: "No earlier day to compare"

  defp no_before(:count, :month), do: "No orders the month before"
  defp no_before(:count, :week), do: "No orders the week before"
  defp no_before(:count, _), do: "No orders the day before"
  defp no_before(_, :month), do: "No revenue the month before"
  defp no_before(_, :week), do: "No revenue the week before"
  defp no_before(_, _), do: "No revenue the day before"

  defp pct_glyph(delta) when delta > 0, do: "▲"
  defp pct_glyph(_delta), do: "▼"

  defp pct_label(delta, prev) do
    pct = Float.round(abs(delta) / prev * 100, 1)
    label = String.replace_suffix(:erlang.float_to_binary(pct, decimals: 1), ".0", "")
    "#{label}%"
  end

  defp prior_period(date, :month),
    do:
      date |> Date.beginning_of_month() |> Date.add(-1) |> ThamaniDawaWeb.TimeFormat.month_year()

  defp prior_period(date, :week),
    do:
      date
      |> Date.beginning_of_week()
      |> Date.add(-7)
      |> then(&("W/c " <> ThamaniDawaWeb.TimeFormat.month_day(&1)))

  defp prior_period(date, _grain),
    do: date |> Date.add(-1) |> ThamaniDawaWeb.TimeFormat.weekday_day()

  defp count_label(n, ""), do: n |> to_number() |> round() |> number()
  defp count_label(n, unit), do: "#{count_label(n, "")} #{unit}"

  defp to_number(%Decimal{} = d), do: Decimal.to_float(d)
  defp to_number(n) when is_number(n), do: n * 1.0
  defp to_number(_), do: 0.0

  attr :count, :integer, required: true
  attr :max, :integer, required: true
  attr :tone, :string, values: ~w(neutral info success warning danger expiry), default: "neutral"

  def td_ticks(assigns) do
    assigns = assign(assigns, :filled, ticks_filled(assigns.count, assigns.max))

    ~H"""
    <span class="td-ticks" aria-hidden="true">
      <i :for={index <- 0..11} class={[index < @filled && "is-on", "is-#{@tone}"]}></i>
    </span>
    """
  end

  @doc false
  def ticks_filled(count, max)
      when is_integer(count) and is_integer(max) and count > 0 and max > 0 and count < max,
      do: count |> Kernel./(max) |> Kernel.*(12) |> Float.ceil() |> trunc() |> min(11)

  def ticks_filled(count, max)
      when is_integer(count) and is_integer(max) and count > 0 and max > 0,
      do: 12

  def ticks_filled(_count, _max), do: 0

  attr :id, :string, default: nil
  attr :label, :string, required: true
  attr :caption, :string, default: nil
  attr :count, :integer, required: true
  attr :max, :integer, required: true
  attr :tone, :string, default: "neutral"
  attr :rest, :global, include: ~w(navigate patch href title)

  def td_tick_row(assigns) do
    assigns =
      assign(
        assigns,
        :link?,
        !!(assigns.rest[:navigate] || assigns.rest[:patch] || assigns.rest[:href])
      )

    ~H"""
    <.link :if={@link?} id={@id} class="td-status-row is-link" {@rest}>
      <span class="td-status-copy">
        <b>{@label}</b> <span :if={@caption}>{@caption}</span>
      </span>
      <.td_ticks count={@count} max={@max} tone={@tone} />
      <span class="td-status-n">{number(@count)}</span>
    </.link>

    <div :if={!@link?} id={@id} class="td-status-row">
      <span class="td-status-copy">
        <b>{@label}</b> <span :if={@caption}>{@caption}</span>
      </span>
      <.td_ticks count={@count} max={@max} tone={@tone} />
      <span class="td-status-n">{number(@count)}</span>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :current, :string, default: "week"
  attr :event, :string, default: "set_calendar_view"

  def td_view_menu(assigns) do
    views = [{"day", "Day"}, {"week", "Week"}, {"month", "Month"}]
    current_label = views |> Enum.into(%{}) |> Map.get(assigns.current, "Week")

    assigns =
      assigns
      |> assign(:views, views)
      |> assign(:current_label, current_label)

    ~H"""
    <div id={@id} class="td-view-menu">
      <button
        type="button"
        id={"#{@id}-trigger"}
        class="td-chip td-view-menu-trigger"
        aria-haspopup="menu"
        aria-expanded="false"
        phx-click={
          JS.toggle(to: "##{@id}-menu")
          |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "##{@id}-trigger")
        }
      >
        <.td_icon name="calendar-blank" class="size-3.5" /> <span>View</span>
        <span class="td-chip-value">{@current_label}</span>
        <.td_icon name="caret-down" class="size-3.5" />
      </button>

      <div
        id={"#{@id}-menu"}
        class="td-popover td-view-menu-pop"
        role="menu"
        hidden
        phx-click-away={JS.hide(to: "##{@id}-menu")}
      >
        <p class="td-popover-label">View</p>

        <button
          :for={{key, label} <- @views}
          type="button"
          role="menuitem"
          class={["td-menu-item", key == @current && "is-selected"]}
          phx-click={JS.hide(to: "##{@id}-menu") |> JS.push(@event, value: %{view: key})}
        >
          <span class="flex-1">{label}</span>
          <.td_icon :if={key == @current} name="check" class="size-3.5" />
        </button>
      </div>
    </div>
    """
  end

  attr :id, :string, default: nil
  attr :title, :string, required: true
  attr :hint, :string, default: nil
  attr :icon, :string, default: "tray"
  slot :action

  def td_empty(assigns) do
    ~H"""
    <div id={@id} class="td-empty">
      <span class="td-empty-tile" aria-hidden="true"><.td_icon name={@icon} /></span>
      <p class="td-empty-title">{@title}</p>

      <p :if={@hint} class="td-note">{@hint}</p>

      <div :if={@action != []} class="td-empty-action">{render_slot(@action)}</div>
    </div>
    """
  end

  def td_empty_state(assigns), do: td_empty(assigns)

  attr :selected, :boolean, default: false
  attr :title, :string, required: true
  attr :body, :string, default: nil

  attr :rest, :global,
    include:
      ~w(type disabled phx-click id phx-target phx-value-mode phx-value-index phx-value-type phx-value-payment_type)

  def td_option_card(assigns) do
    ~H"""
    <button type="button" class={["td-option", @selected && "is-selected"]} {@rest}>
      <span class="td-option-title">{@title}</span> <span :if={@body} class="td-note">{@body}</span>
    </button>
    """
  end

  attr :placeholder, :string, required: true
  attr :shortcut, :string, default: nil
  attr :name, :string, default: "search"
  attr :value, :string, default: ""
  attr :class, :any, default: nil
  attr :rest, :global, include: ~w(id autofocus autocomplete phx-change phx-debounce)

  def td_search(assigns) do
    ~H"""
    <label class={["td-search", @class]}>
      <.td_icon name="magnifying-glass" />
      <input type="search" name={@name} value={@value} placeholder={@placeholder} {@rest} />
      <kbd :if={@shortcut}>{@shortcut}</kbd>
    </label>
    """
  end

  @doc """
  TD Table Search (Doop guideline `td-table-search`, approved reference
  Distributor Orders `BtVvvYcI0u`): the table's own search field, first in the
  toolbar, directly before the dropdown filters and the date range.

  It filters the list in place through `phx-change`, keeps focus in the input
  while typing, and an empty query restores the list. Pages using it drop the
  title-bar search, because two visible search fields on one screen is the
  duplication this pattern exists to remove.
  """
  attr :id, :string, required: true
  attr :value, :string, default: ""
  attr :placeholder, :string, required: true
  attr :name, :string, default: "search"
  attr :event, :string, default: "search"
  attr :debounce, :string, default: "200"
  attr :label, :string, default: nil, doc: "Screen-reader label; defaults to the placeholder"
  attr :class, :any, default: nil

  attr :form_id, :string,
    default: nil,
    doc: "id for the wrapping form; defaults to `<id>-form`"

  attr :rest, :global, include: ~w(phx-target)

  def td_table_search(assigns) do
    assigns =
      assigns
      |> assign(:label, assigns.label || assigns.placeholder)
      |> assign(:form_id, assigns.form_id || "#{assigns.id}-form")
      |> assign(
        :input_id,
        if(assigns.form_id == assigns.id, do: "#{assigns.id}-input", else: assigns.id)
      )

    ~H"""
    <.form
      for={to_form(%{@name => @value})}
      id={@form_id}
      class={["td-table-search", @class]}
      phx-change={@event}
      phx-submit={@event}
      {@rest}
    >
      <label class="td-search" for={@input_id}>
        <.td_icon name="magnifying-glass" />
        <input
          id={@input_id}
          type="search"
          name={@name}
          value={@value}
          placeholder={@placeholder}
          aria-label={@label}
          autocomplete="off"
          phx-debounce={@debounce}
        />
      </label>
    </.form>
    """
  end

  attr :tone, :string, values: ~w(success danger info warning), default: "success"
  attr :text, :string, required: true

  @toast_check_path "M128 24a104 104 0 1 0 104 104A104.11 104.11 0 0 0 128 24m45.66 85.66l-56 56a8 8 0 0 1-11.32 0l-24-24a8 8 0 0 1 11.32-11.32L112 148.69l50.34-50.35a8 8 0 0 1 11.32 11.32"
  @toast_info_path "M128 24a104 104 0 1 0 104 104A104.11 104.11 0 0 0 128 24Zm-4 48a12 12 0 1 1-12 12A12 12 0 0 1 124 72Zm12 112a16 16 0 0 1-16-16V128a8 8 0 0 1 16 0v40a8 8 0 0 1 0 16Z"

  def td_toast(assigns) do
    ~H"""
    <p class={["td-toast", "is-#{@tone}"]} data-tone={@tone} role="status">
      <span class="td-toast-icon" aria-hidden="true">
        <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 256 256">
          <path fill="currentColor" d={toast_icon_path(@tone)} />
        </svg>
      </span>
      <span class="td-toast-text">{@text}</span>
    </p>
    """
  end

  defp toast_icon_path(tone) when tone in ~w(warning info), do: @toast_info_path
  defp toast_icon_path(_tone), do: @toast_check_path

  attr :state, :string, values: ~w(done current upcoming), default: "upcoming"
  attr :number, :integer, required: true
  attr :label, :string, required: true
  attr :event, :string, default: nil
  attr :value, :string, default: nil
  attr :target, :any, default: nil, doc: "LiveComponent that handles `event`"
  attr :disabled, :boolean, default: false
  attr :id, :string, default: nil

  def td_step(%{event: event} = assigns) when is_binary(event) and assigns.state != "current" do
    ~H"""
    <button
      type="button"
      id={@id}
      class={["td-step", "is-#{@state}", "is-link"]}
      phx-click={@event}
      phx-value-step={@value}
      phx-target={@target}
      disabled={@disabled}
    >
      <span class="td-step-n">{@number}</span> <span>{@label}</span>
    </button>
    """
  end

  def td_step(assigns) do
    ~H"""
    <span id={@id} class={["td-step", "is-#{@state}"]}>
      <span class="td-step-n">{@number}</span> <span>{@label}</span>
    </span>
    """
  end

  @doc """
  Hidden hook target that turns a `push_event(socket, "td:csv", %{filename:,
  content:})` into a browser download, so a LiveView can export the rows it
  already holds without a separate controller route.
  """
  attr :id, :string, required: true

  def td_csv_download(assigns) do
    ~H"""
    <span id={@id} phx-hook=".CsvDownload" hidden></span>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".CsvDownload">
      export default {
        mounted() {
          this.handleEvent("td:csv", ({filename, content}) => {
            const blob = new Blob([content], {type: "text/csv;charset=utf-8"})
            const url = URL.createObjectURL(blob)
            const link = document.createElement("a")
            link.href = url
            link.download = filename
            document.body.appendChild(link)
            link.click()
            link.remove()
            setTimeout(() => URL.revokeObjectURL(url), 1000)
          })
        }
      }
    </script>
    """
  end

  @doc """
  Doop "Export CSV" dialog (2E9yucAGjQ): an optional date range, a column
  choice and a note, then Cancel / Download CSV. Submits `submit` with
  `%{"columns" => value}` (and `"range"` when `ranges` is given).
  """
  attr :id, :string, required: true
  attr :submit, :string, default: "export_csv"
  attr :on_cancel, JS, required: true
  attr :columns, :list, default: [{"All visible columns", "visible"}]
  attr :from, :any, default: nil
  attr :to, :any, default: nil
  attr :count, :integer, default: nil
  attr :noun, :string, default: "rows"

  def td_export_modal(assigns) do
    ~H"""
    <.td_modal
      id={@id}
      show
      width={520}
      title="Export CSV"
      subtitle="Download the rows that match your current filters."
      on_cancel={@on_cancel}
    >
      <:body>
        <.form for={%{}} as={:export} id={"#{@id}-form"} phx-submit={@submit} class="td-modal-form">
          <div :if={@from && @to}>
            <p class="td-field-label">Date range</p>

            <ThamaniDawaWeb.CoreComponents.date_range_picker
              id={"#{@id}-dates"}
              from_name="from"
              from_value={@from}
              to_name="to"
              to_value={@to}
              max="today"
            />
          </div>

          <ThamaniDawaWeb.CoreComponents.input
            type="select"
            id={"#{@id}-columns"}
            name="columns"
            label="Columns"
            value={@columns |> List.first() |> elem(1)}
            options={@columns}
          />
          <p class="td-note">
            The file downloads as CSV and opens in Excel or Google Sheets.<span :if={@count}>{number(
              @count
            )} {@noun} match.</span>
          </p>
        </.form>
      </:body>

      <:footer>
        <.td_button type="button" variant="secondary" label="Cancel" phx-click={@on_cancel} />
        <.td_button
          id={"#{@id}-submit"}
          type="submit"
          variant="primary"
          label="Download CSV"
          glyph="download-simple"
          form={"#{@id}-form"}
        />
      </:footer>
    </.td_modal>
    """
  end

  @doc """
  Doop "Download ready" dialog (zkycQlzsjO): shown after a CSV has been
  sent to the browser. Filename, size, and a Done button.
  """
  attr :id, :string, required: true
  attr :filename, :string, required: true
  attr :bytes, :integer, required: true
  attr :on_cancel, JS, required: true

  def td_download_ready(assigns) do
    ~H"""
    <.td_modal
      id={@id}
      show
      width={480}
      title="Your file is ready"
      subtitle="It is saved to your downloads folder."
      on_cancel={@on_cancel}
    >
      <:body>
        <div class="td-download-ready">
          <.td_icon name="check-circle" class="td-download-ready-icon" />
          <div class="td-download-ready-copy">
            <b>{@filename}</b> <span class="td-muted">{format_download_bytes(@bytes)} · ready</span>
          </div>
        </div>
      </:body>

      <:footer>
        <.td_button type="button" variant="primary" label="Done" phx-click={@on_cancel} />
      </:footer>
    </.td_modal>
    """
  end

  defp format_download_bytes(bytes) when is_integer(bytes) and bytes < 1_000, do: "#{bytes} B"

  defp format_download_bytes(bytes) when is_integer(bytes) and bytes < 1_000_000 do
    kb = bytes / 1_000
    if kb < 10, do: "#{Float.round(kb, 1)} KB", else: "#{round(kb)} KB"
  end

  defp format_download_bytes(bytes) when is_integer(bytes) do
    "#{Float.round(bytes / 1_000_000, 1)} MB"
  end

  defp format_download_bytes(_), do: "—"

  @doc """
  Hidden hook that prints the current page (or a document URL in a hidden
  iframe) and starts a same-origin file download. Keep this mounted while
  the Print or Download-ready overlays can fire, so the events are not lost
  when those dialogs close.
  """
  attr :id, :string, required: true

  def td_browser_file(assigns) do
    ~H"""
    <span id={@id} phx-hook=".TdBrowserFile" hidden></span>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".TdBrowserFile">
      export default {
        mounted() {
          this.handleEvent("td:print", ({url}) => {
            if (url) {
              const frame = document.createElement("iframe")
              frame.setAttribute("hidden", "")
              frame.src = url
              frame.onload = () => {
                try {
                  frame.contentWindow.focus()
                  frame.contentWindow.print()
                } finally {
                  setTimeout(() => frame.remove(), 5000)
                }
              }
              document.body.appendChild(frame)
            } else {
              const doc = document.querySelector(".td-print-doc")
              if (!doc) return window.print()
              const frame = document.createElement("iframe")
              frame.setAttribute("hidden", "")
              document.body.appendChild(frame)
              const styles = [...document.querySelectorAll('link[rel="stylesheet"], style')]
                .map(node => node.outerHTML).join("")
              const target = frame.contentDocument
              target.open()
              target.write(`<!doctype html><html data-theme="light"><head><base href="${document.baseURI}">${styles}</head><body>${doc.outerHTML}</body></html>`)
              target.close()
              const run = () => {
                frame.contentWindow.addEventListener("afterprint", () => frame.remove())
                setTimeout(() => frame.remove(), 60000)
                frame.contentWindow.focus()
                frame.contentWindow.print()
              }
              const sheets = [...target.querySelectorAll('link[rel="stylesheet"]')]
              Promise.all(sheets.map(link => link.sheet ? null : new Promise(done => {
                link.onload = done
                link.onerror = done
              }))).then(run)
            }
          })
          this.handleEvent("td:file", ({url, filename}) => {
            if (!url) return
            const link = document.createElement("a")
            link.href = url
            if (filename) link.download = filename
            document.body.appendChild(link)
            link.click()
            link.remove()
          })
        }
      }
    </script>
    """
  end

  @doc """
  Doop "Print" dialog (d687xWcrBC): printer, copies, and paper, then
  Cancel / Print. There is no site-printer registry in the product, so the
  only printer option is this computer — Print opens the browser dialog
  (which is also where the user can change the copy count).
  """
  attr :id, :string, required: true
  attr :on_cancel, JS, required: true
  attr :submit, :string, default: "confirm_print"
  attr :printer, :string, default: "browser"
  attr :copies, :integer, default: 1
  attr :paper, :string, default: "a4"
  attr :printer_options, :list, default: [{"This computer", "browser"}]
  attr :paper_options, :list, default: [{"A4", "a4"}, {"80 mm receipt", "80mm"}]

  def td_print(assigns) do
    ~H"""
    <.td_modal
      id={@id}
      show
      width={480}
      title="Print"
      subtitle="Send this document to a printer at your site."
      on_cancel={@on_cancel}
    >
      <:body>
        <.form for={%{}} as={:print} id={"#{@id}-form"} phx-submit={@submit} class="td-modal-form">
          <.td_select
            id={"#{@id}-printer"}
            name="printer"
            label="Printer"
            value={@printer}
            options={@printer_options}
          />
          <div class="td-fgrid is-2">
            <.td_select
              id={"#{@id}-copies"}
              name="copies"
              label="Copies"
              value={@copies}
              options={Enum.map(1..5, &{to_string(&1), &1})}
            />
            <.td_select
              id={"#{@id}-paper"}
              name="paper"
              label="Paper"
              value={@paper}
              options={@paper_options}
            />
          </div>
        </.form>
      </:body>

      <:footer>
        <.td_button type="button" variant="secondary" label="Cancel" phx-click={@on_cancel} />
        <.td_button
          id={"#{@id}-submit"}
          type="submit"
          variant="primary"
          label="Print"
          glyph="printer"
          form={"#{@id}-form"}
        />
      </:footer>
    </.td_modal>
    """
  end

  attr :id, :string, required: true
  attr :show, :boolean, default: false
  attr :title, :string, default: nil
  attr :subtitle, :string, default: nil
  attr :width, :integer, default: nil
  attr :class, :any, default: nil
  attr :on_cancel, JS, default: %JS{}
  attr :dismissible, :boolean, default: true
  slot :body, required: true
  slot :footer

  def td_modal(assigns) do
    ~H"""
    <div
      id={@id}
      class="td-modal-root"
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
    >
      <div id={"#{@id}-bg"} class="td-modal-scrim" aria-hidden="true"></div>

      <div class="td-modal-stage" role="dialog" aria-modal="true" aria-labelledby={"#{@id}-title"}>
        <.focus_wrap
          id={"#{@id}-container"}
          class={["td-modal", @class]}
          style={@width && "width: min(#{@width}px, 100%)"}
          phx-window-keydown={@dismissible && JS.exec("data-cancel", to: "##{@id}")}
          phx-key={@dismissible && "escape"}
          phx-click-away={@dismissible && JS.exec("data-cancel", to: "##{@id}")}
        >
          <div class="td-modal-hd">
            <div class="td-modal-tt">
              <h2 :if={@title} id={"#{@id}-title"}>{@title}</h2>

              <p :if={@subtitle}>{@subtitle}</p>
            </div>

            <button
              :if={@dismissible}
              type="button"
              class="td-icon-btn"
              phx-click={@on_cancel}
              aria-label="Close"
            >
              <.td_icon name="x" />
            </button>
          </div>

          <div class="td-modal-bd">{render_slot(@body)}</div>

          <div :if={@footer != []} class="td-modal-ft">{render_slot(@footer)}</div>
        </.focus_wrap>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :on_close, :any, required: true
  slot :inner_block, required: true
  slot :footer

  def td_drawer(assigns) do
    ~H"""
    <div id={@id} class="td-drawer-root">
      <div class="td-drawer-scrim" aria-hidden="true" phx-click={@on_close}></div>

      <.focus_wrap
        id={"#{@id}-panel"}
        class="td-drawer"
        role="dialog"
        aria-modal="true"
        aria-labelledby={"#{@id}-title"}
        phx-window-keydown={@on_close}
        phx-key="escape"
      >
        <div class="td-drawer-hd">
          <div class="td-modal-tt">
            <h2 id={"#{@id}-title"}>{@title}</h2>

            <p :if={@subtitle}>{@subtitle}</p>
          </div>

          <button
            id={"#{@id}-close"}
            type="button"
            class="td-icon-btn"
            phx-click={@on_close}
            aria-label="Close"
          >
            <.td_icon name="x" />
          </button>
        </div>

        <div class="td-drawer-bd">{render_slot(@inner_block)}</div>

        <div :if={@footer != []} class="td-drawer-ft">{render_slot(@footer)}</div>
      </.focus_wrap>
    </div>
    """
  end

  attr :id, :string, default: "sidebar-shell"
  attr :crumb, :string, default: nil
  attr :crumb_parent, :string, default: nil
  attr :crumb_root, :string, default: nil
  attr :help_path, :string, default: nil
  attr :nav_label, :string, default: "Navigation"
  attr :base_path, :string, default: "/"

  attr :current_scope, :any,
    default: nil,
    doc: "gates the command palette rows by the user's role, like the sidebar links"

  attr :table_search, :boolean, default: false
  slot :search
  slot :tools
  slot :side
  slot :content

  def td_app_shell(assigns) do
    ~H"""
    <div id={@id} class="td-shl internal-app" phx-hook=".Sidebar">
      <button id="sidebar-backdrop" type="button" class="td-backdrop" aria-label="Close navigation" />
      <div class="td-br">
        <a id="sidebar-brand-link" href="/" aria-label="Thamani Dawa home">
          <img
            id="sidebar-brand-logo"
            class="td-br-word"
            src="/images/logo-transparent.png"
            alt="Thamani Dawa"
          /> <img class="td-br-mark" src="/images/logo-mark.png" alt="" aria-hidden="true" />
        </a>

        <button
          type="button"
          id="sidebar-toggle"
          class="td-tg"
          aria-label="Collapse sidebar"
          aria-controls="sidebar-aside"
          aria-expanded="true"
        >
          <.td_icon name="sidebar-simple" />
        </button>
      </div>

      <div class="td-tb">
        <.td_icon_button
          id="mobile-sidebar-toggle"
          label="Open navigation"
          aria-controls="sidebar-aside"
          aria-expanded="false"
        >
          <:icon><.td_icon name="list" /></:icon>
        </.td_icon_button>

        <div class="td-cr">
          <span :if={@crumb_root} class="td-cr-root">{@crumb_root}</span>
          <i :if={@crumb_root && @crumb}>/</i>
          <span :if={@crumb_parent} class="td-cr-root">{@crumb_parent}</span>
          <i :if={@crumb_parent && @crumb}>/</i> <b :if={@crumb}>{@crumb}</b>
        </div>

        <div class="td-tl">
          <%!-- Title bar (brief 4.6): global search with the K shortcut, help,
               notifications, a divider, then the page's primary action. --%>
          <%= if @search != [] do %>
            {render_slot(@search)}
          <% else %>
            <label :if={!@table_search} class="td-search td-global-search" for="td-global-search">
              <.td_icon name="magnifying-glass" />
              <input
                id="td-global-search"
                type="search"
                placeholder="Search products, GTINs, patients"
                aria-label="Search"
                autocomplete="off"
              /> <kbd>⌘K</kbd>
            </label>
          <% end %>

          <.link
            :if={@help_path}
            navigate={@help_path}
            class="td-icon-btn"
            aria-label="Help and product tour"
          >
            <.td_icon name="question" />
          </.link>

          <div class="td-bell-wrap">
            <button
              type="button"
              id="td-notifications-toggle"
              class="td-icon-btn"
              aria-label="Notifications"
              aria-haspopup="dialog"
              aria-expanded="false"
              aria-controls="td-notifications"
            >
              <.td_icon name="bell" />
            </button>

            <div
              id="td-notifications"
              class="td-notifications hidden"
              role="dialog"
              aria-labelledby="td-notifications-title"
            >
              <div class="td-notifications-hd">
                <p id="td-notifications-title">Notifications</p>

                <button type="button" class="td-text-btn" id="td-notifications-mark-read" disabled>
                  Mark all read
                </button>
              </div>

              <div class="td-notifications-empty">
                <p class="td-empty-title">No notifications yet</p>

                <p class="td-note">Stock alerts, requisitions and approvals will appear here.</p>
              </div>
            </div>
          </div>
          <span :if={@tools != []} class="td-vdiv" aria-hidden="true"></span> {render_slot(@tools)}
        </div>
      </div>

      <aside id="sidebar-aside" class="td-sd" aria-label={@nav_label}>
        {render_slot(@side)}
      </aside>

      <main class="td-ct">
        <div class="td-page">{render_slot(@content)}</div>
      </main>
    </div>

    <div
      id="td-chrome"
      phx-hook=".ShellChrome"
      data-base-path={@base_path}
      hidden
    >
    </div>

    <div
      :if={@base_path == "/manufacturer"}
      id="td-command-palette"
      class="td-cmd hidden"
      role="dialog"
      aria-modal="true"
      aria-label="Command menu"
    >
      <div class="td-cmd-scrim" data-td-cmd-dismiss></div>

      <div class="td-cmd-panel">
        <div class="td-cmd-pin">
          <.td_icon name="magnifying-glass" />
          <input
            id="td-command-search"
            type="search"
            placeholder="Type a command or search"
            aria-label="Type a command or search"
            autocomplete="off"
          /> <kbd>Esc</kbd>
        </div>

        <div class="td-cmd-body">
          <p class="td-cmd-gh">Go to</p>

          <.link class="td-cmd-row" data-td-cmd-row navigate="/manufacturer"><span class="td-cmd-ti"><.td_icon name="squares-four" /></span><span class="td-cmd-t"><b>Dashboard</b></span></.link>
          <.link class="td-cmd-row" data-td-cmd-row navigate="/manufacturer/products"><span class="td-cmd-ti"><.td_icon name="package" /></span><span class="td-cmd-t"><b>Products</b></span></.link>
          <.link class="td-cmd-row" data-td-cmd-row navigate="/manufacturer/inventory"><span class="td-cmd-ti"><.td_icon name="cube" /></span><span class="td-cmd-t"><b>Inventory</b></span></.link>
          <.link class="td-cmd-row" data-td-cmd-row navigate="/manufacturer/shipments"><span class="td-cmd-ti"><.td_icon name="truck" /></span><span class="td-cmd-t"><b>Shipments</b></span></.link>
          <.link class="td-cmd-row" data-td-cmd-row navigate="/manufacturer/aggregations"><span class="td-cmd-ti"><.td_icon name="squares-plus" /></span><span class="td-cmd-t"><b>Aggregation</b></span></.link>
          <.link
            :if={
              ThamaniDawaWeb.Portals.path_accessible?(@current_scope, "/manufacturer/mobile-users")
            }
            class="td-cmd-row"
            data-td-cmd-row
            navigate="/manufacturer/mobile-users"
          ><span class="td-cmd-ti"><.td_icon name="device-mobile-camera" /></span><span class="td-cmd-t"><b>Mobile users</b></span></.link>
          <p class="td-cmd-gh">Actions</p>

          <.link class="td-cmd-row" data-td-cmd-row navigate="/manufacturer/products"><span class="td-cmd-ti"><.td_icon name="plus" /></span><span class="td-cmd-t"><b>Add product</b></span></.link>
          <.link class="td-cmd-row" data-td-cmd-row navigate="/manufacturer/aggregations"><span class="td-cmd-ti"><.td_icon name="package" /></span><span class="td-cmd-t"><b>Aggregation</b></span></.link>
          <p class="td-cmd-gh">Account</p>

          <.link
            :if={ThamaniDawaWeb.Portals.path_accessible?(@current_scope, "/manufacturer/settings")}
            class="td-cmd-row"
            data-td-cmd-row
            navigate="/manufacturer/settings?tab=integrations"
          ><span class="td-cmd-ti"><.td_icon name="key" /></span><span class="td-cmd-t"><b>Integrations</b></span></.link>
          <button
            type="button"
            class="td-cmd-row td-cmd-danger"
            data-td-cmd-row
            phx-click={ThamaniDawaWeb.CoreComponents.show_modal("sidebar-logout-confirm")}
          >
            <span class="td-cmd-ti"><.td_icon name="sign-out" /></span>
            <span class="td-cmd-t"><b>Log out</b></span>
          </button>
        </div>

        <div class="td-cmd-ft">
          <span class="td-cmd-hint">↑↓ to move</span> <span class="td-cmd-hint">↵ to run</span>
        </div>
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".ShellChrome">
      export default {
        mounted() {
          const base = this.el.dataset.basePath || "";
          const manufacturer = base === "/manufacturer";
          const palette = () => document.getElementById("td-command-palette");
          const search = () => document.getElementById("td-command-search");
          const global = () => document.getElementById("td-global-search");
          const bell = () => document.getElementById("td-notifications-toggle");
          const panel = () => document.getElementById("td-notifications");

          const visibleRows = () =>
            [...(palette()?.querySelectorAll("[data-td-cmd-row]") || [])].filter((row) => !row.hidden);

          const setActive = (idx) => {
            const rows = visibleRows();
            rows.forEach((row, i) => row.classList.toggle("on", i === idx));
            rows[idx]?.scrollIntoView({ block: "nearest" });
            this.active = idx;
          };

          const filterRows = () => {
            const q = (search()?.value || "").trim().toLowerCase();
            palette()?.querySelectorAll("[data-td-cmd-row]").forEach((row) => {
              const text = row.textContent.toLowerCase();
              row.hidden = q !== "" && !text.includes(q);
            });
            setActive(0);
          };

          const openPalette = () => {
            const el = palette();
            if (!el) {
              global()?.focus();
              return;
            }
            el.classList.remove("hidden");
            if (search()) {
              search().value = "";
              filterRows();
              search().focus();
            }
          };

          const closePalette = () => {
            palette()?.classList.add("hidden");
          };

          const runActive = () => {
            visibleRows()[this.active || 0]?.click();
          };

          this.active = 0;

          this.onKey = (e) => {
            const metaK = (e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k";
            if (metaK) {
              e.preventDefault();
              if (manufacturer) openPalette();
              else (global() || this.el.querySelector(".td-tl input[type='search'], .td-table-search input"))?.focus();
              return;
            }
            if (e.key === "Escape") {
              if (palette() && !palette().classList.contains("hidden")) {
                e.preventDefault();
                closePalette();
              }
              panel()?.classList.add("hidden");
              return;
            }
            if (palette() && !palette().classList.contains("hidden")) {
              if (e.key === "ArrowDown") {
                e.preventDefault();
                setActive(Math.min((this.active || 0) + 1, visibleRows().length - 1));
              } else if (e.key === "ArrowUp") {
                e.preventDefault();
                setActive(Math.max((this.active || 0) - 1, 0));
              } else if (e.key === "Enter") {
                e.preventDefault();
                runActive();
              }
            }
          };

          this.onOpen = () => openPalette();
          this.onSearch = () => filterRows();
          this.onDismiss = (e) => {
            if (e.target.closest("[data-td-cmd-dismiss]")) closePalette();
          };
          this.onBell = (e) => {
            e.stopPropagation();
            const p = panel();
            if (!p) return;
            const open = p.classList.contains("hidden");
            p.classList.toggle("hidden", !open);
            bell()?.setAttribute("aria-expanded", open ? "true" : "false");
          };
          this.onDocClick = (e) => {
            if (!e.target.closest(".td-bell-wrap")) panel()?.classList.add("hidden");
          };

          window.addEventListener("keydown", this.onKey);
          window.addEventListener("td:open-command-palette", this.onOpen);
          search()?.addEventListener("input", this.onSearch);
          palette()?.addEventListener("click", this.onDismiss);
          bell()?.addEventListener("click", this.onBell);
          document.addEventListener("click", this.onDocClick);
        },
        destroyed() {
          window.removeEventListener("keydown", this.onKey);
          window.removeEventListener("td:open-command-palette", this.onOpen);
          document.removeEventListener("click", this.onDocClick);
        }
      }
    </script>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".Sidebar">
      export default {
        mounted() {
          const sidebar = () => document.getElementById("sidebar-aside");
          const toggle = () => document.getElementById("sidebar-toggle");
          const mobile = () => document.getElementById("mobile-sidebar-toggle");
          const tip = () => {
            let el = document.getElementById("sidebar-floating-tooltip");
            if (!el) {
              el = document.createElement("div");
              el.id = "sidebar-floating-tooltip";
              el.setAttribute("role", "tooltip");
              el.hidden = true;
              document.body.appendChild(el);
            }
            return el;
          };
          const hideTip = () => {
            const el = document.getElementById("sidebar-floating-tooltip");
            if (el) el.hidden = true;
          };
          const showTip = (target) => {
            if (!this.el.classList.contains("is-collapsed")) return;
            const label = target.getAttribute("data-tooltip");
            if (!label) return;
            const el = tip();
            const rect = target.getBoundingClientRect();
            el.textContent = label;
            el.style.top = `${rect.top + rect.height / 2}px`;
            el.style.left = `${rect.left + 48}px`;
            el.hidden = false;
          };
          const readNavGroups = () => {
            try {
              const raw = localStorage.getItem("sidebar-nav-groups");
              const parsed = raw ? JSON.parse(raw) : {};
              return parsed && typeof parsed === "object" ? parsed : {};
            } catch (_error) {
              return {};
            }
          };
          const writeNavGroups = (state) => {
            try {
              localStorage.setItem("sidebar-nav-groups", JSON.stringify(state));
            } catch (_error) {}
          };
          // Distributor starts closed. Every other group starts open.
          // A stored false means the person closed that group.
          const navGroupCollapsed = (label, state) => {
            if (Object.prototype.hasOwnProperty.call(state, label)) return state[label] === false;
            return label === "Distributor";
          };
          const applyNavGroups = () => {
            const railCollapsed = this.el.classList.contains("is-collapsed");
            const state = readNavGroups();
            this.el.querySelectorAll(".td-nav-group[data-nav-group]").forEach((group) => {
              const label = group.getAttribute("data-nav-group");
              const collapsed = !railCollapsed && navGroupCollapsed(label, state);
              group.classList.toggle("is-collapsed", collapsed);
              group.querySelector(".td-nav-group-toggle")?.setAttribute("aria-expanded", String(!collapsed));
            });
          };
          this.applyNavGroups = applyNavGroups;
          const storesPop = () => document.getElementById("sidebar-app-stores");
          const getApp = () => document.getElementById("sidebar-get-app");
          this.storesPop = storesPop();
          if (this.storesPop) document.body.appendChild(this.storesPop);
          const overStores = (node) => {
            if (!node || !node.closest) return false;
            return Boolean(node.closest("#sidebar-app-offer, #sidebar-app-stores"));
          };
          const placeStores = () => {
            const panel = this.storesPop;
            const side = sidebar();
            const trigger = getApp();
            if (!panel || panel.hidden || !side || !trigger) return;
            const sideRect = side.getBoundingClientRect();
            const btnRect = trigger.getBoundingClientRect();
            panel.style.left = `${Math.round(sideRect.right + 8)}px`;
            const top = Math.min(btnRect.top, window.innerHeight - panel.offsetHeight - 12);
            panel.style.top = `${Math.round(Math.max(12, top))}px`;
          };
          const showStores = () => {
            clearTimeout(this.storesHideTimer);
            if (this.el.classList.contains("is-collapsed")) return;
            const panel = this.storesPop;
            const trigger = getApp();
            if (!panel || !trigger) return;
            panel.hidden = false;
            trigger.setAttribute("aria-expanded", "true");
            placeStores();
          };
          const hideStores = () => {
            this.storesPop && (this.storesPop.hidden = true);
            getApp()?.setAttribute("aria-expanded", "false");
          };
          const hideStoresSoon = () => {
            clearTimeout(this.storesHideTimer);
            this.storesHideTimer = setTimeout(hideStores, 160);
          };
          this.showStores = showStores;
          this.hideStores = hideStores;
          this.hideStoresSoon = hideStoresSoon;
          this.placeStores = placeStores;
          this.overStores = overStores;
          const apply = () => {
            const collapsed = localStorage.getItem("sidebar-collapsed") === "true";
            this.el.classList.toggle("is-collapsed", collapsed);
            sidebar()?.classList.toggle("sidebar-collapsed", collapsed);
            toggle()?.setAttribute("aria-expanded", String(!collapsed));
            toggle()?.setAttribute("aria-label", collapsed ? "Expand sidebar" : "Collapse sidebar");
            if (!collapsed) hideTip();
            else hideStores();
            applyNavGroups();
          };
          apply();
          const promoKey = "td-app-promo-dismissed";
          try {
            if (localStorage.getItem(promoKey) === "1") document.documentElement.classList.add("td-promo-off");
          } catch (_error) {}
          this.onClick = (event) => {
            if (event.target.closest("#sidebar-app-promo-close")) {
              event.preventDefault();
              document.documentElement.classList.add("td-promo-off");
              this.storesPop && (this.storesPop.hidden = true);
              try { localStorage.setItem(promoKey, "1"); } catch (_error) {}
              return;
            }
            if (event.target.closest("#account-show-app-promo")) {
              document.documentElement.classList.remove("td-promo-off");
              try { localStorage.removeItem(promoKey); } catch (_error) {}
              requestAnimationFrame(() =>
                document.getElementById("sidebar-app-promo")?.scrollIntoView({block: "nearest", behavior: "smooth"})
              );
            }
            const groupToggle = event.target.closest(".td-nav-group-toggle");
            if (groupToggle) {
              if (this.el.classList.contains("is-collapsed")) return;
              event.preventDefault();
              const group = groupToggle.closest(".td-nav-group");
              const label = group?.getAttribute("data-nav-group");
              if (!group || !label) return;
              const state = readNavGroups();
              state[label] = group.classList.contains("is-collapsed");
              writeNavGroups(state);
              applyNavGroups();
              return;
            }
            if (event.target.closest("#sidebar-toggle")) {
              event.preventDefault();
              const next = localStorage.getItem("sidebar-collapsed") !== "true";
              localStorage.setItem("sidebar-collapsed", String(next));
              apply();
              return;
            }
            if (event.target.closest("#sidebar-backdrop")) {
              this.el.classList.remove("sidebar-mobile-open");
              mobile()?.setAttribute("aria-expanded", "false");
              return;
            }
            if (event.target.closest("#mobile-sidebar-toggle")) {
              const open = !this.el.classList.contains("sidebar-mobile-open");
              this.el.classList.toggle("sidebar-mobile-open", open);
              mobile()?.setAttribute("aria-expanded", String(open));
              return;
            }
            if (event.target.closest("#sidebar-aside a")) {
              hideTip();
              this.el.classList.remove("sidebar-mobile-open");
              mobile()?.setAttribute("aria-expanded", "false");
            }
          };
          this.onOver = (event) => {
            if (this.overStores?.(event.target)) this.showStores?.();
            const el = event.target.closest("#sidebar-aside [data-tooltip]");
            if (el) showTip(el);
          };
          this.onOut = (event) => {
            if (this.overStores?.(event.target) && !this.overStores?.(event.relatedTarget)) {
              this.hideStoresSoon?.();
            }
            const el = event.target.closest("#sidebar-aside [data-tooltip]");
            if (!el) return;
            if (event.relatedTarget && el.contains(event.relatedTarget)) return;
            hideTip();
          };
          this.onFocusIn = (event) => {
            if (this.overStores?.(event.target)) this.showStores?.();
            const el = event.target.closest("#sidebar-aside [data-tooltip]");
            if (el) showTip(el);
          };
          this.onFocusOut = (event) => {
            if (this.overStores?.(event.target) && !this.overStores?.(event.relatedTarget)) {
              this.hideStoresSoon?.();
            }
            hideTip();
          };
          this.onStoresScroll = () => {
            if (this.storesPop && !this.storesPop.hidden) this.placeStores?.();
          };
          this.onStoresKey = (event) => {
            if (event.key === "Escape") this.hideStores?.();
          };
          this.hideTip = hideTip;
          document.addEventListener("click", this.onClick);
          this.el.addEventListener("mouseover", this.onOver);
          this.el.addEventListener("mouseout", this.onOut);
          this.el.addEventListener("focusin", this.onFocusIn);
          this.el.addEventListener("focusout", this.onFocusOut);
          this.storesPop?.addEventListener("mouseover", this.onOver);
          this.storesPop?.addEventListener("mouseout", this.onOut);
          this.storesPop?.addEventListener("focusin", this.onFocusIn);
          this.storesPop?.addEventListener("focusout", this.onFocusOut);
          window.addEventListener("keydown", this.onStoresKey);
          window.addEventListener("scroll", this.onStoresScroll, true);
          window.addEventListener("resize", this.onStoresScroll);
        },
        updated() {
          const collapsed = localStorage.getItem("sidebar-collapsed") === "true";
          this.el.classList.toggle("is-collapsed", collapsed);
          this.hideTip?.();
          this.applyNavGroups?.();
          const nested = document.querySelector("#sidebar-app-offer #sidebar-app-stores");
          if (nested && nested !== this.storesPop) nested.remove();
        },
        destroyed() {
          clearTimeout(this.storesHideTimer);
          document.removeEventListener("click", this.onClick);
          this.el.removeEventListener("mouseover", this.onOver);
          this.el.removeEventListener("mouseout", this.onOut);
          this.el.removeEventListener("focusin", this.onFocusIn);
          this.el.removeEventListener("focusout", this.onFocusOut);
          this.storesPop?.removeEventListener("mouseover", this.onOver);
          this.storesPop?.removeEventListener("mouseout", this.onOut);
          this.storesPop?.removeEventListener("focusin", this.onFocusIn);
          this.storesPop?.removeEventListener("focusout", this.onFocusOut);
          window.removeEventListener("keydown", this.onStoresKey);
          window.removeEventListener("scroll", this.onStoresScroll, true);
          window.removeEventListener("resize", this.onStoresScroll);
          this.storesPop?.remove();
          this.hideTip?.();
        }
      }
    </script>
    """
  end

  attr :name, :string, required: true
  attr :role, :string, default: nil
  attr :seed, :string, default: "account"
  slot :menu

  def td_account_chip(assigns) do
    ~H"""
    <div id="sidebar-account" class="td-account" phx-hook=".AccountMenu">
      <button
        id="sidebar-account-card"
        type="button"
        class="td-account-chip"
        aria-label="Open account menu"
        aria-haspopup="menu"
        aria-controls="sidebar-account-dropdown"
        phx-click={JS.toggle(to: "#sidebar-account-dropdown", display: "flex")}
        phx-click-away={JS.hide(to: "#sidebar-account-dropdown")}
      >
        <.td_orb seed={@seed} size={28} />
        <span class="nav-label">
          <span id="sidebar-profile" class="td-account-name">{@name}</span>
          <span :if={@role} class="td-account-role">{@role}</span>
        </span>
        <span class="td-account-more nav-label"><.td_icon name="dots-three" /></span>
      </button>

      <div
        id="sidebar-account-dropdown"
        class="td-account-menu"
        role="menu"
        aria-label="Account"
      >
        {render_slot(@menu)}
      </div>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".AccountMenu">
      // Keyboard for the account menu (SHELL-ACCOUNT): Enter/Space on the
      // chip opens it on the first row, arrows move and wrap, Home/End jump,
      // Escape closes and returns focus to the chip, Tab closes.
      export default {
        mounted() {
          const chip = this.el.querySelector("#sidebar-account-card")
          const menu = this.el.querySelector("#sidebar-account-dropdown")
          const items = () =>
            Array.from(menu.querySelectorAll("[role^=menuitem]")).filter((el) => el.offsetParent !== null)
          const isOpen = () => getComputedStyle(menu).display !== "none"
          const close = (refocus) => {
            menu.hidden = false
            menu.style.display = "none"
            chip.setAttribute("aria-expanded", "false")
            if (refocus) chip.focus()
          }
          chip.setAttribute("aria-expanded", "false")
          chip.addEventListener("click", () =>
            requestAnimationFrame(() => chip.setAttribute("aria-expanded", String(isOpen())))
          )
          chip.addEventListener("keydown", (e) => {
            if (e.key === "Enter" || e.key === " " || e.key === "ArrowUp" || e.key === "ArrowDown") {
              if (e.key.startsWith("Arrow")) { e.preventDefault(); chip.click() }
              requestAnimationFrame(() => isOpen() && items()[0]?.focus())
            }
          })
          menu.addEventListener("keydown", (e) => {
            const list = items()
            const i = list.indexOf(document.activeElement)
            if (e.key === "ArrowDown") { e.preventDefault(); list[(i + 1) % list.length]?.focus() }
            else if (e.key === "ArrowUp") { e.preventDefault(); list[(i - 1 + list.length) % list.length]?.focus() }
            else if (e.key === "Home") { e.preventDefault(); list[0]?.focus() }
            else if (e.key === "End") { e.preventDefault(); list[list.length - 1]?.focus() }
            else if (e.key === "Escape") { e.preventDefault(); close(true) }
            else if (e.key === "Tab") { close(false) }
          })
        }
      }
    </script>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :back, :any, default: nil
  slot :actions
  slot :tabs
  slot :filters
  slot :inner_block, required: true

  def td_list_page(assigns) do
    ~H"""
    <section class="td-recipe td-list-page">
      <.td_page_header title={@title} subtitle={@subtitle} back={@back}>
        <:actions>{render_slot(@actions)}</:actions>
      </.td_page_header>

      <nav :if={@tabs != []} class="td-tabs">{render_slot(@tabs)}</nav>

      <div :if={@filters != []} class="td-toolbar">
        {render_slot(@filters)}
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :back, :any, default: nil
  slot :actions
  slot :body
  slot :inner_block

  def td_detail_page(assigns) do
    ~H"""
    <section class="td-recipe">
      <.td_page_header title={@title} subtitle={@subtitle} back={@back}>
        <:actions>{render_slot(@actions)}</:actions>
      </.td_page_header>

      <div :if={@inner_block != []} class="td-kv-grid">{render_slot(@inner_block)}</div>
      <div :if={@body != []} class="td-detail-body">{render_slot(@body)}</div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :show, :boolean, default: true
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :on_cancel, JS, default: %JS{}
  attr :submit, :string, default: "Save"
  slot :inner_block, required: true

  def td_overlay_form(assigns) do
    ~H"""
    <.td_modal id={@id} show={@show} title={@title} subtitle={@subtitle} on_cancel={@on_cancel}>
      <:body>{render_slot(@inner_block)}</:body>

      <:footer>
        <.td_button
          type="button"
          variant="secondary"
          label="Cancel"
          phx-click={JS.exec("data-cancel", to: "##{@id}")}
        /> <.td_button type="submit" variant="primary" label={@submit} form={"#{@id}-form"} />
      </:footer>
    </.td_modal>
    """
  end

  attr :id, :string, required: true
  attr :show, :boolean, default: true
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :body, :string, required: true
  attr :confirm, :string, default: "Confirm"
  attr :confirm_id, :string, default: nil
  attr :confirm_value_id, :any, default: nil
  attr :on_cancel, JS, default: %JS{}
  attr :confirm_click, :string, required: true

  def td_confirm(assigns) do
    ~H"""
    <.td_modal id={@id} show={@show} title={@title} subtitle={@subtitle} on_cancel={@on_cancel}>
      <:body>
        <p class="td-note">{@body}</p>
      </:body>

      <:footer>
        <.td_button type="button" variant="secondary" label="Cancel" phx-click={@on_cancel} />
        <.td_button
          id={@confirm_id}
          type="button"
          variant="danger-confirm"
          label={@confirm}
          phx-click={@confirm_click}
          phx-value-id={@confirm_value_id}
        />
      </:footer>
    </.td_modal>
    """
  end

  attr :id, :string, required: true
  attr :class, :string, default: nil
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil
  attr :row_click, :any, default: nil

  slot :col, required: true do
    attr :label, :string
  end

  slot :action
  slot :empty

  def td_data_table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <div class={["td-data", @class]}>
      <table>
        <thead>
          <tr>
            <th :for={col <- @col}>{col[:label]}</th>

            <th :if={@action != []}></th>
          </tr>
        </thead>

        <tbody id={@id} phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}>
          <tr :if={@empty != []} id={"#{@id}-empty"} class="td-data-empty">
            <td colspan={length(@col) + if(@action != [], do: 1, else: 0)}>{render_slot(@empty)}</td>
          </tr>

          <tr
            :for={row <- @rows}
            id={@row_id && @row_id.(row)}
            class={@row_click && "cursor-pointer"}
            phx-click={@row_click && @row_click.(row)}
          >
            <td :for={col <- @col}>{render_slot(col, row)}</td>

            <td :if={@action != []}>{render_slot(@action, row)}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :title, :string, default: nil
  slot :inner_block, required: true

  def td_mode_picker(assigns) do
    ~H"""
    <div class="td-mode">
      <h2 :if={@title}>{@title}</h2>

      <div class="td-mode-grid">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  slot :steps
  slot :inner_block, required: true
  slot :footer

  def td_auth_card(assigns) do
    ~H"""
    <section class="td-auth-card">
      <div :if={@steps != []} class="td-steps">{render_slot(@steps)}</div>

      <h1>{@title}</h1>

      <p :if={@subtitle} class="td-note">{@subtitle}</p>
      {render_slot(@inner_block)}
      <div :if={@footer != []} class="td-auth-card-foot">{render_slot(@footer)}</div>
    </section>
    """
  end

  # `{label, value, detail}` encodes as `[label, value, detail]`. A blank
  # detail is dropped so existing two-value selects stay a single line.
  defp select_option({label, value, nil}), do: [to_string(label), to_string(value)]

  defp select_option({label, value, detail}) do
    case detail |> to_string() |> String.trim() do
      "" -> [to_string(label), to_string(value)]
      text -> [to_string(label), to_string(value), text]
    end
  end

  defp select_option({label, value}), do: [to_string(label), to_string(value)]
  defp select_option(label), do: [to_string(label), to_string(label)]

  defp error_text({msg, opts}) when is_binary(msg) do
    Enum.reduce(opts, msg, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", to_string(value))
    end)
  end

  defp error_text(other), do: to_string(other)

  # Doop TD Orb: a seeded radial gradient. The hue comes from a hash of the
  # seed, so the same person always gets the same orb.
  defp show_modal(id) when is_binary(id) do
    js = JS.show(to: "##{id}")

    js
    |> JS.show(to: "##{id}-bg")
    |> JS.show(to: "##{id}-container", display: "flex")
    |> JS.focus_first(to: "##{id}-container")
  end

  defp hide_modal(id) do
    js = JS.hide(to: "##{id}-bg")

    js
    |> JS.hide(to: "##{id}-container")
    |> JS.hide(to: "##{id}")
  end

  @doc """
  TD Peek (Doop `cuo1ccz0cc`, spec `lUbiG4NO-X`): the hover card for a
  record ID (order, shipment, SSCC, customer, GLN, batch). Shows the facts a
  person would otherwise click through for, plus one Open action. Wrap the ID
  with `td_pid/1`, which places this card under it and opens it 300ms after
  hover or on focus; Esc closes it. Fill `:row` with label/value facts.
  """
  attr :id, :string, default: nil
  attr :kind, :string, required: true
  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :hint, :string, default: "Click the ID to open it"
  attr :icon, :string, default: "clipboard-text"
  attr :mono, :boolean, default: false

  slot :badge
  slot :action
  slot :body

  slot :row do
    attr :label, :string, required: true
    attr :mono, :boolean
  end

  def td_peek(assigns) do
    ~H"""
    <div
      id={@id}
      class={["td-peek", @body != [] && "is-label"]}
      data-mono={to_string(@mono)}
      role="tooltip"
    >
      <div class="td-peek-hd">
        <span class="td-peek-tile"><.td_icon name={@icon} /></span>
        <div class="td-peek-tt">
          <span class="td-peek-k">{@kind}</span> <b>{@title}</b>
        </div>
        <span :if={@badge != []} class="td-peek-bd">{render_slot(@badge)}</span>
      </div>
      <span :if={@subtitle} class="td-peek-sub">{@subtitle}</span>
      <div :if={@body != []} class="td-peek-label">{render_slot(@body)}</div>

      <div :if={@row != []} class="td-peek-rows">
        <div :for={row <- @row} class="td-peek-row" data-mono={to_string(Map.get(row, :mono, false))}>
          <span class="td-peek-l">{row.label}</span> <span class="td-peek-v">{render_slot(row)}</span>
        </div>
      </div>

      <div class="td-peek-ft">
        <span class="td-peek-hint">{@hint}</span>
        <span :if={@action != []} class="td-peek-act">{render_slot(@action)}</span>
      </div>
    </div>
    """
  end

  @doc """
  A dashed-underline record ID that opens a `td_peek/1` card on hover or
  focus. `:peek` holds the card. Clicking the ID follows `navigate` when
  given; inside a clickable table row the click stops at the ID.
  """
  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :mono, :boolean, default: false
  attr :navigate, :string, default: nil
  attr :align, :string, values: ~w(left right), default: "left"
  slot :peek, required: true

  def td_pid(assigns) do
    ~H"""
    <span id={@id} class={["td-pid-wrap", @align == "right" && "is-right"]} phx-hook="TdPeek">
      <.link
        :if={@navigate}
        navigate={@navigate}
        class={["td-pid", @mono && "td-mono"]}
        aria-describedby={"#{@id}-peek"}
      >{@label}</.link>
      <span
        :if={!@navigate}
        tabindex="0"
        class={["td-pid", @mono && "td-mono"]}
        aria-describedby={"#{@id}-peek"}
      >{@label}</span> <span id={"#{@id}-peek"} class="td-peek-pop">{render_slot(@peek)}</span>
    </span>
    """
  end

  @doc """
  The back link at the top of every detail page ("Back to …"). `to` is the
  page's `return_to` when it is a safe in-app path, else the parent list.
  """
  attr :id, :string, default: nil
  attr :to, :string, required: true
  attr :label, :string, required: true

  def td_back_link(assigns) do
    ~H"""
    <div class="td-back">
      <.link id={@id} navigate={@to} class="td-back-link">
        <.td_icon name="arrow-left" class="size-3.5" /> {@label}
      </.link>
    </div>
    """
  end

  @doc """
  The one shared date-range filter chip (Doop `TD DateFilter`, open state in
  "Orders · Created date filter" `QtYrmaQO7u`): presets plus a custom range on
  the TD date picker, in EAT. Use it for every list date filter; never a bare
  `date_range_picker` in a filter row.
  Pushes `set_date_preset` with `%{"field" => field, "value" => preset}` and
  submits `apply_date_range` with `date_from` / `date_to`.
  """
  attr :id, :string, required: true
  attr :field, :string, default: "date"
  attr :label, :string, required: true
  attr :preset, :string, default: ""
  attr :date_from, :string, default: ""
  attr :date_to, :string, default: ""

  def td_date_filter(assigns) do
    assigns =
      assign(
        assigns,
        :shown,
        ThamaniDawaWeb.DateRangeFilter.label(assigns.preset, assigns.date_from, assigns.date_to)
      )

    ~H"""
    <div class="td-chip-wrap" phx-click-away={JS.hide(to: "##{@id}-pop")}>
      <button
        type="button"
        id={"#{@id}-chip"}
        class="td-chip"
        phx-click={JS.toggle(to: "##{@id}-pop")}
        aria-haspopup="dialog"
      >
        <span class="td-chip-label">{@label}</span> <span class="td-chip-value">{@shown}</span>
        <.td_icon name="caret-down" />
      </button>

      <div id={"#{@id}-pop"} class="td-popover td-date-filter hidden" role="dialog">
        <div class="td-date-filter-presets">
          <button
            :for={{value, text} <- ThamaniDawaWeb.DateRangeFilter.presets()}
            type="button"
            id={"#{@id}-preset-#{if value == "", do: "any", else: value}"}
            class={["td-menu-item", value == @preset && "is-selected"]}
            phx-click={
              JS.push("set_date_preset", value: %{field: @field, value: value})
              |> JS.hide(to: "##{@id}-pop")
            }
          >
            <span class="flex-1">{text}</span>
            <.td_icon :if={value == @preset} name="check" class="size-3.5" />
          </button>
        </div>

        <form id={"#{@id}-form"} class="td-date-filter-custom" phx-submit="apply_date_range">
          <input type="hidden" name="field" value={@field} />
          <.date_range_picker_proxy id={"#{@id}-range"} date_from={@date_from} date_to={@date_to} />
          <div class="td-date-filter-ft">
            <span class="td-s12">{ThamaniDawaWeb.DateRangeFilter.range_caption(@date_from, @date_to)}</span>
            <span class="flex gap-2">
              <button
                type="button"
                class="td-btn is-secondary"
                phx-click={
                  JS.push("set_date_preset", value: %{field: @field, value: ""})
                  |> JS.hide(to: "##{@id}-pop")
                }
              >
                Clear
              </button>

              <button type="submit" class="td-btn is-primary" phx-click={JS.hide(to: "##{@id}-pop")}>
                Apply
              </button>
            </span>
          </div>
        </form>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :date_from, :string, default: ""
  attr :date_to, :string, default: ""

  defp date_range_picker_proxy(assigns) do
    ~H"""
    <ThamaniDawaWeb.CoreComponents.date_range_picker
      id={@id}
      from_name="date_from"
      from_value={@date_from}
      to_name="date_to"
      to_value={@date_to}
      placeholder="Custom range"
    />
    """
  end

  @doc "A seeded orb and a name, for people in tables and activity lists."
  attr :name, :string, required: true
  attr :seed, :any, default: nil

  def td_person_cell(assigns) do
    ~H"""
    <span class="td-person"><.td_orb seed={to_string(@seed || @name)} size={20} /><span>{@name}</span></span>
    """
  end

  @doc """
  The contents of a scanned SSCC as an expandable tree: pallet → shippers →
  serials, or one unit → serials. `contents` is the map returned by
  `ThamaniDawa.GoodsReceipts.SsccContents.resolve/2`; `open` holds the SSCCs
  whose rows are expanded, and `toggle` is the event that flips one.
  """
  attr :id, :string, required: true
  attr :contents, :map, required: true
  attr :open, :any, default: MapSet.new()
  attr :toggle, :string, default: "toggle_unit"

  def td_sscc_tree(assigns) do
    ~H"""
    <div class="td-list-table td-sscc-tree" id={@id}>
      <table class="td-rows">
        <thead>
          <tr>
            <th>Unit</th>

            <th>Product</th>

            <th>Batch</th>

            <th>Expiry</th>

            <th class="is-num">Qty</th>
          </tr>
        </thead>

        <tbody>
          <tr :if={@contents.cases != []} class="td-sscc-group" id={"sscc-row-#{@contents.sscc}"}>
            <td>
              <span class="td-sscc-unit">
                <.td_badge label={unit_label(@contents.kind)} />
                <span class="td-mono">{@contents.sscc}</span>
              </span>
            </td>

            <td class="td-sscc-sub">{number(length(@contents.cases))} shippers</td>

            <td></td>

            <td></td>

            <td class="is-num">{number(unit_total(@contents.lines, @contents.cases))}</td>
          </tr>

          <%= for {line, i} <- Enum.with_index(@contents.lines) do %>
            <.td_sscc_row
              key={"#{@contents.sscc}:#{i}"}
              sscc={@contents.sscc}
              lines={[line]}
              open={MapSet.member?(@open, "#{@contents.sscc}:#{i}")}
              toggle={@toggle}
              nested={@contents.cases != []}
            />
          <% end %>

          <%= for shipper <- @contents.cases do %>
            <.td_sscc_row
              key={shipper.sscc}
              sscc={shipper.sscc}
              lines={shipper.lines}
              open={MapSet.member?(@open, shipper.sscc)}
              toggle={@toggle}
              nested={true}
            />
          <% end %>
        </tbody>
      </table>
    </div>
    """
  end

  attr :key, :string, required: true
  attr :sscc, :string, required: true
  attr :lines, :list, required: true
  attr :open, :boolean, required: true
  attr :toggle, :string, required: true
  attr :nested, :boolean, default: false

  defp td_sscc_row(assigns) do
    ~H"""
    <tr id={"sscc-row-#{@key}"} class={["td-sscc-row", @open && "is-open"]}>
      <td>
        <span class={["td-sscc-unit", @nested && "is-nested"]}>
          <button
            type="button"
            class="td-sscc-caret"
            aria-expanded={to_string(@open)}
            aria-label="Show serial numbers"
            phx-click={@toggle}
            phx-value-sscc={@key}
          >
            <.td_icon name="caret-right" />
          </button>
          <span class="td-mono">{@sscc}</span>
        </span>
      </td>

      <%= case @lines do %>
        <% [line] -> %>
          <td>
            <span class="td-sscc-product">{line.product_name || line.gtin}</span>
            <span :if={line.product_name} class="td-sscc-sub td-mono">GTIN {line.gtin}</span>
          </td>

          <td class="td-mono">{line.batch_no}</td>

          <td>{format_expiry(line.expiry_date)}</td>
        <% lines -> %>
          <td class="td-sscc-sub">{number(length(lines))} lots</td>

          <td></td>

          <td>{lines |> earliest_expiry() |> format_expiry()}</td>
      <% end %>

      <td class="is-num">{number(unit_total(@lines, []))}</td>
    </tr>

    <tr :if={@open} id={"sscc-serials-#{@key}"} class="td-sscc-serials">
      <td colspan="5">
        <div :for={line <- @lines} class="td-sscc-serial-group">
          <p :if={length(@lines) > 1} class="td-note">
            {line.product_name || line.gtin} · batch {line.batch_no}
          </p>

          <div class="td-sscc-chips">
            <span :for={serial <- line.serials} class="td-sscc-chip">{serial}</span>
          </div>
        </div>
      </td>
    </tr>
    """
  end

  defp earliest_expiry(lines) do
    lines |> Enum.map(& &1.expiry_date) |> Enum.reject(&is_nil/1) |> Enum.min(Date, fn -> nil end)
  end

  defp format_expiry(nil), do: "—"
  defp format_expiry(date), do: Calendar.strftime(date, "%b %Y")

  defp unit_label(:pallet), do: "Pallet"
  defp unit_label(:case), do: "Shipper"
  defp unit_label(_kind), do: "SSCC"

  defp unit_total(lines, cases) do
    Enum.sum(Enum.map(lines, &length(&1.serials))) +
      Enum.sum(Enum.map(cases, &unit_total(&1.lines, [])))
  end
end
