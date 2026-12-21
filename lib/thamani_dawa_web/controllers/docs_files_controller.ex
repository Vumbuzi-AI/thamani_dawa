defmodule ThamaniDawaWeb.DocsFilesController do
  @moduledoc """
  The docs host's plain files (`/llms.txt`, `/sitemap.xml`, `/changelog.rss`,
  `/robots.txt`) and its 404 page. Every URL is built from
  `ThamaniDawaWeb.Hosts`, so each environment points at its own docs host.
  """

  use ThamaniDawaWeb, :controller

  alias ThamaniDawa.PartnerDocs.{Changelog, Groups}
  alias ThamaniDawaWeb.Docs.{Nav, Strings}
  alias ThamaniDawaWeb.Hosts

  @doc "Every HTML page on the docs host, as paths: home, built pages, reference."
  def page_paths do
    pages =
      for page <- Nav.pages(),
          page.built?,
          not String.contains?(page.path, "."),
          do: page.path

    ops = for group <- Groups.all(), op <- group.operations, do: Nav.operation_path(op.id)
    ["/"] ++ pages ++ ["/reference"] ++ ops
  end

  def llms_txt(conn, _params) do
    pages =
      for page <- Nav.pages(), page.built?, not String.contains?(page.path, ".") do
        "- [#{page.title}](#{Hosts.url(:docs, page.path)})"
      end

    groups =
      for group <- Groups.all() do
        ops =
          for op <- group.operations do
            status = if op.status == :planned, do: " (planned)", else: ""

            "- [#{op.id}](#{Hosts.url(:docs, Nav.operation_path(op.id))}): " <>
              "#{String.upcase(Atom.to_string(op.method))} #{op.path}#{status}"
          end

        Enum.join(["## #{group.title}", "", group.summary, "" | ops], "\n")
      end

    body =
      Enum.join(
        [
          "# Thamani Dawa Partner API",
          "",
          "> " <> Strings.t("home_hero_lead"),
          "",
          "- OpenAPI: #{Hosts.url(:docs, "/openapi.yaml")}",
          "- Docs MCP server: #{Hosts.url(:docs, "/mcp")}",
          "- API base URL: #{Hosts.url(:api, "/partner/v1")}",
          "- Sandbox base URL: #{Hosts.url(:sandbox_api, "/partner/v1")}",
          "",
          "## Pages",
          "" | pages
        ] ++ ["" | groups],
        "\n"
      ) <> "\n"

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, body)
  end

  def sitemap(conn, _params) do
    urls =
      for path <- page_paths() do
        "  <url><loc>#{xml(Hosts.url(:docs, path))}</loc></url>"
      end

    body =
      Enum.join(
        [
          ~s(<?xml version="1.0" encoding="UTF-8"?>),
          ~s(<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">)
        ] ++
          urls ++ ["</urlset>", ""],
        "\n"
      )

    conn
    |> put_resp_content_type("application/xml")
    |> send_resp(200, body)
  end

  def changelog_rss(conn, _params) do
    link = Hosts.url(:docs, "/changelog")

    items =
      for entry <- Changelog.released() do
        routes = for {label, rs} <- entry.changes, do: "#{label}: #{Enum.join(rs, ", ")}"

        """
            <item>
              <title>#{xml(item_title(entry))}</title>
              <link>#{xml(link)}</link>
              <guid isPermaLink="false">thamani-dawa-partner-api-#{Date.to_iso8601(entry.date)}</guid>
              <pubDate>#{rfc822(entry.date)}</pubDate>
              <description>#{xml(entry.summary <> " " <> Enum.join(routes, ". "))}</description>
            </item>
        """
      end

    body = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0">
      <channel>
        <title>#{xml(Strings.t("rss_title"))}</title>
        <link>#{xml(link)}</link>
        <description>#{xml(Strings.t("rss_description"))}</description>
    #{Enum.join(items)}  </channel>
    </rss>
    """

    conn
    |> put_resp_content_type("application/rss+xml")
    |> send_resp(200, body)
  end

  @doc "The docs host's robots.txt. Served by `ThamaniDawaWeb.Endpoint` before static files."
  def robots(conn) do
    body = "User-agent: *\nAllow: /\n\nSitemap: #{Hosts.url(:docs, "/sitemap.xml")}\n"

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, body)
    |> halt()
  end

  def not_found(conn, _params) do
    conn
    |> put_status(404)
    |> put_layout(false)
    |> put_view(html: ThamaniDawaWeb.DocsNotFoundHTML)
    |> render(:not_found, page_title: Strings.t("not_found_title"))
  end

  @doc """
  An RSS item title, from R2's `rss_item_title_pattern` ("{date}: {entry title}").
  Entries have no title of their own yet, so the version stands in for it.
  """
  def item_title(entry) do
    "rss_item_title_pattern"
    |> Strings.t()
    |> String.replace("{date}", Date.to_iso8601(entry.date))
    |> String.replace("{entry title}", Map.get(entry, :title) || entry.version)
  end

  defp xml(text),
    do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

  defp rfc822(date) do
    Calendar.strftime(DateTime.new!(date, ~T[00:00:00], "Etc/UTC"), "%a, %d %b %Y %H:%M:%S +0000")
  end
end

defmodule ThamaniDawaWeb.DocsNotFoundHTML do
  @moduledoc "The docs host's 404 page."
  use ThamaniDawaWeb, :html

  import ThamaniDawaWeb.DocsComponents

  alias ThamaniDawaWeb.Docs.{Nav, Strings}

  def not_found(assigns) do
    ~H"""
    <.docs_shell search?={false}>
      <section class="nf" id="docs-not-found">
        <span class="eyebrow">{Strings.t("not_found_code")}</span>
        <h1 class="h1">{Strings.t("not_found_title")}</h1>
        <p class="lead nf-l">{Strings.t("not_found_body")}</p>
        <div class="nf-links">
          <.link href="/" class="btn pri lg">{Strings.t("not_found_link_home")}</.link>
          <.link href={Nav.page!(:manufacturer_quickstart).path} class="btn sec lg">
            {Strings.t("not_found_link_quickstart")}
          </.link>
          <.link href="/reference" class="btn sec lg">{Strings.t("not_found_link_reference")}</.link>
          <.link href={Nav.page!(:changelog).path} class="btn sec lg">
            {Strings.t("not_found_link_changelog")}
          </.link>
        </div>
      </section>
    </.docs_shell>
    """
  end
end
