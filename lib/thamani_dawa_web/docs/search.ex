defmodule ThamaniDawaWeb.Docs.Search do
  @moduledoc """
  The index behind the docs Cmd-K search.

  It covers the docs pages (`ThamaniDawaWeb.Docs.Nav`), one reference page per
  operation in `ThamaniDawa.PartnerDocs.Spec`, the webhook event types and the
  docs MCP tools. Guide bodies are scored with `ThamaniDawa.PartnerDocs.Content`,
  the same search the docs MCP `search_docs` tool runs, so the site and the MCP
  server rank a guide the same way.

  `search/2` returns result groups in display order. Each result carries its
  title as segments (`{text, matched?}`) so the matched part can be bold.
  """

  alias ThamaniDawa.PartnerDocs.{Content, Groups, Spec}
  alias ThamaniDawa.PartnerDocs.Spec.Operation
  alias ThamaniDawa.Partners.Webhooks
  alias ThamaniDawaWeb.Docs.{Nav, Strings}
  alias ThamaniDawaWeb.Hosts

  @filters [:all, :pages, :api]
  @per_group 5
  @max_query 100

  # Guide slugs (priv/partner_docs/guides) that back a docs page.
  @guide_pages %{
    "overview" => :overview,
    "authentication" => :authentication,
    "idempotency" => :idempotency,
    "async-jobs" => :jobs,
    "errors" => :errors,
    "orders-and-shipments" => :orders_and_shipments,
    "manufacturer-workflow" => :manufacturer_workflow,
    "bulk-import" => :bulk_import,
    "webhooks" => :webhooks,
    "connect-agents" => :mcp_server
  }

  @docs_tools ~w(search_docs get_page list_operations get_operation get_schema generate_sample explain_error)

  @type result :: %{
          id: String.t(),
          group: :pages | :operations | :webhooks | :mcp,
          icon: String.t(),
          title: String.t(),
          segments: [{String.t(), boolean()}],
          meta: String.t(),
          href: String.t(),
          status: :live | :planned | nil,
          score: number()
        }

  @doc "The filters, in Tab order."
  def filters, do: @filters

  @doc "The filter after `filter`, wrapping round (Tab in the search dialog)."
  def next_filter(filter) do
    index = Enum.find_index(@filters, &(&1 == filter)) || 0
    Enum.at(@filters, rem(index + 1, length(@filters)))
  end

  @doc """
  Searches the index. Returns `[{group, [result]}]` in display order, with at
  most #{@per_group} results a group. A blank query returns `[]`.
  """
  @spec search(String.t(), :all | :pages | :api) :: [{atom(), [result()]}]
  def search(query, filter \\ :all) when is_binary(query) and filter in @filters do
    query = query |> String.trim() |> String.slice(0, @max_query)
    terms = Content.tokens(query)

    if terms == [] do
      []
    else
      body_scores = body_scores(query)

      entries(query)
      |> Enum.filter(&in_filter?(&1, filter))
      |> Enum.map(&Map.put(&1, :score, score(&1, terms, body_scores)))
      |> Enum.filter(&(&1.score > 0))
      |> dedupe_by_href()
      |> Enum.sort_by(&{-&1.score, &1.title})
      |> Enum.map(&Map.put(&1, :segments, highlight(&1.title, terms)))
      |> Enum.group_by(& &1.group)
      |> then(fn groups ->
        for group <- [:pages, :operations, :webhooks, :mcp],
            results = Map.get(groups, group, []),
            results != [],
            do: {group, Enum.take(results, @per_group)}
      end)
      |> add_search_docs(query, filter)
      |> Enum.reject(fn {group, _results} -> group == :mcp and not Nav.ai_mcp_visible?() end)
    end
  end

  @doc "The heading of a result group."
  def group_label(:pages), do: Strings.t("search_group_pages")
  def group_label(:operations), do: Strings.t("search_group_operations")
  def group_label(:webhooks), do: Strings.t("search_group_webhooks")
  def group_label(:mcp), do: Strings.t("search_group_mcp")

  @doc """
  Splits `text` into `{part, matched?}` segments, marking every case-insensitive
  occurrence of a term (longest terms first, no overlaps).
  """
  def highlight(text, terms) do
    lower = String.downcase(text)

    # Offsets are byte offsets into the lowercased text, so they only line up
    # with `text` when lowercasing kept every byte length.
    if byte_size(lower) != byte_size(text),
      do: [{text, false}],
      else: do_highlight(text, lower, terms)
  end

  defp do_highlight(text, lower, terms) do
    ranges =
      terms
      |> Enum.sort_by(&(-String.length(&1)))
      |> Enum.flat_map(fn term ->
        :binary.matches(lower, term) |> Enum.map(fn {start, len} -> {start, start + len} end)
      end)
      |> Enum.sort()
      |> Enum.reduce([], fn
        {s, _e}, [{_ps, pe} | _] = acc when s < pe -> acc
        range, acc -> [range | acc]
      end)
      |> Enum.reverse()

    {segments, last} =
      Enum.reduce(ranges, {[], 0}, fn {s, e}, {acc, pos} ->
        before = binary_part(text, pos, s - pos)
        hit = binary_part(text, s, e - s)
        {acc ++ Enum.reject([{before, false}, {hit, true}], &(elem(&1, 0) == "")), e}
      end)

    tail = binary_part(text, last, byte_size(text) - last)
    if tail == "", do: segments, else: segments ++ [{tail, false}]
  end

  # --- index -----------------------------------------------------------------

  defp entries(_query) do
    page_entries() ++
      reference_entries() ++ operation_entries() ++ webhook_entries() ++ mcp_entries()
  end

  defp page_entries do
    for page <- Nav.visible_pages() do
      %{
        id: "page:#{page.id}",
        group: :pages,
        icon: "file-text",
        title: page.title,
        meta: Nav.section_label(page.section),
        href: page.path,
        status: nil,
        keywords: page.keywords,
        guide: page.id
      }
    end
  end

  defp reference_entries do
    for %Operation{} = op <- Spec.operations() do
      %{
        id: "ref:#{op.id}",
        group: :pages,
        icon: "file-text",
        title: op.summary || op.id,
        meta: "#{Strings.t("nav_api_reference")} · #{method(op)} #{op.path}",
        href: Nav.operation_path(op.id),
        status: op.status,
        keywords: op.id,
        guide: nil
      }
    end
  end

  defp operation_entries do
    for %Operation{} = op <- Spec.operations() do
      group =
        case Groups.for_operation(op.id) do
          {:ok, group} -> group.title
          :error -> ""
        end

      %{
        id: "op:#{op.id}",
        group: :operations,
        icon: "code",
        title: "#{method(op)} #{op.path}",
        meta: group,
        href: Nav.operation_path(op.id),
        status: op.status,
        keywords: "#{op.id} #{op.summary}",
        guide: nil
      }
    end
  end

  defp webhook_entries do
    for type <- Webhooks.event_types() do
      %{
        id: "webhook:#{type}",
        group: :webhooks,
        icon: "webhooks-logo",
        title: type,
        meta: Strings.t("search_meta_event_type"),
        href: Nav.page!(:webhooks).path <> "#event-" <> String.replace(type, ".", "-"),
        status: nil,
        keywords: "webhook event",
        guide: nil
      }
    end
  end

  defp mcp_entries do
    for tool <- @docs_tools do
      %{
        id: "mcp:#{tool}",
        group: :mcp,
        icon: "plugs-connected",
        title: tool,
        meta: docs_mcp_host(),
        href: Nav.page!(:mcp_server).path <> "#tools",
        status: nil,
        keywords: "mcp tool",
        guide: nil
      }
    end
  end

  # The design ends every search with the docs MCP call that runs the same query.
  defp add_search_docs([], _query, _filter), do: []

  defp add_search_docs(groups, query, filter) when filter == :all do
    entry = %{
      id: "mcp:search_docs:query",
      group: :mcp,
      icon: "plugs-connected",
      title: ~s|search_docs("#{query}")|,
      segments: [{~s|search_docs("#{query}")|, false}],
      meta: docs_mcp_host(),
      href: Nav.page!(:mcp_server).path <> "#tools",
      status: nil,
      score: 0
    }

    case List.keyfind(groups, :mcp, 0) do
      nil -> groups ++ [{:mcp, [entry]}]
      {:mcp, results} -> List.keyreplace(groups, :mcp, 0, {:mcp, results ++ [entry]})
    end
  end

  defp add_search_docs(groups, _query, _filter), do: groups

  defp docs_mcp_host, do: :docs |> Hosts.url("/mcp") |> String.replace(~r{^https?://}, "")

  defp in_filter?(_entry, :all), do: true
  defp in_filter?(%{group: :pages}, :pages), do: true
  defp in_filter?(%{group: group}, :api), do: group in [:operations, :webhooks]
  defp in_filter?(_entry, _filter), do: false

  # --- scoring ---------------------------------------------------------------

  defp body_scores(query) do
    for result <- Content.search(query, 50),
        page = @guide_pages[result.slug],
        into: %{},
        do: {page, result.score}
  end

  defp score(entry, terms, body_scores) do
    title = String.downcase(entry.title)
    title_tokens = Content.tokens(entry.title)
    meta = String.downcase(entry.meta)
    keywords = Content.tokens(entry.keywords || "")

    term_score =
      Enum.sum(
        for term <- terms do
          cond do
            Enum.any?(title_tokens, &String.starts_with?(&1, term)) -> 10
            String.contains?(title, term) -> 6
            String.contains?(meta, term) -> 3
            Enum.any?(keywords, &String.starts_with?(&1, term)) -> 2
            true -> 0
          end
        end
      )

    all_terms? = Enum.all?(terms, &(String.contains?(title, &1) or String.contains?(meta, &1)))
    bonus = if all_terms? and length(terms) > 1, do: 5, else: 0

    term_score + bonus + Map.get(body_scores, entry.guide, 0) / 2
  end

  # Within a group, entries that open the same page collapse to the best match.
  # A reference page (Pages) and its operation (Operations) both stay, as in
  # the design.
  defp dedupe_by_href(entries) do
    entries
    |> Enum.group_by(&{&1.group, &1.href})
    |> Enum.map(fn {_href, list} -> Enum.max_by(list, & &1.score) end)
  end

  defp method(%Operation{method: method}), do: method |> Atom.to_string() |> String.upcase()
end
