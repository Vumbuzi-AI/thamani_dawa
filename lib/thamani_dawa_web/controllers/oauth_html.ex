defmodule ThamaniDawaWeb.OAuthHTML do
  @moduledoc "Plain consent markup. Bau designs the real UI."
  use ThamaniDawaWeb, :html

  alias ThamaniDawaWeb.Docs.Strings

  embed_templates "oauth_html/*"

  @doc """
  Renders a consent string, keeping the page's existing emphasis: the value that
  fills `{token}` is wrapped in <code>, or in <strong> with `strong?`. The text
  around it comes only from `Strings`.
  """
  attr :key, :string, required: true
  attr :token, :string, required: true
  attr :value, :any, required: true
  attr :strong?, :boolean, default: false

  def consent_text(assigns) do
    [before, after_] = String.split(Strings.t(assigns.key), "{" <> assigns.token <> "}", parts: 2)
    assigns = assign(assigns, prefix: before, suffix: after_)

    ~H"""
    {@prefix}<strong :if={@strong?}>{@value}</strong><code :if={not @strong?}>{@value}</code>{@suffix}
    """
  end

  @doc "The part of a consent string before its `{token}`, used as a row label."
  def label_before(key, token) do
    key
    |> Strings.t()
    |> String.split("{" <> token <> "}", parts: 2)
    |> hd()
    |> String.trim_trailing()
  end

  # Client logos already used on the docs MCP page. A client whose name matches
  # none of them gets no identity strip.
  @client_logos [
    {"claude code", "claude-code.svg"},
    {"claude", "claude-ai-icon.svg"},
    {"codex", "codex_light.svg"},
    {"cursor", "cursor_light.svg"},
    {"gemini", "gemini.svg"},
    {"grok", "grok-light.svg"},
    {"openai", "openai.svg"},
    {"chatgpt", "openai.svg"}
  ]

  def client_logo(client) do
    name = (client.client_name || "") |> String.downcase()

    Enum.find_value(@client_logos, fn {needle, file} ->
      String.contains?(name, needle) && "/images/docs/clients/" <> file
    end)
  end

  @doc "Phosphor Lock (non-admin) or Plugs (no integrations), as in frames 02 and 04."
  attr :lock?, :boolean, required: true

  def empty_icon(assigns) do
    ~H"""
    <svg
      :if={@lock?}
      aria-hidden="true"
      width="18"
      height="18"
      viewBox="0 0 256 256"
      xmlns="http://www.w3.org/2000/svg"
    >
      <path
        d="M208 80h-32V56a48 48 0 0 0-96 0v24H48a16 16 0 0 0-16 16v112a16 16 0 0 0 16 16h160a16 16 0 0 0 16-16V96a16 16 0 0 0-16-16ZM96 56a32 32 0 0 1 64 0v24H96Zm112 152H48V96h160v112Zm-68-56a12 12 0 1 1-12-12 12 12 0 0 1 12 12Z"
        fill="currentColor"
      />
    </svg>
    <svg
      :if={not @lock?}
      aria-hidden="true"
      width="18"
      height="18"
      viewBox="0 0 256 256"
      xmlns="http://www.w3.org/2000/svg"
    >
      <path
        d="M237.66 66.34a8 8 0 0 0-11.32 0L192 100.69 155.31 64l34.35-34.34a8 8 0 1 0-11.32-11.32L144 52.69l-26.34-26.35a8 8 0 0 0-11.32 11.32L112.69 44l-53 53a40 40 0 0 0 0 56.57l15.71 15.71-49.06 49.06a8 8 0 0 0 11.32 11.32l49.06-49.06 15.71 15.71a40 40 0 0 0 56.57 0l53-53 6.34 6.35a8 8 0 0 0 11.32-11.32L203.31 112l34.35-34.34a8 8 0 0 0 0-11.32Zm-90.92 118.63a24 24 0 0 1-33.94 0L71 143.31a24 24 0 0 1 0-33.94l53-53L200.69 132Z"
        fill="currentColor"
      />
    </svg>
    """
  end
end
