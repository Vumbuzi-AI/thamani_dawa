defmodule ThamaniDawaWeb.Docs.ThemeTest do
  use ThamaniDawaWeb.ConnCase, async: false

  import Phoenix.ConnTest

  alias ThamaniDawaWeb.Docs.Strings
  alias ThamaniDawaWeb.Hosts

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

  defp page(conn, path), do: conn |> get(path) |> html_response(200)
  defp doc(html), do: LazyHTML.from_document(html)

  defp attr_values(doc, selector, name),
    do: doc |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  describe "theme script" do
    test "is in the head before the stylesheet, on its own storage key", %{conn: conn} do
      html = page(conn, "/")
      assert html =~ ~s("phx:theme")
      assert html =~ "phx:set-theme"
      assert html =~ "removeAttribute(\"data-theme\")"
      assert html =~ ~s(<meta name="color-scheme" content="light dark")

      {script_at, _} = :binary.match(html, "phx:set-theme")
      {css_at, _} = :binary.match(html, "/assets/docs/docs.css")
      assert script_at < css_at
    end

    test "every docs page carries it", %{conn: conn} do
      paths =
        ThamaniDawaWeb.Docs.Nav.pages()
        |> Enum.map(& &1.path)
        |> Enum.reject(&(Path.extname(&1) != ""))

      for path <- ["/" | paths] do
        html = conn |> get(path) |> html_response(200)
        assert html =~ "phx:set-theme", "#{path} has no theme script"
      end
    end
  end

  describe "theme control" do
    test "renders System, Light, Dark with the deck's labels in the top bar", %{conn: conn} do
      doc = doc(page(conn, "/"))

      assert attr_values(doc, ".tb-r .seg.thm", "aria-label") == [Strings.t("theme_switch_label")]
      assert attr_values(doc, ".tb-r .seg.thm", "role") == ["group"]
      assert attr_values(doc, ".tb-r .seg.thm button", "data-phx-theme") == ~w(system light dark)

      assert attr_values(doc, ".tb-r .seg.thm button", "aria-label") ==
               ["System", "Light", "Dark"]

      assert Strings.t("theme_switch_label") == "Appearance"
    end

    test "sits between Search and Log in", %{conn: conn} do
      html = page(conn, "/")
      {search, _} = :binary.match(html, "class=\"srch\"")
      {control, _} = :binary.match(html, "seg thm")
      {login, _} = :binary.match(html, "tb-login")
      assert search < control and control < login
    end

    test "uses the Desktop, Sun and Moon icons", %{conn: conn} do
      doc = doc(page(conn, "/"))
      svgs = doc |> LazyHTML.query(".tb-r .seg.thm button svg") |> Enum.count()
      assert svgs == 3
    end
  end

  describe "mobile menu sheet" do
    test "is a labelled modal dialog with a close button and Escape", %{conn: conn} do
      doc = doc(page(conn, "/"))

      assert attr_values(doc, "#docs-menu", "role") == ["dialog"]
      assert attr_values(doc, "#docs-menu", "aria-modal") == ["true"]
      assert attr_values(doc, "#docs-menu", "phx-key") == ["Escape"]
      assert attr_values(doc, "#docs-menu-close", "aria-label") == ["Close menu"]
      assert Strings.t("mobile_menu_close") == "Close menu"
      assert attr_values(doc, "button[aria-controls=docs-menu]", "aria-label") != []
    end

    test "has the labelled theme control above Log in, in the footer", %{conn: conn} do
      doc = doc(page(conn, "/"))

      assert attr_values(doc, "#docs-menu .mm-f .seg.thm-m", "aria-label") == ["Appearance"]

      texts =
        doc
        |> LazyHTML.query("#docs-menu .mm-f .seg.thm-m button")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert texts == ["System", "Light", "Dark"]
      assert attr_values(doc, "#docs-menu .mm-f a.mm-login", "href") != []
    end

    test "lists the three top links and marks Developers current", %{conn: conn} do
      doc = doc(page(conn, "/"))

      rows =
        doc
        |> LazyHTML.query("#docs-menu .mm-top")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert rows == ["Manufacturers", "Distributors", "Developers"]
      assert attr_values(doc, "#docs-menu .mm-top[aria-current=page]", "class") == ["mm-top on"]
    end
  end

  describe "Compliance" do
    test "is not in the top bar or the mobile menu", %{conn: conn} do
      doc = doc(page(conn, "/"))

      for selector <- [".hn a", "#docs-menu .mm-top"] do
        texts = doc |> LazyHTML.query(selector) |> Enum.map(&LazyHTML.text/1)
        refute Enum.any?(texts, &(&1 =~ "Compliance")), "Compliance in #{selector}"
      end

      refute Enum.any?(ThamaniDawaWeb.Docs.Nav.top_links(), &(&1.label =~ "Compliance"))
    end
  end

  describe "client logos" do
    test "logos that are dark on light get a dark-theme twin", %{conn: conn} do
      html = page(conn, "/")
      assert html =~ "cursor_dark.svg"
      assert html =~ ~s(class="lg-l lg-has-dark")

      for file <- ~w(cursor_dark codex_dark grok-dark openai_dark) do
        assert File.exists?("priv/static/images/docs/clients/#{file}.svg")
      end
    end
  end

  describe "stylesheet" do
    @css File.read!("assets/css/docs.css")

    test "has the dark palette for an explicit choice and for System" do
      assert @css =~ ~s(:root[data-theme="dark"])
      assert @css =~ ~s|@media (prefers-color-scheme: dark)|
      assert @css =~ ~s|:root:not([data-theme="light"])|

      for {name, value} <- [
            {"--color-td-canvas", "#121413"},
            {"--color-td-accent", "#D3FA99"},
            {"--color-td-on-danger", "#121413"},
            {"--code-pu", "#8A8D89"},
            {"--code-c", "#8A8D89"}
          ] do
        assert @css =~ "#{name}:#{value}"
      end
    end

    test "has no hard-coded colour outside the token blocks" do
      outside =
        @css
        |> String.split("/* docs dark theme", parts: 2)
        |> hd()
        |> String.replace(~r/:root\{.*?\n\}\n/s, "")

      assert Regex.scan(~r/#[0-9A-Fa-f]{3,8}\b|rgba?\(/, outside) == []
    end
  end

  test "keyboard focus ring: 1px, offset 2px, themed through --color-td-focus-ring" do
    assert @css =~
             ":focus-visible{outline:1px solid var(--color-td-focus-ring);outline-offset:2px}"

    assert @css =~ "--color-td-focus-ring:#1C3A13;"
    assert length(Regex.scan(~r/--color-td-focus-ring:#D3FA99;/, @css)) == 2
  end

  # Bau, 9 December 2026: the Cmd-K input is the only element allowed to drop the ring.
  @cmdk_exception ".ck-in:focus-visible{outline:none}"

  test "nothing removes the focus outline except the Cmd-K input, or draws it on plain :focus" do
    without_exception = String.replace(@css, @cmdk_exception, "")
    refute without_exception =~ ~r/outline:\s*(0|none)/
    refute @css =~ ~r/:focus\s*\{[^}]*outline/
  end

  test "the Cmd-K input has no focus ring, and the shared ring rule comes before it" do
    assert @css =~ @cmdk_exception
    assert length(Regex.scan(~r/\.ck-in:focus-visible/, @css)) == 1

    {ring_at, _} =
      :binary.match(@css, ":focus-visible{outline:1px solid var(--color-td-focus-ring)")

    {exception_at, _} = :binary.match(@css, @cmdk_exception)
    assert ring_at < exception_at
  end

  test "the selected theme option uses an inset shadow, not an outline" do
    refute @css =~ ~r/\.seg [^{]*\{[^}]*outline/
    refute @css =~ ~r/\.seg button\.on\{[^}]*outline/
  end

  test "the Cmd-K backdrop is black at 55% in dark" do
    assert length(Regex.scan(~r/--color-td-scrim:rgba\(0,0,0,0\.55\);/, @css)) == 2
    assert @css =~ ".ck-scrim{position:fixed;inset:0;z-index:50;background:var(--color-td-scrim)"
  end
end
