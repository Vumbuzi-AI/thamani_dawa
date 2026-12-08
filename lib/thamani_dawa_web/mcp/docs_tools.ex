defmodule ThamaniDawaWeb.MCP.DocsTools do
  @moduledoc """
  The tools of the public docs MCP server. All are read-only and cover only the
  documented Partner API operations (live and planned) and their guides.

  `definitions/0` is what `tools/list` returns. `call/2` runs a tool and returns
  `{:ok, text, structured}` or `{:error, message}`. Bad arguments are tool errors
  the model can read and correct, not protocol errors.
  """

  alias ThamaniDawa.PartnerDocs.{Content, Samples, Spec}
  alias ThamaniDawa.PartnerDocs.Spec.Operation
  alias ThamaniDawaWeb.Hosts

  @max_query 200
  @max_name 100
  @default_limit 5
  @max_limit 20

  @annotations %{"readOnlyHint" => true, "idempotentHint" => true, "openWorldHint" => false}

  defp tool(name, title, description, properties, required) do
    %{
      "name" => name,
      "title" => title,
      "description" => description,
      "inputSchema" => %{
        "type" => "object",
        "properties" => properties,
        "required" => required,
        "additionalProperties" => false
      },
      "annotations" => Map.put(@annotations, "title", title)
    }
  end

  @doc "Tool definitions for `tools/list`."
  def definitions do
    operation_id = %{
      "type" => "string",
      "description" => "An operationId such as createOrder. Use list_operations to see them all.",
      "maxLength" => @max_name
    }

    [
      tool(
        "search_docs",
        "Search the docs",
        "Search the Partner API guides and operation references. Returns ranked pages with a snippet. Read one with get_page.",
        %{
          "query" => %{
            "type" => "string",
            "description" =>
              "Words to look for, for example \"idempotency retry\" or \"pallet\".",
            "maxLength" => @max_query
          },
          "limit" => %{
            "type" => "integer",
            "minimum" => 1,
            "maximum" => @max_limit,
            "description" => "Results to return. Default #{@default_limit}."
          }
        },
        ["query"]
      ),
      tool(
        "get_page",
        "Read a docs page",
        "Read one page as Markdown. Slugs are guides (overview, authentication, idempotency, async-jobs, errors, orders-and-shipments, manufacturer-workflow, bulk-import, webhooks) and reference/<operationId>.",
        %{"slug" => %{"type" => "string", "maxLength" => @max_name}},
        ["slug"]
      ),
      tool(
        "list_operations",
        "List API operations",
        "List the Partner API operations with method, path, summary, roles, grants and status. Status is live (available now) or planned (designed, not available yet). Optionally filter by tag, role or status.",
        %{
          "tag" => %{
            "type" => "string",
            "description" =>
              "A tag such as Orders, Shipments, Serial batches, Logistic units, Imports or Jobs."
          },
          "role" => %{"type" => "string", "enum" => ["distributor", "manufacturer"]},
          "status" => %{"type" => "string", "enum" => ["live", "planned"]}
        },
        []
      ),
      tool(
        "get_operation",
        "Get one operation",
        "The full contract for one operation: parameters, request body, responses, grants and whether it needs an Idempotency-Key. The text is its reference page.",
        %{"operation_id" => operation_id},
        ["operation_id"]
      ),
      tool(
        "get_schema",
        "Get a schema",
        "A JSON Schema from the contract, such as Order, DistributorManifest or ErrorEnvelope. Without a name, lists the available schemas.",
        %{"name" => %{"type" => "string", "maxLength" => @max_name}},
        []
      ),
      tool(
        "generate_sample",
        "Generate a code sample",
        "A ready-to-run request for one operation in cURL, Python, Node.js or Java. The key is read from the TD_API_KEY environment variable.",
        %{
          "operation_id" => operation_id,
          "language" => %{
            "type" => "string",
            "enum" => Enum.map(Samples.languages(), &to_string/1)
          },
          "example" => %{
            "type" => "string",
            "description" =>
              "Named request example, where an operation has several. See get_operation.",
            "maxLength" => @max_name
          },
          "media_type" => %{
            "type" => "string",
            "enum" => ["application/json", "text/csv"],
            "description" => "Request format. text/csv only applies to createImport."
          }
        },
        ["operation_id", "language"]
      ),
      tool(
        "explain_error",
        "Explain an error",
        "What an error code means, what to do about it and which operations can return it. Pass a code such as validation_failed or an HTTP status such as 409. With neither, lists all codes.",
        %{
          "code" => %{"type" => "string", "maxLength" => @max_name},
          "status" => %{"type" => "integer", "minimum" => 100, "maximum" => 599}
        },
        []
      )
    ]
  end

  @names ~w(search_docs get_page list_operations get_operation get_schema generate_sample explain_error)

  @doc "True when `name` is one of the tools."
  def tool?(name), do: name in @names

  @doc "Runs a tool. The name must satisfy `tool?/1`."
  @spec call(String.t(), map()) :: {:ok, String.t(), map()} | {:error, String.t()}
  def call("search_docs", args) do
    with {:ok, query} <- string(args, "query", required: true, max: @max_query),
         {:ok, limit} <- integer(args, "limit", default: @default_limit, min: 1, max: @max_limit) do
      results = Content.search(query, limit)

      text =
        case results do
          [] ->
            "No pages matched #{inspect(query)}. Try list_operations or get_page with slug overview."

          _ ->
            Enum.map_join(results, "\n\n", &result_text/1)
        end

      {:ok, text, %{"results" => Enum.map(results, &stringify/1)}}
    end
  end

  def call("get_page", args) do
    with {:ok, slug} <- string(args, "slug", required: true, max: @max_name) do
      case Content.page(slug) do
        {:ok, page} ->
          {:ok, page.body,
           %{"slug" => page.slug, "title" => page.title, "kind" => to_string(page.kind)}}

        :error ->
          {:error, "No page #{inspect(slug)}. Pages: #{Enum.join(Content.slugs(), ", ")}."}
      end
    end
  end

  def call("list_operations", args) do
    with {:ok, tag} <- string(args, "tag", max: @max_name),
         {:ok, role} <- enum(args, "role", ["distributor", "manufacturer"]),
         {:ok, status} <- enum(args, "status", ["live", "planned"]) do
      summaries =
        Spec.operations()
        |> Enum.filter(&matches?(&1, tag, role, status))
        |> Enum.map(&summary/1)

      text =
        case summaries do
          [] -> "No operations match."
          _ -> Enum.map_join(summaries, "\n", &operation_line/1)
        end

      {:ok, text, %{"operations" => summaries}}
    end
  end

  def call("get_operation", args) do
    with {:ok, op} <- fetch_operation(args) do
      {:ok, page} = Content.page("reference/" <> op.id)

      detail =
        Map.merge(summary(op), %{
          "description" => op.description,
          "parameters" => op.parameters,
          "request_body" => op.request_body,
          "responses" => op.responses
        })

      {:ok, page.body, detail}
    end
  end

  def call("get_schema", args) do
    with {:ok, name} <- string(args, "name", max: @max_name) do
      schemas = Spec.schemas()
      names = schemas |> Map.keys() |> Enum.sort()

      cond do
        is_nil(name) ->
          {:ok, "Schemas: " <> Enum.join(names, ", "), %{"schemas" => names}}

        schema = schemas[name] ->
          {:ok, Jason.encode!(schema, pretty: true), %{"name" => name, "schema" => schema}}

        true ->
          {:error, "No schema #{inspect(name)}. Schemas: #{Enum.join(names, ", ")}."}
      end
    end
  end

  def call("generate_sample", args) do
    with {:ok, op} <- fetch_operation(args),
         {:ok, language} <- language(args),
         {:ok, example} <- string(args, "example", max: @max_name),
         {:ok, media} <- enum(args, "media_type", ["application/json", "text/csv"]) do
      opts =
        [base_url: Hosts.url(:api, "/partner/v1")] ++
          if(example, do: [example: example], else: []) ++
          if(media, do: [media: media], else: [])

      case Samples.generate(op, language, opts) do
        {:ok, code} ->
          {:ok, code,
           %{
             "operation_id" => op.id,
             "language" => to_string(language),
             "code" => code,
             "api_key_env" => "TD_API_KEY"
           }}

        {:error, message} ->
          {:error, message}
      end
    end
  end

  def call("explain_error", args) do
    with {:ok, code} <- string(args, "code", max: @max_name),
         {:ok, status} <- integer(args, "status", min: 100, max: 599) do
      codes = Spec.error_codes()

      case {code, status} do
        {nil, nil} ->
          lines = Enum.map(codes, &"#{&1.code} (#{&1.status}): #{&1.meaning}")
          {:ok, Enum.join(lines, "\n"), %{"errors" => Enum.map(codes, &error_map/1)}}

        {nil, status} ->
          matches = Enum.filter(codes, &(&1.status == status))
          explain(matches, "HTTP #{status}", status)

        {code, _status} ->
          explain(Enum.filter(codes, &(&1.code == code)), inspect(code), nil)
      end
    end
  end

  defp matches?(op, tag, role, status) do
    (is_nil(tag) or String.downcase(op.tag || "") == String.downcase(tag)) and
      (is_nil(role) or String.to_existing_atom(role) in op.roles) and
      (is_nil(status) or Atom.to_string(op.status) == status)
  end

  defp operation_line(summary) do
    label = if summary["status"] == "planned", do: " (planned)", else: ""

    "#{summary["operation_id"]}#{label}: #{summary["method"]} #{summary["path"]} - #{summary["summary"]}"
  end

  defp result_text(result), do: "#{result.slug}: #{result.title}\n#{result.snippet}"

  defp explain([], label, _status),
    do:
      {:error,
       "#{label} is not one of the documented errors. Call explain_error with no arguments to list them."}

  defp explain(matches, _label, _status) do
    entries =
      for error <- matches do
        Map.merge(error_map(error), %{
          "what_to_do" => Content.error_advice(error.code),
          "operations" => Content.operations_for_status(error.status)
        })
      end

    text =
      Enum.map_join(entries, "\n\n", fn e ->
        "#{e["code"]} (HTTP #{e["status"]}): #{e["meaning"]}\nWhat to do: #{e["what_to_do"]}\nOperations that can return HTTP #{e["status"]}: #{Enum.join(e["operations"], ", ")}"
      end)

    {:ok, text, %{"errors" => entries}}
  end

  defp error_map(%{code: code, status: status, meaning: meaning}),
    do: %{"code" => code, "status" => status, "meaning" => meaning}

  defp summary(%Operation{} = op) do
    %{
      "operation_id" => op.id,
      "status" => Atom.to_string(op.status),
      "method" => op.method |> to_string() |> String.upcase(),
      "path" => "/partner/v1" <> op.path,
      "summary" => op.summary,
      "tag" => op.tag,
      "roles" => Enum.map(op.roles, &to_string/1),
      "grants" => op.grants,
      "idempotency_key_required" => op.idempotent?
    }
  end

  defp stringify(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), json_value(value)} end)

  defp json_value(value) when is_atom(value) and not is_boolean(value) and not is_nil(value),
    do: to_string(value)

  defp json_value(value), do: value

  defp fetch_operation(args) do
    with {:ok, id} <- string(args, "operation_id", required: true, max: @max_name) do
      case Spec.operation(id) do
        {:ok, op} ->
          {:ok, op}

        :error ->
          {:error,
           "No operation #{inspect(id)}. Operations: #{Enum.join(Spec.operation_ids(), ", ")}."}
      end
    end
  end

  defp language(args) do
    with {:ok, name} <- string(args, "language", required: true, max: @max_name) do
      case Samples.parse_language(name) do
        {:ok, language} ->
          {:ok, language}

        :error ->
          {:error,
           "Unsupported language #{inspect(name)}. Use one of: #{Enum.map_join(Samples.languages(), ", ", &to_string/1)}."}
      end
    end
  end

  # Argument readers. Each returns {:ok, value | nil} or {:error, message}.
  defp string(args, key, opts) do
    case Map.get(args, key) do
      nil ->
        if opts[:required], do: {:error, "#{key} is required."}, else: {:ok, nil}

      value when is_binary(value) ->
        cond do
          opts[:required] == true and String.trim(value) == "" ->
            {:error, "#{key} must not be empty."}

          String.length(value) > opts[:max] ->
            {:error, "#{key} is longer than #{opts[:max]} characters."}

          true ->
            {:ok, String.trim(value)}
        end

      _other ->
        {:error, "#{key} must be a string."}
    end
  end

  defp integer(args, key, opts) do
    min = opts[:min]
    max = opts[:max]

    case Map.get(args, key, opts[:default]) do
      nil -> {:ok, nil}
      value when is_integer(value) and value >= min and value <= max -> {:ok, value}
      _other -> {:error, "#{key} must be an integer from #{min} to #{max}."}
    end
  end

  defp enum(args, key, allowed) do
    case Map.get(args, key) do
      nil ->
        {:ok, nil}

      value ->
        if value in allowed,
          do: {:ok, value},
          else: {:error, "#{key} must be one of: #{Enum.join(allowed, ", ")}."}
    end
  end
end
