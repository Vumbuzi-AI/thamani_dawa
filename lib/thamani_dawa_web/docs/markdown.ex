defmodule ThamaniDawaWeb.Docs.Markdown do
  @moduledoc """
  Renders the docs' own Markdown (the guides in `priv/partner_docs/guides` and
  pages built from `ThamaniDawaWeb.Docs.Strings`) to HTML with MDEx.

  Raw HTML in the Markdown is not rendered, and MDEx's sanitizer (ammonia, the
  default allow-list) cleans the output, so only plain tags and safe link
  attributes come out. The docs classes and heading ids are added after that.

  The leading `# Title` is dropped (pages render their own title). Every `##`
  and `###` heading gets an id, and the `##` headings make the page's table of
  contents. Tables and code blocks get the docs classes.
  """

  @type toc_entry :: %{id: String.t(), title: String.t()}

  @doc "Renders Markdown to `%{html: String.t(), toc: [toc_entry]}`."
  @spec render(String.t()) :: %{html: String.t(), toc: [toc_entry()]}
  def render(markdown) when is_binary(markdown) do
    markdown = Regex.replace(~r/\A\s*# [^\n]*\n/, markdown, "")

    html =
      markdown
      |> MDEx.to_html!(
        extension: [table: true, strikethrough: true, autolink: true],
        render: [unsafe: false],
        sanitize: MDEx.Document.default_sanitize_options()
      )
      |> add_heading_ids()
      |> String.replace("<table>", ~s(<div class="tl-scroll md-scroll"><table class="tb2">))
      |> String.replace("</table>", "</table></div>")
      |> String.replace("<pre>", ~s(<pre class="code md-code">))
      |> highlight_code_blocks()

    %{html: html, toc: toc(html)}
  end

  @doc "Splits off the first paragraph as a lead, unless it is a list, table, heading or code."
  def split_lead(rest) do
    rest = String.trim_leading(rest)

    case String.split(rest, "\n\n", parts: 2) do
      [first, body] ->
        if String.match?(first, ~r/\A(```|- |\d+\. |\||#)/),
          do: {nil, rest},
          else: {String.replace(first, "\n", " "), body}

      [only] ->
        {nil, only}
    end
  end

  @doc "A URL fragment for a heading: lower case, words joined by dashes."
  def slug(text) do
    text
    |> String.replace(~r/<[^>]+>/, "")
    |> String.downcase()
    |> String.replace(~r/&[a-z#0-9]+;/, "")
    |> String.replace(~r/[^a-z0-9_]+/, "-")
    |> String.trim("-")
  end

  # Adds the docs token spans to each fenced code block, by its fence language.
  # The block text is already escaped by MDEx; it is unescaped, tokenised and
  # escaped again token by token by `ThamaniDawaWeb.Docs.Highlight.to_html/2`.
  defp highlight_code_blocks(html) do
    Regex.replace(
      ~r{<pre class="code md-code"><code(?: class="language-([^"]*)")?>(.*?)</code></pre>}s,
      html,
      fn _all, language, inner ->
        code = inner |> unescape() |> String.replace_suffix("\n", "")
        lang = fence_language(language, code)

        highlighted =
          code |> ThamaniDawaWeb.Docs.Highlight.to_html(lang) |> Phoenix.HTML.safe_to_string()

        class = if language == "", do: "", else: ~s( class="language-#{language}")
        ~s(<pre class="code md-code"><code#{class}>#{highlighted}\n</code></pre>)
      end
    )
  end

  # Guide JSON blocks are standalone JSON (keys `.k`), except MCP client
  # configs, where the frames draw the keys as `.s`. A guide block that is an
  # HTTP request body is fenced ```json-request and gets `.s` keys too.
  defp fence_language("json-request", _code), do: :json_embedded

  defp fence_language("json", code) do
    if String.contains?(code, ~s("mcpServers")), do: :json_embedded, else: :json
  end

  defp fence_language(language, code),
    do: ThamaniDawaWeb.Docs.Highlight.tab_language(language, code)

  defp add_heading_ids(html) do
    Regex.replace(~r{<h([23])>(.*?)</h\1>}s, html, fn _all, level, inner ->
      ~s(<h#{level} id="#{slug(inner)}">#{inner}</h#{level}>)
    end)
  end

  defp toc(html) do
    for [_, id, inner] <- Regex.scan(~r{<h2 id="([^"]+)">(.*?)</h2>}s, html) do
      %{id: id, title: inner |> String.replace(~r/<[^>]+>/, "") |> unescape() |> String.trim()}
    end
  end

  defp unescape(text) do
    text
    |> String.replace("&amp;", "&")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
  end
end
