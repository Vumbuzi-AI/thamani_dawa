defmodule ThamaniDawa.PartnerDocs.Samples do
  @moduledoc """
  Request code samples for the published Partner API operations, generated from
  `ThamaniDawa.PartnerDocs.Spec` so they cannot drift from the contract.

  Languages: cURL, Python (`requests`), Node.js (built-in `fetch`, Node 18+) and
  Java (`java.net.http`, JDK 17+ text blocks). Each sample reads the key from
  `TD_API_KEY`, and every call that needs one gets a freshly generated `Idempotency-Key`.

  `generate/3` builds one sample. `variants/1` lists every sample worth showing
  for an operation: one per named request example and one per request media type.
  """

  alias ThamaniDawa.PartnerDocs.Samples.{Curl, Java, Node, Python}
  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawa.PartnerDocs.Spec.Operation

  @languages [:curl, :python, :node, :java]
  @json "application/json"
  # Used when an operation has several named examples and none was asked for.
  @preferred_examples ["distributor", "shipper"]

  defmodule Request do
    @moduledoc "A language-neutral description of one HTTP call."
    @enforce_keys [:operation_id, :method, :url]
    defstruct [:operation_id, :method, :url, query: [], idempotent?: false, body: nil]

    @type body :: nil | {:json, term()} | {:csv, String.t()}
    @type t :: %__MODULE__{
            operation_id: String.t(),
            method: :get | :post | :patch | :delete,
            url: String.t(),
            query: [{String.t(), String.t()}],
            idempotent?: boolean(),
            body: body()
          }
  end

  @type language :: :curl | :python | :node | :java

  @doc "The supported languages."
  def languages, do: @languages

  @doc "The base URL used when none is given: the configured API host (`ThamaniDawaWeb.Hosts`)."
  def default_base_url, do: ThamaniDawaWeb.Hosts.url(:api, "/partner/v1")

  @doc "File extension for a language's sample."
  def extension(:curl), do: "sh"
  def extension(:python), do: "py"
  def extension(:node), do: "mjs"
  def extension(:java), do: "java"

  @doc "Human name of a language."
  def label(:curl), do: "cURL"
  def label(:python), do: "Python"
  def label(:node), do: "Node.js"
  def label(:java), do: "Java"

  @doc """
  Parses a language name such as `"python"`. Returns `:error` for anything
  unsupported, so callers never create atoms from user input.
  """
  @spec parse_language(term()) :: {:ok, language()} | :error
  def parse_language(name) when is_binary(name) do
    case Enum.find(@languages, &(Atom.to_string(&1) == String.downcase(name))) do
      nil -> :error
      language -> {:ok, language}
    end
  end

  def parse_language(name) when name in @languages, do: {:ok, name}
  def parse_language(_name), do: :error

  @doc """
  Generates a sample.

  Options:

    * `:base_url` - API base URL (default: the configured API host, see `default_base_url/0`)
    * `:media` - request media type (default `application/json`)
    * `:example` - name of a named request example (operations with several)
  """
  @spec generate(Operation.t() | String.t(), language(), keyword()) ::
          {:ok, String.t()} | {:error, String.t()}
  def generate(operation, language, opts \\ [])

  def generate(operation_id, language, opts) when is_binary(operation_id) do
    case Spec.operation(operation_id) do
      {:ok, operation} -> generate(operation, language, opts)
      :error -> {:error, "Unknown operation #{inspect(operation_id)}."}
    end
  end

  def generate(%Operation{status: :planned} = operation, _language, _opts),
    do: {:error, "#{operation.id} is planned and not available yet, so it has no sample."}

  def generate(%Operation{} = operation, language, opts) when language in @languages do
    with {:ok, request} <- request(operation, opts) do
      {:ok, render(language, request, operation)}
    end
  end

  def generate(%Operation{}, language, _opts),
    do: {:error, "Unsupported language #{inspect(language)}."}

  @doc """
  Every sample variant of an operation as `{variant, opts}`. `variant` is `nil`
  for the default sample, otherwise the example name or `"csv"`.
  """
  @spec variants(Operation.t()) :: [{String.t() | nil, keyword()}]
  def variants(%Operation{request_body: nil}), do: [{nil, []}]

  def variants(%Operation{request_body: %{"content" => content}}) do
    content
    |> Enum.sort_by(fn {media, _} -> media != @json end)
    |> Enum.flat_map(fn {media, body} -> media_variants(media, body) end)
  end

  defp media_variants(@json, %{"examples" => examples}) do
    for name <- examples |> Map.keys() |> Enum.sort(),
        do: {name, example: name}
  end

  defp media_variants(@json, _body), do: [{nil, []}]
  defp media_variants("text/csv", _body), do: [{"csv", media: "text/csv"}]
  defp media_variants(_media, _body), do: []

  @doc "The example used when several are available and none was requested."
  def default_example(%{"examples" => examples}) do
    names = Map.keys(examples)
    Enum.find(@preferred_examples, &(&1 in names)) || names |> Enum.sort() |> List.first()
  end

  def default_example(_body), do: nil

  @doc false
  @spec request(Operation.t(), keyword()) :: {:ok, Request.t()} | {:error, String.t()}
  def request(%Operation{} = op, opts) do
    base_url =
      opts |> Keyword.get_lazy(:base_url, &default_base_url/0) |> String.trim_trailing("/")

    media = Keyword.get(opts, :media, @json)

    with {:ok, body} <- body(op, media, opts[:example]) do
      path_values =
        for %{"in" => "path", "name" => name} = param <- op.parameters,
            into: %{},
            do: {name, param["example"] || name}

      {:ok,
       %Request{
         operation_id: op.id,
         method: op.method,
         url: base_url <> Operation.path_with(op, path_values),
         query: query(op, media),
         idempotent?: op.idempotent?,
         body: body
       }}
    end
  end

  # Required query parameters always, and optional ones marked x-sample; for
  # a non-JSON body (CSV import) every query parameter with an example,
  # because the options travel in the query.
  defp query(op, media) do
    for %{"in" => "query", "example" => example} = param <- op.parameters,
        param["required"] == true or param["x-sample"] == true or media != @json,
        do: {param["name"], to_string(example)}
  end

  defp body(%Operation{request_body: nil}, _media, _example), do: {:ok, nil}

  defp body(%Operation{request_body: %{"content" => content}} = op, media, example) do
    case content[media] do
      nil ->
        {:error,
         "#{op.id} has no #{media} request body. Available: #{Enum.join(Map.keys(content), ", ")}."}

      %{"examples" => examples} ->
        name = example || default_example(%{"examples" => examples})

        case examples[name] do
          nil ->
            {:error,
             "#{op.id} has no example #{inspect(name)}. Available: #{examples |> Map.keys() |> Enum.sort() |> Enum.join(", ")}."}

          %{"value" => value} ->
            {:ok, {:json, value}}
        end

      %{"example" => csv} when is_binary(csv) and media != @json ->
        {:ok, {:csv, csv}}

      %{"example" => value} ->
        {:ok, {:json, value}}
    end
  end

  defp render(:curl, request, _op), do: Curl.render(request)
  defp render(:python, request, _op), do: Python.render(request)
  defp render(:node, request, _op), do: Node.render(request)
  defp render(:java, request, _op), do: Java.render(request)

  @doc false
  def query_string([]), do: ""
  def query_string(query), do: "?" <> URI.encode_query(query)

  @doc false
  def csv_file, do: "manifest.csv"
end
