defmodule ThamaniDawaWeb.Docs.UsabilityRoundTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.ConnTest

  alias ThamaniDawaWeb.Hosts

  # Bau's usability round, 9 December 2026 (Doop LQFIZlhE35): calmer type scale, two-column
  # layout with code inline, deletions, API card CTA, copy tooltip.

  setup do
    original = Application.fetch_env!(:thamani_dawa, Hosts)

    Application.put_env(:thamani_dawa, Hosts,
      app: "localhost",
      docs: "docs.localhost",
      api: "api.localhost",
      sandbox_api: "sandbox-api.localhost",
      redirect_developers: false
    )

    on_exit(fn -> Application.put_env(:thamani_dawa, Hosts, original) end)
    {:ok, conn: Map.put(build_conn(), :host, "docs.localhost")}
  end

  defp doc(conn, path), do: conn |> get(path) |> html_response(200) |> LazyHTML.from_document()
  defp count(doc, selector), do: doc |> LazyHTML.query(selector) |> Enum.count()

  defp position(html, needle), do: html |> :binary.match(needle) |> elem(0)

  @css File.read!("assets/css/docs.css")
  @js File.read!("assets/js/docs.js")

  describe "layout" do
    test "no right rail on any docs page, and no sequence bar or numbers", %{conn: conn} do
      paths =
        ["/", "/quickstart/manufacturer", "/quickstart/distributor", "/reference/createShipment"] ++
          [
            "/webhooks",
            "/mcp-server",
            "/sandbox",
            "/changelog",
            "/authentication",
            "/guides/bulk-import"
          ]

      for path <- paths do
        doc = doc(conn, path)
        assert count(doc, "aside.rail") == 0, "rail on #{path}"
        assert count(doc, ".seqbar, .ticks") == 0, "sequence bar on #{path}"
        assert count(doc, ".side .gt .n") == 0, "sidebar numbers on #{path}"
        assert count(doc, "#docs-menu .pg .n") == 0, "menu numbers on #{path}"
        assert count(doc, ".qs-n") == 0, "step numbers on #{path}"
      end
    end

    test "quickstart steps carry their code inline", %{conn: conn} do
      doc = doc(conn, "/quickstart/manufacturer")
      assert count(doc, "li.qs-step") == 8
      assert count(doc, "li.qs-step > .codegrp > .cp") >= 8
      assert count(doc, "li.qs-step > .codegrp #qs-sample-7") == 1
    end

    test "reference code group sits under the intro, before the first section", %{conn: conn} do
      html = conn |> get("/reference/createShipment") |> html_response(200)
      assert position(html, ~s(class="codegrp")) < position(html, ~s(id="ref-headers"))
      assert html =~ ~s(id="try-sandbox")
    end

    test "webhooks, MCP and sandbox put the code group before the first section", %{conn: conn} do
      for {path, first} <- [
            {"/webhooks", ~s(id="events")},
            {"/mcp-server", ~s(id="server-urls")},
            {"/sandbox", ~s(id="base-urls")}
          ] do
        html = conn |> get(path) |> html_response(200)
        assert position(html, ~s(class="codegrp")) < position(html, first), path
        assert position(html, ~s(class="toc")) > position(html, ~s(class="codegrp")), path
      end
    end

    test "the footer has no llms.txt line, in any page", %{conn: conn} do
      doc = doc(conn, "/quickstart/manufacturer")
      refute doc |> LazyHTML.query(".ft-b") |> LazyHTML.text() =~ "llms.txt"
    end
  end

  describe "copy button" do
    test "has the copy and check icons and an aria-live Copied tooltip", %{conn: conn} do
      doc = doc(conn, "/reference/createShipment")

      assert count(doc, ".cp .cbtn .ic-copy") >= 1
      assert count(doc, ".cp .cbtn .ic-check") >= 1

      assert doc |> LazyHTML.query(".cp .cbtn .tip") |> LazyHTML.attribute("aria-live") |> hd() ==
               "polite"

      assert doc |> LazyHTML.query(".cp .cbtn .tip") |> Enum.at(0) |> LazyHTML.text() == "Copied"
    end

    test "the script shows it for 1.5 seconds with a copied class" do
      assert @js =~ ~s|classList.add("copied")|
      assert @js =~ "1500"
      refute @js =~ "is-copied"
    end
  end

  describe "stylesheet" do
    test "type scale (desktop and mobile)" do
      for rule <- [
            "h1.h1{font:500 26px/32px var(--font-sans);letter-spacing:-0.6px",
            "h1.h1.display{font-size:30px;line-height:38px;letter-spacing:-0.7px}",
            "h2.h2{font:500 20px/28px var(--font-sans);letter-spacing:-0.4px",
            "h3.h3{font:500 17px/24px var(--font-sans);letter-spacing:-0.3px",
            ".lead{font:400 16px/24px var(--font-sans)",
            ".p{font:400 15px/24px var(--font-sans)",
            "pre.code{margin:0;padding:16px 16px 18px;font-size:13px;line-height:20px;",
            "h1.h1,h1.h1.display{font-size:24px;line-height:30px;letter-spacing:-0.5px}",
            "h2.h2,.md h2{font-size:19px;line-height:26px;letter-spacing:-0.3px}",
            "h3.h3,.md h3{font-size:16px;line-height:24px;letter-spacing:-0.2px}"
          ] do
        assert @css =~ rule, rule
      end
    end

    test "container: 1440 column without side lines, 256 sidebar, 72px article, 1040 content" do
      assert @css =~
               ".col{width:100%;max-width:1440px;margin:0 auto;min-height:100vh;position:relative;"

      refute @css =~ ~r/\.col\{[^}]*border-(left|right)/
      assert @css =~ ".dbody{display:grid;grid-template-columns:256px minmax(0,1fr)"
      assert @css =~ ".art{padding:48px 72px 96px;min-width:0}"
      assert @css =~ ".art>*{max-width:1040px}"
      assert @css =~ ".art .ah,.dsec .p,.art>.p{max-width:720px}"
      assert @css =~ ".art{padding:48px 40px 96px}"
      assert @css =~ ".dbody .art{padding:40px 32px 64px}"
      assert @css =~ ".dbody .art{padding:32px 20px 48px}"
    end

    test "copy tooltip and card CTA rules" do
      assert @css =~ ".cbtn .tip{position:absolute;left:50%;bottom:calc(100% + 6px)"
      assert @css =~ "transition:opacity .15s ease-out,transform .15s ease-out"
      assert @css =~ ".cbtn.copied .tip{opacity:1;transform:translate(-50%,0)}"
      assert @css =~ ".cp-h{position:relative;z-index:2}"
      assert @css =~ ".icard:hover .cta svg{transform:translateX(2px)}"

      assert @css =~
               ":root[data-theme=\"dark\"] .icard:hover{background:var(--color-td-accent-tint)}"
    end

    test "the removed rules are gone" do
      for gone <- [".seqbar", ".ticks", ".rail{", ".rail-in", ".has-rail", ".qs-n", ".ref-card"] do
        refute @css =~ gone, gone
      end
    end
  end

  describe "Bau review fixes" do
    test "the inline-code chip never applies inside a code block" do
      assert @css =~ "pre code,pre code *{background:none;padding:0;border:0;border-radius:0}"
    end

    test "curl bodies indent their keys 2 spaces past -d and line the closing brace up with it" do
      {:ok, curl} = ThamaniDawa.PartnerDocs.Samples.generate("createSerialBatch", :curl)

      assert curl =~ "\n  -d '{\n    \"expiry_date\""
      assert String.ends_with?(curl, "\n  }'\n")

      body =
        curl
        |> String.split("\n  -d '")
        |> Enum.at(1)
        |> String.trim_trailing("'\n")

      assert {:ok, %{"gtin" => _}} = Jason.decode(body)
    end
  end
end
