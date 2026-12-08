defmodule ThamaniDawaWeb.MCP.ApiTools do
  @moduledoc """
  The tools of the API MCP server: one tool per live Partner API operation.

  `definitions/1` lists what this caller may use:

    * live operations only (planned ones are documentation, not tools),
    * whose role and grants the integration holds (`Spec.for_grants/2`),
    * writes only when the integration's `mcp_writes_enabled` flag is on,
    * `dispatchShipment` only in a sandbox, because in production it sends a
      real shipping event to the regulator.

  `call/3` turns the arguments into one HTTP request and runs it through the
  real `/partner/v1` pipeline in-process (`ThamaniDawaWeb.MCP.Dispatch`), so
  grants, validation, idempotency and rate limits are the API's own. Writes get
  an `Idempotency-Key` derived from the integration, tool and arguments, so an
  agent that repeats a call gets the original result instead of a duplicate.
  """

  alias ThamaniDawa.Environment
  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawa.PartnerDocs.Spec.Operation
  alias ThamaniDawaWeb.MCP.Dispatch

  @production_hidden ~w(dispatchShipment)
  @destructive ~w(dispatchShipment cancelShipment deleteWebhook createDisposal)
  @max_description 1_200
  @max_ref_depth 12

  @doc "The tools this caller may see."
  @spec definitions(map()) :: [map()]
  def definitions(context), do: Enum.map(available(context), &definition/1)

  @doc "The operations behind `definitions/1`."
  @spec available(map()) :: [Operation.t()]
  def available(%{integration: integration} = context) do
    integration.role
    |> Spec.for_grants(integration.grants)
    |> Enum.filter(&(json_body?(&1) and allowed_write?(&1, context)))
  end

  defp allowed_write?(op, context) do
    cond do
      not Operation.write?(op) -> true
      not context.writes? -> false
      op.id in @production_hidden -> Environment.sandbox?()
      true -> true
    end
  end

  # Operations whose only body is CSV cannot be called with JSON arguments.
  defp json_body?(%Operation{request_body: nil}), do: true

  defp json_body?(%Operation{request_body: body}),
    do: Map.has_key?(Spec.resolve(body)["content"] || %{}, "application/json")

  # --- definitions -------------------------------------------------------------

  defp definition(op) do
    write? = Operation.write?(op)

    %{
      "name" => op.id,
      "title" => op.summary,
      "description" => description(op),
      "inputSchema" => input_schema(op),
      "annotations" => %{
        "title" => op.summary,
        "readOnlyHint" => not write?,
        "destructiveHint" => op.id in @destructive,
        "idempotentHint" => true,
        "openWorldHint" => false
      }
    }
  end

  defp description(op) do
    text = String.slice(op.description || op.summary || "", 0, @max_description)
    call = "#{op.method |> Atom.to_string() |> String.upcase()} /partner/v1#{op.path}."

    writes =
      if op.idempotent?,
        do:
          " The server sends an Idempotency-Key derived from the arguments, so the same call returns the first result. To make a separate but identical request on purpose, pass a new idempotency_key.",
        else: ""

    "#{call} #{text}#{writes}"
  end

  defp input_schema(op) do
    params = for p <- op.parameters, p["in"] in ["path", "query"], do: p

    properties =
      Map.new(params, fn p ->
        schema = p["schema"] |> inline(0) |> Map.put_new("description", p["description"] || "")
        {p["name"], schema}
      end)

    required = for p <- params, p["required"] == true or p["in"] == "path", do: p["name"]

    {properties, required} =
      case body_schema(op) do
        nil ->
          {properties, required}

        {schema, body_required?} ->
          {Map.put(properties, "body", schema),
           if(body_required?, do: required ++ ["body"], else: required)}
      end

    properties =
      if op.idempotent?,
        do:
          Map.put(properties, "idempotency_key", %{
            "type" => "string",
            "minLength" => 1,
            "maxLength" => 100,
            "description" => "Optional. Overrides the derived Idempotency-Key."
          }),
        else: properties

    %{
      "type" => "object",
      "properties" => properties,
      "required" => Enum.uniq(required),
      "additionalProperties" => false
    }
  end

  defp body_schema(%Operation{request_body: nil}), do: nil

  defp body_schema(%Operation{request_body: body}) do
    body = Spec.resolve(body)

    case get_in(body, ["content", "application/json", "schema"]) do
      nil -> nil
      schema -> {inline(schema, 0), body["required"] == true}
    end
  end

  # Replaces $refs with the schemas they point to, so clients need no
  # components section. Cycles stop at a depth limit as a plain object.
  defp inline(_schema, depth) when depth > @max_ref_depth, do: %{"type" => "object"}

  defp inline(%{"$ref" => _} = ref, depth), do: ref |> Spec.resolve() |> inline(depth + 1)

  defp inline(%{} = schema, depth),
    do: Map.new(schema, fn {key, value} -> {key, inline(value, depth)} end)

  defp inline(list, depth) when is_list(list), do: Enum.map(list, &inline(&1, depth))
  defp inline(other, _depth), do: other

  # --- calls -----------------------------------------------------------------

  @doc "Runs a tool for this caller. Names it may not see are `:unknown`."
  def call(name, arguments, context) do
    case Enum.find(available(context), &(&1.id == name)) do
      nil -> :unknown
      op -> run(op, arguments, context)
    end
  end

  defp run(op, arguments, context) do
    with {:ok, request} <- request(op, arguments) do
      key = if op.idempotent?, do: idempotency_key(op, arguments, context)

      context
      |> Dispatch.run(Map.put(request, :idempotency_key, key))
      |> result(op)
    end
  end

  defp request(op, arguments) do
    params = for p <- op.parameters, p["in"] in ["path", "query"], do: p
    known = MapSet.new(Enum.map(params, & &1["name"]) ++ ["body", "idempotency_key"])

    with :ok <- no_unknown(arguments, known),
         {:ok, path} <- path(op, params, arguments),
         {:ok, query} <- query(params, arguments),
         {:ok, body} <- body(op, arguments) do
      {:ok, %{method: op.method, path: path, query: query, body: body}}
    end
  end

  defp no_unknown(arguments, known) do
    case Enum.reject(Map.keys(arguments), &MapSet.member?(known, &1)) do
      [] -> :ok
      extra -> {:error, "Unknown arguments: #{Enum.join(Enum.take(extra, 5), ", ")}."}
    end
  end

  defp path(op, params, arguments) do
    names = for p <- params, p["in"] == "path", do: p["name"]

    with {:ok, values} <- collect(names, arguments, &path_value/2) do
      {:ok, "/partner/v1" <> Operation.path_with(op, Map.new(values))}
    end
  end

  defp path_value(name, arguments) do
    case scalar(arguments[name]) do
      {:ok, value} when value != "" ->
        {:ok, [{name, URI.encode(value, &URI.char_unreserved?/1)}]}

      _ ->
        {:error, "#{name} is required (a string)."}
    end
  end

  defp query(params, arguments) do
    names = for p <- params, p["in"] == "query", do: p["name"]
    collect(names, arguments, &query_value/2)
  end

  defp query_value(name, arguments) do
    with value when not is_nil(value) <- arguments[name],
         {:ok, string} <- scalar(value) do
      {:ok, [{name, string}]}
    else
      nil -> {:ok, []}
      :error -> {:error, "#{name} must be a string, number or boolean."}
    end
  end

  # Runs `fun` for each name, concatenating the pairs, and stops at the first error.
  defp collect(names, arguments, fun) do
    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, acc} ->
      case fun.(name, arguments) do
        {:ok, pairs} -> {:cont, {:ok, acc ++ pairs}}
        error -> {:halt, error}
      end
    end)
  end

  defp body(%Operation{method: :get}, _arguments), do: {:ok, nil}

  defp body(op, arguments) do
    case {Map.get(arguments, "body"), body_schema(op)} do
      {nil, {_schema, true}} -> {:error, "body is required."}
      {nil, _} -> {:ok, nil}
      {%{} = body, _} -> {:ok, body}
      {_other, _} -> {:error, "body must be an object."}
    end
  end

  defp scalar(value) when is_binary(value), do: {:ok, value}
  defp scalar(value) when is_integer(value), do: {:ok, Integer.to_string(value)}
  defp scalar(value) when is_boolean(value), do: {:ok, to_string(value)}
  defp scalar(value) when is_float(value), do: {:ok, to_string(value)}
  defp scalar(_value), do: :error

  @doc """
  The Idempotency-Key for a write: the caller's `idempotency_key`, or a hash of
  the integration, the tool and the canonical arguments. The same call always
  gets the same key, so the API replays the first result.
  """
  def idempotency_key(op, arguments, context) do
    case arguments["idempotency_key"] do
      key when is_binary(key) and byte_size(key) in 1..100 ->
        "mcp-" <> key

      _ ->
        material =
          Enum.join(
            [context.integration.id, op.id, canonical(Map.delete(arguments, "idempotency_key"))],
            "\n"
          )

        "mcp-" <> Base.url_encode64(:crypto.hash(:sha256, material), padding: false)
    end
  end

  # JSON with object keys sorted at every level, so key order never changes the hash.
  defp canonical(%{} = map) do
    inner =
      map
      |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
      |> Enum.map_join(",", fn {key, value} ->
        Jason.encode!(to_string(key)) <> ":" <> canonical(value)
      end)

    "{" <> inner <> "}"
  end

  defp canonical(list) when is_list(list),
    do: "[" <> Enum.map_join(list, ",", &canonical/1) <> "]"

  defp canonical(other), do: Jason.encode!(other)

  defp result({:ok, response}, op) do
    structured = %{
      "status" => response.status,
      "body" => response.body,
      "location" => response.location
    }

    text =
      "#{op.id}: HTTP #{response.status}" <>
        if(response.location, do: " (Location: #{response.location})", else: "") <>
        "\n" <> Jason.encode!(response.body)

    structured = Map.reject(structured, fn {_key, value} -> is_nil(value) end)

    if response.status < 400,
      do: {:ok, text, structured},
      else: {:tool_error, text, structured}
  end

  defp result({:error, message}, _op), do: {:error, message}
end
