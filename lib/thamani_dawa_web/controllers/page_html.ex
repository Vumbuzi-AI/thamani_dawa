defmodule ThamaniDawaWeb.PageHTML do
  @moduledoc """
  This module contains pages rendered by PageController.

  See the `page_html` directory for all templates available.
  """
  use ThamaniDawaWeb, :html

  embed_templates "page_html/*"

  @doc """
  A form field for the standalone landing pages (home, contact), which load
  Tailwind from the CDN instead of app.css, so the app's `<.input>` styles
  are not available there.
  """
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :hint, :string, default: nil
  attr :rest, :global, include: ~w(autocomplete required)

  def contact_field(assigns) do
    errors =
      if Phoenix.Component.used_input?(assigns.field) or assigns.field.form.source.action,
        do: Enum.map(assigns.field.errors, &translate_error/1),
        else: []

    assigns = assign(assigns, :errors, errors)

    ~H"""
    <label class="grid gap-1.5 text-sm">
      <span class="flex items-baseline justify-between">
        <span class="font-medium">{@label}</span>
        <span :if={@hint} class="text-xs text-td-ink3">{@hint}</span>
      </span>
      <%= if @type == "textarea" do %>
        <textarea
          id={@field.id}
          name={@field.name}
          rows="6"
          class={[
            "w-full resize-y border bg-white px-3 py-2 text-base text-td-ink outline-none placeholder:text-td-ink3 focus:border-td-ink",
            if(@errors == [], do: "border-td-line", else: "border-td-dgfg")
          ]}
          {@rest}
        >{Phoenix.HTML.Form.normalize_value("textarea", @field.value)}</textarea>
      <% else %>
        <input
          type={@type}
          id={@field.id}
          name={@field.name}
          value={Phoenix.HTML.Form.normalize_value(@type, @field.value)}
          class={[
            "h-10 w-full border bg-white px-3 text-base text-td-ink outline-none placeholder:text-td-ink3 focus:border-td-ink",
            if(@errors == [], do: "border-td-line", else: "border-td-dgfg")
          ]}
          {@rest}
        />
      <% end %>
      <span :for={msg <- @errors} class="text-xs text-td-dgfg">{msg}</span>
    </label>
    """
  end
end
