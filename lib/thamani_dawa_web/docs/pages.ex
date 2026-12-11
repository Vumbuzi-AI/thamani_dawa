defmodule ThamaniDawaWeb.Docs.Pages do
  @moduledoc """
  The prose pages of the docs (Get started overview, Concepts and Guides),
  rendered at compile time.

  Most come from the Markdown guides in `priv/partner_docs/guides`, which also
  feed the docs MCP server, so the site and `get_page` stay in step. Status
  fields, Rate limits and Versioning have no guide file: they are built from
  R2's strings in `ThamaniDawaWeb.Docs.Strings`.
  """

  alias ThamaniDawa.PartnerDocs.Content
  alias ThamaniDawaWeb.Docs.{Markdown, Strings}

  # Nav page id => guide slug.
  @guides %{
    overview: "overview",
    authentication: "authentication",
    idempotency: "idempotency",
    jobs: "async-jobs",
    errors: "errors",
    orders_and_shipments: "orders-and-shipments",
    manufacturer_workflow: "manufacturer-workflow",
    bulk_import: "bulk-import"
  }

  @from_strings [:status_fields, :rate_limits, :versioning]

  @type t :: %{
          id: atom(),
          title: String.t(),
          lead: String.t() | nil,
          html: String.t(),
          toc: [Markdown.toc_entry()],
          source: String.t() | nil
        }

  @doc "The ids of every prose page."
  def ids, do: Map.keys(@guides) ++ @from_strings

  @doc "A page by nav id."
  @spec fetch(atom()) :: {:ok, t()} | :error
  def fetch(id) do
    case Map.fetch(pages(), id) do
      {:ok, page} -> {:ok, page}
      :error -> :error
    end
  end

  # Rendered on each request so the examples follow the configured host
  # (Content expands `{{TD_API_BASE}}` at runtime). MDEx renders these in well
  # under a millisecond.
  defp guide_pages do
    for {id, slug} <- @guides, into: %{} do
      {:ok, page} = Content.page(slug)
      [_title_line, rest] = String.split(page.body, "\n", parts: 2)
      {lead, body} = Markdown.split_lead(rest)
      rendered = Markdown.render(body)

      {id,
       %{
         id: id,
         title: page.title,
         lead: lead,
         html: rendered.html,
         toc: rendered.toc,
         source: slug
       }}
    end
  end

  defp pages, do: Map.merge(guide_pages(), string_pages())

  defp string_pages do
    for id <- @from_strings, into: %{} do
      rendered = id |> markdown_for() |> Markdown.render()

      {id,
       %{
         id: id,
         title: Strings.t("#{id}_title"),
         lead: Strings.t("#{id}_intro"),
         html: rendered.html,
         toc: rendered.toc,
         source: nil
       }}
    end
  end

  defp markdown_for(:status_fields) do
    t = &Strings.t/1

    values = fn field, names ->
      Enum.map_join(names, "\n", &"- `#{&1}`: #{t.("status_fields_#{field}_#{&1}")}")
    end

    """
    ## #{t.("status_fields_h2_allocation")}

    #{t.("status_fields_allocation_body")}

    #{values.("allocation", ~w(queued confirmed needs_review rejected))}

    ## #{t.("status_fields_h2_physical")}

    #{t.("status_fields_physical_body")}

    #{values.("physical", ~w(awaiting_dispatch dispatched cancelled))}

    ## #{t.("status_fields_h2_epcis")}

    #{t.("status_fields_epcis_body")}

    #{values.("epcis", ~w(not_started queued confirmed rejected unknown))}

    ## #{t.("status_fields_h2_together")}

    #{t.("status_fields_together_body")}

    #{code_block(t.("status_fields_together_code"), "json")}

    ## #{t.("status_fields_h2_actions")}

    - #{t.("status_fields_actions_1")}
    - #{t.("status_fields_actions_2")}
    - #{t.("status_fields_actions_3")}
    """
  end

  defp markdown_for(:rate_limits) do
    t = &Strings.t/1

    """
    ## #{t.("rate_limits_h2_write")}

    #{t.("rate_limits_write_body")}

    ## #{t.("rate_limits_h2_counts")}

    #{t.("rate_limits_counts_body")}

    ## #{t.("rate_limits_h2_429")}

    #{t.("rate_limits_429_body")}

    #{code_block(t.("rate_limits_429_code"), "http")}

    #{t.("rate_limits_429_note")}

    ## #{t.("rate_limits_h2_size")}

    #{t.("rate_limits_size_body")}

    ## #{t.("rate_limits_h2_mcp")}

    #{t.("rate_limits_mcp_body")}

    ## #{t.("rate_limits_h2_gs1")}

    #{t.("rate_limits_gs1_body")}
    """
  end

  defp markdown_for(:versioning) do
    t = &Strings.t/1

    """
    ## #{t.("versioning_h2_path")}

    #{t.("versioning_path_body")}

    ## #{t.("versioning_h2_additive")}

    #{t.("versioning_additive_body")}

    ## #{t.("versioning_h2_breaking")}

    #{t.("versioning_breaking_body")}

    ## #{t.("versioning_h2_planned")}

    #{t.("versioning_planned_body")}

    ## #{t.("versioning_h2_notice")}

    #{t.("versioning_notice_body")}
    """
  end

  # R2 writes code examples as comma-separated `code` spans; show them as one
  # block, one span per line.
  defp code_block(spans, language) do
    lines =
      for [_, code] <- Regex.scan(~r/`([^`]+)`/, spans) do
        code
      end

    lines =
      case Regex.run(~r/body `(.+)`\z/, spans) do
        [_, body] -> Enum.drop(lines, -1) ++ ["", body]
        nil -> lines
      end

    "```" <> language <> "\n" <> Enum.join(lines, "\n") <> "\n```"
  end
end
