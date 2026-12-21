defmodule ThamaniDawaWeb.Docs.Highlight do
  @moduledoc """
  Server-side syntax colours for the docs code snippets, using the six token
  classes the Doop frames use (`CODE-HIGHLIGHT-HANDOFF.md`, 9 December 2026):

    * `.k`  JSON keys in standalone JSON panels
    * `.s`  quoted strings, and JSON keys inside request samples and configs
    * `.n`  numbers
    * `.pu` punctuation `{ } [ ] ( ) , : ; =`
    * `.c`  comments, and the `//host/path` part of unquoted shell URLs
    * `.w`  keywords and the `curl` command

  Everything else stays in the base colour: identifiers, flags, HTTP method,
  path and header lines, `null`, booleans and Node template literals.

  `to_html/2` returns safe HTML. Every token's text is escaped before it is
  wrapped in a `<span>`, so sample values can never inject markup.
  """

  @type language ::
          :json | :json_embedded | :bash | :python | :node | :java | :http | :toml | :text | nil
  @type token :: {String.t() | nil, String.t()}

  @doc """
  Highlighted, escaped HTML for `code` in `language`. Unknown languages and
  `:text` return the escaped text with no spans.
  """
  @spec to_html(String.t(), language() | String.t()) :: Phoenix.HTML.safe()
  def to_html(code, language) when is_binary(code) do
    code
    |> tokens(normalize(language))
    |> Enum.map(&render_token/1)
    |> Phoenix.HTML.raw()
  end

  @doc "Maps a fence or tab name to a language."
  @spec normalize(language() | String.t()) :: language()
  def normalize(language) when language in ~w(json), do: :json
  def normalize(language) when language in ~w(bash sh shell curl), do: :bash
  def normalize(language) when language in ~w(python py), do: :python
  def normalize(language) when language in ~w(node js javascript mjs), do: :node
  def normalize(language) when language in ~w(java), do: :java
  def normalize(language) when language in ~w(http), do: :http
  def normalize(language) when language in ~w(toml), do: :toml

  def normalize(language)
      when language in [:json, :json_embedded, :bash, :python, :node, :java, :http, :toml],
      do: language

  def normalize(:curl), do: :bash
  def normalize(:claude_code), do: :bash

  def normalize(_language), do: :text

  @doc """
  The language for one tab of a code panel, from the tab key (`:curl`,
  `:python`, `:node`, `:java`, `:cursor`, `:claude_code`, `:codex`).

  The webhooks "verify signature" panel uses the `:curl` key for an HTTP
  request sample (`# Request your endpoint receives` then `POST /path`), so a
  `:curl` tab whose first non-comment line is an HTTP method and path is
  tokenised as HTTP.
  """
  @spec tab_language(atom() | String.t(), String.t()) :: language()
  def tab_language(tab, code) do
    case tab do
      :cursor -> :json_embedded
      :claude_code -> :bash
      :codex -> :toml
      _ -> if normalize(tab) == :bash and http_sample?(code), do: :http, else: normalize(tab)
    end
  end

  defp http_sample?(code) do
    code
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
    |> case do
      [first | _] -> Regex.match?(~r/^(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS)\s+\//, first)
      [] -> false
    end
  end

  @doc "The tokens of `code`, each `{class | nil, text}`, in order. Joining the texts gives `code` back."
  @spec tokens(String.t(), language()) :: [token()]
  def tokens(code, :json), do: json(code, "k")
  def tokens(code, :json_embedded), do: json(code, "s")
  def tokens(code, :bash), do: bash(code)
  def tokens(code, :python), do: python(code)
  def tokens(code, :node), do: node_js(code)
  def tokens(code, :java), do: java(code)
  def tokens(code, :http), do: http(code)
  def tokens(code, :toml), do: toml(code)
  def tokens(code, _text), do: [{nil, code}]

  defp render_token({_class, ""}), do: ""

  defp render_token({nil, text}), do: escape(text)

  defp render_token({class, text}) do
    [~s(<span class="), class, ~s(">), escape(text), "</span>"]
  end

  defp escape(text) do
    text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
  end

  # ---- helpers -------------------------------------------------------------

  # Runs `regex` anchored at the start of `rest`.
  defp match_at(regex, rest), do: Regex.run(regex, rest, capture: :first)

  defp take(rest, len) do
    <<head::binary-size(^len), tail::binary>> = rest
    {head, tail}
  end

  defp next_char(<<c::utf8, rest::binary>>), do: {<<c::utf8>>, rest}
  defp next_char(<<>>), do: :done

  # Length in bytes of a quoted string starting at the opening quote, honouring
  # backslash escapes. An unterminated string runs to the end of the line.
  defp quoted_length(<<q, _::binary>> = rest, q) do
    do_quoted(rest, q, 1, 1)
  end

  defp do_quoted(rest, q, pos, len) do
    case rest do
      <<_::binary-size(^pos), ?\\, _::binary>> -> do_quoted(rest, q, pos + 2, len + 2)
      <<_::binary-size(^pos), ^q, _::binary>> -> len + 1
      <<_::binary-size(^pos), ?\n, _::binary>> -> len
      <<_::binary-size(^pos), _::binary>> when pos >= byte_size(rest) -> len
      _ -> do_quoted(rest, q, pos + 1, len + 1)
    end
  end

  defp word_boundary_before?(prev) when is_integer(prev),
    do: word_boundary_before?(<<prev::utf8>>)

  defp word_boundary_before?(prev), do: prev == nil or not Regex.match?(~r/[\w$]/u, prev)

  defp word_at?(rest, word) do
    String.starts_with?(rest, word) and
      case String.slice(rest, String.length(word)..-1//1) do
        "" -> true
        tail -> not Regex.match?(~r/^[\w$]/u, tail)
      end
  end

  # ---- JSON ----------------------------------------------------------------

  defp json(code, key_class), do: json(code, key_class, [])

  defp json(<<>>, _kc, acc), do: Enum.reverse(acc)

  defp json(<<q, _::binary>> = rest, kc, acc) when q in [?", ?'] do
    {str, tail} = take(rest, quoted_length(rest, q))
    class = if Regex.match?(~r/^\s*:/, tail), do: kc, else: "s"
    json(tail, kc, [{class, str} | acc])
  end

  defp json(rest, kc, acc) do
    cond do
      m = match_at(~r/^-?\d+(\.\d+)?([eE][+-]?\d+)?/, rest) ->
        [num] = m
        {_, tail} = take(rest, byte_size(num))
        json(tail, kc, [{"n", num} | acc])

      m = match_at(~r/^[{}\[\]:,]/, rest) ->
        [p] = m
        {_, tail} = take(rest, byte_size(p))
        json(tail, kc, [{"pu", p} | acc])

      true ->
        {c, tail} = next_char(rest)
        json(tail, kc, push_plain(acc, c))
    end
  end

  defp push_plain([{nil, prev} | acc], c), do: [{nil, prev <> c} | acc]
  defp push_plain(acc, c), do: [{nil, c} | acc]

  # ---- shell (cURL, Claude Code) -------------------------------------------

  defp bash(code), do: bash_scan(code, nil, true, [])

  defp bash_scan(<<>>, _prev, _bol, acc), do: acc |> Enum.reverse() |> merge()

  # full-line comments
  defp bash_scan(rest, prev, true, acc) do
    if Regex.match?(~r/^[ \t]*#/, rest) do
      {line, tail} = line_rest(rest)
      bash_scan(tail, ?\n, true, [{"c", line} | acc])
    else
      bash_scan_token(rest, prev, acc)
    end
  end

  defp bash_scan(rest, prev, false, acc), do: bash_scan_token(rest, prev, acc)

  # single-quoted argument: a JSON body inside is embedded (its quotes stay
  # base); any other single-quoted string is `.s`, quotes included
  defp bash_scan_token(<<?', rest::binary>>, _prev, acc) do
    case :binary.match(rest, "'") do
      {idx, 1} ->
        {inner, tail} = take(rest, idx)
        <<?', tail::binary>> = tail

        seq =
          if String.starts_with?(String.trim_leading(inner), ["{", "["]) do
            [{nil, "'"}] ++ json(inner, "s") ++ [{nil, "'"}]
          else
            [{"s", "'" <> inner <> "'"}]
          end

        bash_scan(tail, ?', false, Enum.reverse(seq) ++ acc)

      :nomatch ->
        bash_scan(rest, ?', false, [{nil, "'"} | acc])
    end
  end

  # double-quoted argument: a URL is split like an unquoted one, with the
  # quote marks `.pu`, the scheme base and `://host/path` `.pu`; any other
  # double-quoted string is `.s`, quotes included
  defp bash_scan_token(<<?", _::binary>> = rest, _prev, acc) do
    {str, tail} = take(rest, quoted_length(rest, ?"))

    seq =
      case Regex.run(~r/^"(https?)(:\/\/[^"]*)"$/, str) do
        [_, scheme, url] -> [{"pu", "\""}, {nil, scheme}, {"pu", url}, {"pu", "\""}]
        nil -> [{"s", str}]
      end

    bash_scan(tail, ?", false, Enum.reverse(seq) ++ acc)
  end

  defp bash_scan_token(<<"\n", tail::binary>>, _prev, acc),
    do: bash_scan(tail, ?\n, true, push_plain(acc, "\n"))

  # unquoted URL: scheme base, `:` punctuation, `//host/path` and a trailing ` \` comment-grey
  defp bash_scan_token(rest, prev, acc) do
    cond do
      word_boundary_before?(prev) && Regex.run(~r/^https?(?=:\/\/)/, rest) ->
        [scheme] = Regex.run(~r/^https?(?=:\/\/)/, rest)
        {_, tail} = take(rest, byte_size(scheme))
        <<?:, tail::binary>> = tail
        [url] = Regex.run(~r/^\/\/[^\s\\]*/, tail)
        {_, tail} = take(tail, byte_size(url))

        {cont, tail} =
          case Regex.run(~r/^[ \t]*\\(?=[ \t]*(?:\n|$))/, tail) do
            [c] -> {c, binary_part(tail, byte_size(c), byte_size(tail) - byte_size(c))}
            nil -> {"", tail}
          end

        bash_scan(tail, ?/, false, [{"c", url <> cont}, {"pu", ":"}, {nil, scheme} | acc])

      word_boundary_before?(prev) && word_at?(rest, "curl") ->
        {_, tail} = take(rest, 4)
        bash_scan(tail, ?l, false, [{"w", "curl"} | acc])

      m = match_at(~r/^[()]/, rest) ->
        [p] = m
        {_, tail} = take(rest, 1)
        bash_scan(tail, p, false, [{"pu", p} | acc])

      true ->
        {c, tail} = next_char(rest)
        bash_scan(tail, c, false, push_plain(acc, c))
    end
  end

  # ---- C-like languages: Python, Node, Java --------------------------------

  @python_keywords ~w(import from def return new)
  @node_keywords ~w(import from const await export function return var new)
  @java_keywords ~w(import var static new String return)

  defp python(code), do: clike(code, :python, @python_keywords)
  defp node_js(code), do: clike(code, :node, @node_keywords)
  defp java(code), do: clike(code, :java, @java_keywords)

  defp clike(code, lang, kw), do: clike(code, lang, kw, nil, [])

  defp clike(<<>>, _lang, _kw, _prev, acc), do: acc |> Enum.reverse() |> merge()

  # comments
  defp clike(<<?#, rest::binary>> = all, :python = lang, kw, _prev, acc) do
    {comment, tail} = line_rest(all)
    _ = rest
    clike(tail, lang, kw, ?\n, [{"c", comment} | acc])
  end

  defp clike(<<?/, ?/, _::binary>> = all, lang, kw, _prev, acc) when lang in [:node, :java] do
    {comment, tail} = line_rest(all)
    clike(tail, lang, kw, ?\n, [{"c", comment} | acc])
  end

  # Java text block: delimiters .s, JSON content embedded
  defp clike(<<?", ?", ?", rest::binary>>, :java = lang, kw, _prev, acc) do
    case :binary.match(rest, ~s(""")) do
      {idx, 3} ->
        {inner, tail} = take(rest, idx)
        <<?", ?", ?", tail::binary>> = tail
        body = json(inner, "s")

        clike(
          tail,
          lang,
          kw,
          ?",
          Enum.reverse([{"s", ~s|"""|}]) ++ Enum.reverse(body) ++ [{"s", ~s|"""|} | acc]
        )

      :nomatch ->
        clike(rest, lang, kw, ?", [{"s", ~s|"""|} | acc])
    end
  end

  # Node template literal: base, only `${` and `}` punctuation
  defp clike(<<?`, rest::binary>>, :node = lang, kw, _prev, acc) do
    {lit, tail} = template(rest, [{nil, "`"}])
    clike(tail, lang, kw, ?`, Enum.reverse(lit) ++ acc)
  end

  # Python f-string: prefix base, the quoted string .s
  defp clike(<<f, q, _::binary>> = rest, :python = lang, kw, prev, acc)
       when f in [?f, ?F] and q in [?", ?'] do
    if word_boundary_before?(prev) do
      <<_::binary-size(1), quoted::binary>> = rest
      {str, tail} = take(quoted, quoted_length(quoted, q))
      clike(tail, lang, kw, q, [{"s", str}, {nil, <<f>>} | acc])
    else
      {c, tail} = next_char(rest)
      clike(tail, lang, kw, c, push_plain(acc, c))
    end
  end

  defp clike(<<q, _::binary>> = rest, lang, kw, _prev, acc) when q in [?", ?'] do
    {str, tail} = take(rest, quoted_length(rest, q))
    clike(tail, lang, kw, q, [{"s", str} | acc])
  end

  defp clike(rest, lang, kw, prev, acc) do
    cond do
      m = match_at(~r/^\d+(\.\d+)?/, rest) ->
        if word_boundary_before?(prev) do
          [num] = m
          {_, tail} = take(rest, byte_size(num))
          clike(tail, lang, kw, ?0, [{"n", num} | acc])
        else
          {c, tail} = next_char(rest)
          clike(tail, lang, kw, c, push_plain(acc, c))
        end

      keyword_here?(rest, prev, kw) ->
        kwd = keyword_here?(rest, prev, kw)
        {_, tail} = take(rest, byte_size(kwd))
        clike(tail, lang, kw, ?a, [{"w", kwd} | acc])

      m = match_at(~r/^[{}\[\](),:;=]/, rest) ->
        [p] = m
        {_, tail} = take(rest, 1)
        clike(tail, lang, kw, p, [{"pu", p} | acc])

      true ->
        {c, tail} = next_char(rest)
        clike(tail, lang, kw, c, push_plain(acc, c))
    end
  end

  defp keyword_here?(rest, prev, kw) do
    if word_boundary_before?(prev), do: Enum.find(kw, &word_at?(rest, &1))
  end

  defp line_rest(rest) do
    case :binary.match(rest, "\n") do
      {idx, 1} -> take(rest, idx)
      :nomatch -> {rest, ""}
    end
  end

  # Template literal body after the opening backtick. `${` and `}` are .pu.
  defp template(rest, acc), do: do_template(rest, acc)

  defp do_template(<<>>, acc), do: {acc |> Enum.reverse() |> merge(), ""}

  defp do_template(<<?`, tail::binary>>, acc),
    do: {[{nil, "`"} | acc] |> Enum.reverse() |> merge(), tail}

  defp do_template(<<?$, ?{, tail::binary>>, acc) do
    {inner, tail} = template_expr(tail, 1, [])
    do_template(tail, Enum.reverse(inner) ++ [{"pu", "${"} | acc])
  end

  defp do_template(<<c::utf8, tail::binary>>, acc),
    do: do_template(tail, push_plain(acc, <<c::utf8>>))

  defp template_expr(<<>>, _depth, acc), do: {acc |> Enum.reverse() |> merge(), ""}

  defp template_expr(<<?}, tail::binary>>, 1, acc),
    do: {[{"pu", "}"} | acc] |> Enum.reverse() |> merge(), tail}

  defp template_expr(<<?}, tail::binary>>, depth, acc),
    do: template_expr(tail, depth - 1, [{"pu", "}"} | acc])

  defp template_expr(<<?{, tail::binary>>, depth, acc),
    do: template_expr(tail, depth + 1, [{"pu", "{"} | acc])

  defp template_expr(rest, depth, acc) do
    cond do
      (kwd = Enum.find(@node_keywords, &word_at?(rest, &1))) && depth >= 0 ->
        {_, tail} = take(rest, byte_size(kwd))
        template_expr(tail, depth, [{"w", kwd} | acc])

      m = match_at(~r/^[(),:;]/, rest) ->
        [p] = m
        {_, tail} = take(rest, 1)
        template_expr(tail, depth, [{"pu", p} | acc])

      true ->
        {c, tail} = next_char(rest)
        template_expr(tail, depth, push_plain(acc, c))
    end
  end

  # ---- HTTP request sample -------------------------------------------------

  defp http(code) do
    lines = String.split(code, "\n")
    {body_start, _} = http_split(lines)

    {head, body} = Enum.split(lines, body_start)

    head_tokens =
      head
      |> Enum.map(fn line ->
        if String.starts_with?(String.trim_leading(line), "#") do
          [{"c", line}]
        else
          http_line(line)
        end
      end)
      |> Enum.intersperse([{nil, "\n"}])
      |> List.flatten()

    body_tokens =
      case body do
        [] -> []
        _ -> [{nil, "\n"} | json(Enum.join(body, "\n"), "s")]
      end

    merge(head_tokens ++ body_tokens)
  end

  defp http_split(lines) do
    idx =
      Enum.find_index(lines, fn line ->
        String.starts_with?(String.trim_leading(line), ["{", "["])
      end)

    {idx || length(lines), nil}
  end

  defp http_line(line) do
    # Header lines: `Name: value`; signature values carry `=` and `,` and a number.
    if Regex.match?(~r/^[A-Za-z][A-Za-z0-9-]*:/, line) and
         not Regex.match?(~r/^(GET|POST|PUT|PATCH|DELETE|HTTP)\b/, line) do
      punctuate(line)
    else
      [{nil, line}]
    end
  end

  defp punctuate(line) do
    ~r/([:,=])|((?<![\w.])\d+(?![\w]))/
    |> Regex.split(line, include_captures: true, trim: true)
    |> Enum.map(fn part ->
      cond do
        part in [":", ",", "="] -> {"pu", part}
        Regex.match?(~r/^\d+$/, part) -> {"n", part}
        true -> {nil, part}
      end
    end)
  end

  # ---- TOML ----------------------------------------------------------------

  defp toml(code) do
    code
    |> String.split("\n")
    |> Enum.map(fn line ->
      if String.starts_with?(String.trim_leading(line), "#"),
        do: [{"c", line}],
        else: toml_line(line)
    end)
    |> Enum.intersperse([{nil, "\n"}])
    |> List.flatten()
    |> merge()
  end

  defp toml_line(line) do
    ~r/("[^"]*"|[\[\]=])/
    |> Regex.split(line, include_captures: true, trim: true)
    |> Enum.map(fn part ->
      cond do
        String.starts_with?(part, "\"") -> {"s", part}
        part in ["[", "]", "="] -> {"pu", part}
        true -> {nil, part}
      end
    end)
  end

  # Joins neighbouring tokens with the same class.
  defp merge(tokens) do
    tokens
    |> Enum.reject(fn {_c, t} -> t == "" end)
    |> Enum.reduce([], fn
      {c, t}, [{c, prev} | rest] -> [{c, prev <> t} | rest]
      tok, acc -> [tok | acc]
    end)
    |> Enum.reverse()
  end
end
