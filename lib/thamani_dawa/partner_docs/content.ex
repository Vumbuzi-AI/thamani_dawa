defmodule ThamaniDawa.PartnerDocs.Content do
  @moduledoc """
  The public Partner API documentation as pages: the guides under
  `priv/partner_docs/guides` and one generated reference page per operation in
  the published OpenAPI document.

  Pages are built at compile time. The docs MCP server serves them, and the docs
  site can render the same Markdown. Planned operations are labelled as such and
  have no code sample.
  """

  alias ThamaniDawa.PartnerDocs.Content.{Page, Reference}
  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawa.PartnerDocs.Spec.Operation

  @guides_dir Path.expand("../../../priv/partner_docs/guides", __DIR__)
  @guide_order ~w(overview authentication idempotency async-jobs errors orders-and-shipments manufacturer-workflow bulk-import webhooks connect-agents)

  @guide_files Path.wildcard(Path.join(@guides_dir, "*.md"))
  for file <- @guide_files, do: @external_resource(file)

  @doc false
  # Recompile when a guide is added or removed, not only when one changes.
  def __mix_recompile__?,
    do: Enum.sort(Path.wildcard(Path.join(@guides_dir, "*.md"))) != Enum.sort(@guide_files)

  @error_advice %{
    "malformed_input" =>
      "Send a JSON object with Content-Type: application/json, or text/csv for the CSV import.",
    "idempotency_key_required" =>
      "Send exactly one Idempotency-Key header of 1 to 128 printable ASCII characters on every POST that creates or changes data.",
    "unauthorized" =>
      "Check the Authorization: Bearer header. If the credential was revoked or replaced, use the new one.",
    "forbidden" =>
      "The integration lacks a grant this operation needs. Ask for the grant listed on the operation's reference page.",
    "not_found" =>
      "Check the ID and the site. IDs from another integration or site look the same as IDs that do not exist.",
    "method_not_allowed" =>
      "The path exists but not for this method. Use one of the methods in the Allow header.",
    "idempotency_conflict" =>
      "This Idempotency-Key was used for a different request. Reuse the key only with the identical payload, or send a new key for a new request.",
    "reference_conflict" =>
      "The external reference already identifies a different resource. Use a new reference, or read the existing resource with its lookup operation.",
    "state_conflict" =>
      "The resource is not in a state that allows this action. Read it, check its states, then decide whether to act.",
    "stock_conflict" =>
      "Reserved stock is no longer available, or an item is already reserved. Check stock and the items in the manifest before sending a new request.",
    "unsupported_media_type" =>
      "Send the CSV file itself as the request body with Content-Type: text/csv, not as a multipart form field.",
    "request_too_large" =>
      "Send fewer rows, entries, parcels or items per request and split the work across requests.",
    "validation_failed" =>
      "Read details.fields in the response. It maps each field path to a message. Fix those fields and send again.",
    "reporting_unbuildable" =>
      "The configured identifiers cannot produce the dispatch events. Contact support with the request_id.",
    "gs1_unconfigured" =>
      "Your organization has no GS1 member API key yet. An administrator adds it in the portal settings.",
    "allocation_in_progress" =>
      "GS1 labels are still being allocated. Poll the shipment and retry once allocation_state settles.",
    "receipt_rejected" =>
      "The goods receipt could not be posted. Read details.reason, fix the delivery or the SSCCs, then try again with a new Idempotency-Key.",
    "upstream_unavailable" => "GS1 could not be reached. Retry later with the same request.",
    "rate_limited" =>
      "Wait for the Retry-After interval, then retry with the same Idempotency-Key."
  }

  @guides (for slug <- @guide_order do
             body = File.read!(Path.join(@guides_dir, slug <> ".md"))
             ["# " <> title, after_title] = String.split(body, "\n", parts: 2)

             summary =
               after_title
               |> String.trim()
               |> String.split("\n\n", parts: 2)
               |> hd()
               |> String.replace("\n", " ")

             {slug, String.trim(title), summary, body}
           end)

  @reference_pages (for %Operation{} = op <- Spec.operations() do
                      %Page{
                        slug: "reference/" <> op.id,
                        title: Reference.title(op),
                        kind: :reference,
                        summary: Reference.summary(op),
                        body: Reference.markdown(op),
                        operation_id: op.id
                      }
                    end)

  @doc "Guide slugs in reading order."
  def guide_slugs, do: @guide_order

  @doc "Every page: guides first, then the operation references."
  @spec pages() :: [Page.t()]
  def pages, do: guide_pages() ++ Enum.map(@reference_pages, &%{&1 | body: expand(&1.body)})

  @doc "A page by slug, for example `idempotency` or `reference/createOrder`."
  @spec page(String.t()) :: {:ok, Page.t()} | :error
  def page(slug) when is_binary(slug) do
    case Enum.find(pages(), &(&1.slug == slug)) do
      nil -> :error
      page -> {:ok, page}
    end
  end

  def page(_slug), do: :error

  @doc "Slugs of all pages."
  def slugs, do: Enum.map(pages(), & &1.slug)

  @doc "Advice for an error code, or nil."
  def error_advice(code), do: @error_advice[code]

  @doc """
  The operations that can answer with this error code's HTTP status. Statuses,
  not codes, are what the contract records per operation, so a status shared by
  several codes (409) lists every operation that can return any of them.
  """
  def operations_for_status(status) do
    key = Integer.to_string(status)

    for %Operation{} = op <- Spec.operations(), Map.has_key?(op.responses, key), do: op.id
  end

  @doc """
  Ranked search over titles, slugs, summaries and bodies.

  Returns up to `limit` results as maps with `:slug`, `:title`, `:kind`,
  `:summary`, `:snippet` and `:score`. An empty or symbol-only query returns `[]`.
  """
  @spec search(String.t(), pos_integer()) :: [map()]
  def search(query, limit \\ 5) when is_binary(query) do
    terms = tokens(query)

    if terms == [] do
      []
    else
      pages()
      |> Enum.map(&{&1, score(&1, terms)})
      |> Enum.filter(fn {_page, score} -> score > 0 end)
      |> Enum.sort_by(fn {page, score} -> {-score, page.slug} end)
      |> Enum.take(limit)
      |> Enum.map(fn {page, score} ->
        %{
          slug: page.slug,
          title: page.title,
          kind: page.kind,
          summary: page.summary,
          snippet: snippet(page, terms),
          score: score
        }
      end)
    end
  end

  @doc "Lower-case word tokens. camelCase and snake_case are split, so `createOrder` matches `order`."
  def tokens(text) when is_binary(text) do
    ~r/[A-Z]+(?![a-z])|[A-Z]?[a-z][a-z0-9]*|[0-9]+/
    |> Regex.scan(text)
    |> List.flatten()
    |> Enum.map(&String.downcase/1)
    |> Enum.uniq()
  end

  defp score(page, terms) do
    title = MapSet.new(tokens(page.title))
    slug = MapSet.new(tokens(page.slug))
    summary = MapSet.new(tokens(page.summary))
    body = word_counts(page.body)

    Enum.sum(
      for term <- terms do
        match(title, term) * 5 + match(slug, term) * 4 + match(summary, term) * 3 +
          min(count(body, term), 5)
      end
    )
  end

  defp word_counts(text) do
    ~r/[A-Z]+(?![a-z])|[A-Z]?[a-z][a-z0-9]*|[0-9]+/
    |> Regex.scan(text)
    |> List.flatten()
    |> Enum.frequencies_by(&String.downcase/1)
  end

  # Exact word occurrences, or the occurrences of words that start with a term of
  # three letters or more.
  defp count(counts, term) do
    case Map.fetch(counts, term) do
      {:ok, n} ->
        n

      :error when byte_size(term) >= 3 ->
        for({word, n} <- counts, String.starts_with?(word, term), reduce: 0, do: (acc -> acc + n))

      :error ->
        0
    end
  end

  # 1 for an exact word, 1 for a prefix of three or more letters, else 0.
  defp match(set, term) do
    cond do
      MapSet.member?(set, term) -> 1
      byte_size(term) >= 3 and Enum.any?(set, &String.starts_with?(&1, term)) -> 1
      true -> 0
    end
  end

  defp snippet(page, terms) do
    line =
      page.body
      |> String.split("\n")
      |> Enum.reject(
        &(&1 == "" or String.starts_with?(&1, "#") or String.starts_with?(&1, "```"))
      )
      |> Enum.find(fn line -> Enum.any?(terms, &(&1 in tokens(line))) end)

    (line || page.summary) |> String.trim() |> String.slice(0, 240)
  end

  defp guide_pages do
    for {slug, title, summary, body} <- @guides,
        do: %Page{slug: slug, title: title, kind: :guide, summary: summary, body: expand(body)}
  end

  # Guides write `{{TD_API_BASE}}` where a request needs the API base URL, so
  # examples follow the configured host (`ThamaniDawaWeb.Hosts`) at runtime.
  defp expand(body),
    do:
      String.replace(body, "{{TD_API_BASE}}", ThamaniDawa.PartnerDocs.Samples.default_base_url())
end
