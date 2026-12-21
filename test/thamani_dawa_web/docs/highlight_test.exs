defmodule ThamaniDawaWeb.Docs.HighlightTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.Docs.Highlight

  defp html(code, lang), do: code |> Highlight.to_html(lang) |> Phoenix.HTML.safe_to_string()

  # What the browser's textContent gives for the highlighted HTML.
  defp text_content(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  defp joined(code, lang), do: code |> Highlight.tokens(lang) |> Enum.map_join("", &elem(&1, 1))

  describe "escaping" do
    for {lang, code} <- [
          json: ~S|{"<script>": "a & b 'c' \"d\""}|,
          bash: ~S|curl -H "X: <script> & 'q'" -d '{"k": "<img src=x onerror=alert(1)>"}'|,
          python: ~S|x = "<script>alert('&')</script>"|,
          node: ~S|const x = "<script>`&'"; const y = `<(${x})>`;|,
          java: ~S|String x = "<script>&'";|,
          http: ~S|X-Test: <script> & "'"| <> "\n\n" <> ~S|{"k": "<b>&</b>"}|,
          toml: ~S|url = "<script>&'"|
        ] do
      test "#{lang}: markup and quotes inside values are escaped" do
        code = unquote(code)
        out = html(code, unquote(lang))

        refute out =~ "<script"
        refute out =~ "<img"
        refute out =~ "<b>"
        assert out =~ "&lt;"
        assert text_content(out) == code
      end
    end

    test "ampersands are escaped once" do
      assert ~S|{"a&b": "c&d"}| |> html(:json) |> String.contains?("&amp;amp;") == false
      assert html(~S|{"a&b": "c&d"}|, :json) =~ "&amp;"
    end
  end

  describe "round trip" do
    test "joining the token texts gives the code back, for every language" do
      samples = [
        {:json, ~s|{\n  "a": [1, 2.5, null, true]\n}\n|},
        {:json_embedded, ~s|{"mcpServers": {"x": {"url": "https://a/b"}}}|},
        {:bash, ~s|curl -X POST "https://x/y?a=1&b=2" \\\n  -d '{\n  "k": "v"\n}'|},
        {:python, ~s|import os\nsigned = f"{a}.{b}".encode()\n|},
        {:node, "const r = await fetch(`https://x/${id}`);\n"},
        {:java, ~s|String b = """\n  {"a": 1}\n  """;\n|},
        {:http, "POST /hooks\nX: t=1,v=2\n\n{\"id\": \"a\"}\n"},
        {:toml, "# c\n[a.b]\nurl = \"x\"\n"},
        {:text, "external_order_id,sscc\n"}
      ]

      for {lang, code} <- samples do
        assert joined(code, lang) == code, "#{lang} changed the text"
      end
    end
  end

  describe "JSON keys" do
    test "standalone JSON panels use .k for keys and .s for string values" do
      out = html(~s|{"reference": "TRF-0041", "n": 41}|, :json)

      assert out =~ ~s(<span class="k">&quot;reference&quot;</span>)
      assert out =~ ~s(<span class="s">&quot;TRF-0041&quot;</span>)
      assert out =~ ~s(<span class="n">41</span>)
    end

    test "JSON inside request samples and configs uses .s for keys" do
      out = html(~s|{"reference": "TRF-0041"}|, :json_embedded)

      assert out =~ ~s(<span class="s">&quot;reference&quot;</span>)
      refute out =~ ~s(class="k")
    end

    test "a curl JSON body has .s keys and .pu punctuation" do
      out = html(~s|curl -d '{\n  "ship_to_gln": "6164004500004"\n}'|, :bash)

      assert out =~ ~s(<span class="s">&quot;ship_to_gln&quot;</span>)
      assert out =~ ~s(<span class="pu">{</span>)
      assert out =~ ~s(<span class="pu">:</span>)
      refute out =~ ~s(class="k")
    end
  end

  describe "shell" do
    test "curl is .w, an unquoted URL splits into base scheme, .pu colon and grey host" do
      out =
        html(
          ~s|curl -X POST https://sandbox-api.example.com/partner/v1/receipts \\\n  -H "a: b"|,
          :bash
        )

      assert out =~ ~s(<span class="w">curl</span> -X POST https<span class="pu">:</span>)
      assert out =~ ~s(<span class="c">//sandbox-api.example.com/partner/v1/receipts \\</span>)
      assert out =~ ~s(<span class="s">&quot;a: b&quot;</span>)
    end

    test "a quoted URL keeps its quotes, which are .pu, with the scheme base and ://host/path .pu" do
      code =
        ~s|curl -X POST "http://api.localhost:5780/partner/v1/receipts" \\\n  -H "Authorization: Bearer $TD_API_KEY"|

      out = html(code, :bash)

      assert out =~
               ~s(<span class="pu">&quot;</span>http<span class="pu">://api.localhost:5780/partner/v1/receipts&quot;</span>)

      refute out =~ ~s(<span class="s">&quot;http)
      assert out =~ ~s(<span class="s">&quot;Authorization: Bearer $TD_API_KEY&quot;</span>)
      assert text_content(out) == code
    end

    test "single-quoted non-JSON strings are .s, comment lines are .c" do
      out =
        html(
          "# bearer instead of OAuth\nclaude mcp add --header 'Authorization: Bearer x'",
          :bash
        )

      assert out =~ ~s(<span class="c"># bearer instead of OAuth</span>)
      assert out =~ ~s(<span class="s">&#39;Authorization: Bearer x&#39;</span>)
      assert out =~ "claude mcp add"
    end
  end

  describe "python, node and java" do
    test "python keywords, f-string prefix, strings, numbers and comments" do
      out = html(~s|import os\n# c\nsigned = f"{t}.{b}"\nx = {"quantity": 1200}|, :python)

      assert out =~ ~s(<span class="w">import</span>)
      assert out =~ ~s(<span class="c"># c</span>)
      assert out =~ ~s(f<span class="s">&quot;{t}.{b}&quot;</span>)
      assert out =~ ~s(<span class="s">&quot;quantity&quot;</span>)
      assert out =~ ~s(<span class="n">1200</span>)
    end

    test "node template literals are base, only ${ and } are .pu" do
      out = html("const h = `Bearer ${process.env.K}`;", :node)

      assert out =~
               ~s(<span class="w">const</span> h <span class="pu">=</span> `Bearer <span class="pu">${</span>)

      assert out =~ ~s(process.env.K<span class="pu">}</span>`<span class="pu">;</span>)
      refute out =~ ~s(<span class="s">`Bearer)
    end

    test "java text-block delimiters and contents" do
      out =
        html(
          ~s|String body = """\n    {\n      "a": 1\n    }\n    """;\nvar x = new String("s");|,
          :java
        )

      assert out =~
               ~s(<span class="w">String</span> body <span class="pu">=</span> <span class="s">&quot;&quot;&quot;</span>)

      assert out =~ ~s(<span class="s">&quot;a&quot;</span>)

      assert out =~
               ~s(<span class="w">var</span> x <span class="pu">=</span> <span class="w">new</span>)
    end

    test "booleans and null stay in the base colour" do
      for lang <- [:json, :python, :node, :java] do
        out = html(~s|x = true, y = false, z = null|, lang)
        refute out =~ ~r/<span class="\w+">(true|false|null)</, "#{lang}"
      end
    end
  end

  describe "http and toml" do
    test "request lines are base, header punctuation is .pu, the timestamp is .n, body keys .s" do
      out =
        html(
          "# Request your endpoint receives\nPOST /your/webhook/path\nThamani-Signature: t=1765193404,v1=<hex>\n\n{\"id\": \"wd_1\"}",
          :http
        )

      assert out =~ ~s(<span class="c"># Request your endpoint receives</span>)
      assert out =~ "\nPOST /your/webhook/path\n"
      assert out =~ ~s(Thamani-Signature<span class="pu">:</span> t<span class="pu">=</span>)
      assert out =~ ~s(<span class="n">1765193404</span><span class="pu">,</span>)
      assert out =~ ~s(<span class="s">&quot;id&quot;</span>)
    end

    test "toml comments, brackets and values" do
      out = html("# ~/.codex/config.toml\n[mcp_servers.x]\nurl = \"https://a/mcp\"", :toml)

      assert out =~ ~s(<span class="c"># ~/.codex/config.toml</span>)
      assert out =~ ~s(<span class="pu">[</span>mcp_servers.x<span class="pu">]</span>)

      assert out =~
               ~s(url <span class="pu">=</span> <span class="s">&quot;https://a/mcp&quot;</span>)
    end

    test "text and unknown languages are escaped with no spans" do
      assert html("a,<b>", :text) == "a,&lt;b&gt;"
      assert html("a,<b>", "unknown") == "a,&lt;b&gt;"
    end
  end

  describe "tab_language/2" do
    test "maps code panel tabs" do
      assert Highlight.tab_language(:curl, "curl -X GET https://x") == :bash
      assert Highlight.tab_language(:python, "") == :python
      assert Highlight.tab_language(:node, "") == :node
      assert Highlight.tab_language(:java, "") == :java
      assert Highlight.tab_language(:cursor, "{}") == :json_embedded
      assert Highlight.tab_language(:claude_code, "claude mcp add") == :bash
      assert Highlight.tab_language(:codex, "") == :toml
    end

    test "a curl tab holding an HTTP request sample is HTTP" do
      assert Highlight.tab_language(
               :curl,
               "# Request your endpoint receives\nPOST /your/webhook/path\n"
             ) ==
               :http
    end
  end
end

defmodule ThamaniDawaWeb.Docs.CurlShapeTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.Docs.Highlight

  # Bau, 9 December 2026: `curl -X <METHOD> \` on the first line, the quoted
  # URL alone on the next line, indented two spaces and ending ` \`.
  @sample ~s|curl -X POST \\\n  "https://sandbox-api.example.com/partner/v1/orders/{id}/shipments" \\\n  -H "Authorization: Bearer $TD_API_KEY"\n|

  test "the quoted URL on its own continuation line keeps the URL colours" do
    out =
      @sample
      |> Highlight.to_html(:bash)
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()

    assert out =~
             ~s|\n  <span class="pu">&quot;</span>https<span class="pu">://sandbox-api.example.com/partner/v1/orders/{id}/shipments&quot;</span>|
  end

  test "highlighting does not change the rendered text, which is what Copy returns" do
    text =
      @sample
      |> Highlight.to_html(:bash)
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()
      |> String.replace(~r/<[^>]*>/, "")
      |> String.replace("&quot;", "\"")
      |> String.replace("&#39;", "'")

    assert text == @sample
  end

  test "the generated curl samples use that shape" do
    for path <- Path.wildcard("test/fixtures/partner_samples/*.sh") do
      [first, second | _] = path |> File.read!() |> String.split("\n")
      assert first =~ ~r/^curl -X [A-Z]+ \\$/, path
      assert second =~ ~r/^  "https?:\/\/[^"]*" \\$/, path
    end
  end
end
