defmodule ThamaniDawaWeb.Docs.MarkdownTest do
  use ExUnit.Case, async: true

  alias ThamaniDawaWeb.Docs.Markdown

  test "drops the title, ids the headings and builds the table of contents" do
    %{html: html, toc: toc} =
      Markdown.render("# Page\n\nIntro.\n\n## Rotate a credential\n\n### Step `one`\n\nText.\n")

    refute html =~ "Page</h1>"
    assert html =~ ~s(<h2 id="rotate-a-credential">Rotate a credential</h2>)
    assert html =~ ~s(<h3 id="step-one">)
    assert toc == [%{id: "rotate-a-credential", title: "Rotate a credential"}]
  end

  test "gives tables and code blocks the docs classes" do
    %{html: html} = Markdown.render("| a | b |\n|---|---|\n| 1 | 2 |\n\n```json\n{}\n```\n")

    assert html =~ ~s(<table class="tb2">)
    assert html =~ ~s(<pre class="code md-code"><code class="language-json">)
  end

  test "sanitises raw HTML and unsafe links" do
    %{html: html} =
      Markdown.render(
        ~S|<script>alert(1)</script> [a](javascript:alert(1)) [b](https://e.com/"onmouseover="x) <img src=x onerror=alert(1)>|
      )

    refute html =~ "<script"
    refute html =~ "javascript:"
    refute html =~ "onmouseover="
    refute html =~ "onerror"
    refute html =~ "<img"
  end

  test "links carry only href, title and rel" do
    %{html: html} =
      Markdown.render(~S|[x](https://example.com "Title") and <https://auto.example>|)

    attributes =
      for [_, attrs] <- Regex.scan(~r/<a\s([^>]*)>/, html),
          [_, name] <- Regex.scan(~r/([a-z-]+)=/, attrs),
          uniq: true,
          do: name

    assert Enum.sort(attributes) -- ["href", "rel", "title"] == []
    assert html =~ ~s(href="https://example.com")
    assert html =~ ~s(rel="noopener noreferrer")
  end

  test "split_lead/1 keeps lists and code as body" do
    assert Markdown.split_lead("Lead line.\n\nBody.") == {"Lead line.", "Body."}
    assert Markdown.split_lead("- item\n\nBody.") == {nil, "- item\n\nBody."}
  end

  describe "code highlighting" do
    defp blocks(html) do
      for [_, lang, inner] <-
            Regex.scan(
              ~r{<pre class="code md-code"><code(?: class="language-([^"]*)")?>(.*?)</code></pre>}s,
              html
            ) do
        {lang, inner}
      end
    end

    defp plain(html) do
      html |> LazyHTML.from_fragment() |> LazyHTML.text()
    end

    test "highlighted blocks keep the escaped text, so textContent matches the source" do
      md = "```json\n{\"a\": \"<script>&'\"}\n```\n"
      %{html: html} = Markdown.render(md)
      [{_, inner}] = blocks(html)

      assert inner =~ "<span"
      refute inner =~ "<script"
      assert inner |> plain() |> String.trim_trailing("\n") == ~S|{"a": "<script>&'"}|
    end

    test "guide JSON blocks are standalone (.k keys)" do
      %{html: html} = Markdown.render("```json\n{\"error\": {}}\n```\n")
      assert html =~ ~s(<span class="k">&quot;error&quot;</span>)
    end

    test "```json-request blocks are request bodies (.s keys)" do
      %{html: html} =
        Markdown.render("```json-request\n{\"external_order_id\": \"ERP-001\"}\n```\n")

      assert html =~ ~s(<code class="language-json-request">)
      assert html =~ ~s(<span class="s">&quot;external_order_id&quot;</span>)
      refute html =~ ~s(class="k")
    end

    test "Cursor mcpServers configs keep .s keys" do
      %{html: html} = Markdown.render("```json\n{\"mcpServers\": {}}\n```\n")
      assert html =~ ~s(<span class="s">&quot;mcpServers&quot;</span>)
      refute html =~ ~s(class="k")
    end

    test "untagged fences stay plain" do
      %{html: html} = Markdown.render("```\nplain: text\n```\n")
      [{lang, inner}] = blocks(html)
      assert lang == ""
      refute inner =~ "<span"
    end
  end

  describe "fence languages in the guides" do
    test "the six newly tagged fences carry their language" do
      guides = "priv/partner_docs/guides"

      expected = %{
        "authentication.md" => ["http"],
        "bulk-import.md" => ["text", "bash"],
        "idempotency.md" => ["bash"]
      }

      for {file, langs} <- expected do
        opened =
          Path.join(guides, file)
          |> File.read!()
          |> String.split("\n")
          |> Enum.filter(&String.starts_with?(&1, "```"))
          |> Enum.take_every(2)

        assert opened == Enum.map(langs, &("```" <> &1)), file
      end

      pages = ThamaniDawaWeb.Docs.Pages

      {:ok, status_fields} = pages.fetch(:status_fields)
      {:ok, rate_limits} = pages.fetch(:rate_limits)
      assert status_fields.html =~ ~s(<code class="language-json">)
      assert rate_limits.html =~ ~s(<code class="language-http">)
    end

    test "request-body JSON in the guides is fenced json-request" do
      for file <- ~w(orders-and-shipments manufacturer-workflow) do
        md = File.read!("priv/partner_docs/guides/#{file}.md")
        assert md =~ "```json-request\n", file
        refute md =~ "```json\n", file
      end
    end

    test "no guide has an untagged fence" do
      for path <- Path.wildcard("priv/partner_docs/guides/*.md") do
        opened =
          path
          |> File.read!()
          |> String.split("\n")
          |> Enum.filter(&String.starts_with?(&1, "```"))
          |> Enum.take_every(2)

        refute "```" in opened, path
      end
    end
  end
end
