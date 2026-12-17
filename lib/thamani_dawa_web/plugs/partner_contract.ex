defmodule ThamaniDawaWeb.Plugs.PartnerContract do
  @moduledoc """
  Holds every `/partner/v1` request to its operation in `openapi.yaml`.

  Unknown query parameters, unknown body fields (wherever the schema sets
  `additionalProperties: false`) and values outside a declared `enum` are
  refused with one 422 that names each problem. Type and range checks stay
  with the domain validators.
  """

  alias ThamaniDawa.PartnerDocs.Spec
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  @prefix "/partner/v1"

  @operations (for op <- Spec.live_operations(), into: %{} do
                 route = @prefix <> String.replace(op.path, ~r/\{([^}]+)\}/, ":\\1")

                 query =
                   for p <- op.parameters, p["in"] == "query", into: %{} do
                     {p["name"],
                      Map.put(
                        Spec.resolve(p["schema"] || %{}),
                        "required?",
                        p["required"] == true
                      )}
                   end

                 body =
                   case op.request_body do
                     nil ->
                       nil

                     rb ->
                       get_in(Spec.resolve(rb), ["content", "application/json", "schema"])
                   end

                 {{op.method |> Atom.to_string() |> String.upcase(), route},
                  %{query: query, body: body}}
               end)

  def init(opts), do: opts

  def call(conn, _opts) do
    with %{route: route} <- route(conn),
         %{} = op <- Map.get(@operations, {conn.method, route}) do
      case query_errors(conn.query_params, op.query) ++ body_errors(conn, op.body) do
        [] -> conn
        errors -> ErrorJSON.send(conn, {:validation, Map.new(errors)})
      end
    else
      _ -> conn
    end
  end

  @doc false
  def operations, do: @operations

  defp route(conn) do
    Phoenix.Router.route_info(ThamaniDawaWeb.Router, conn.method, conn.path_info, conn.host)
  end

  defp query_errors(params, allowed) do
    missing =
      for {key, %{"required?" => true}} <- allowed,
          not Map.has_key?(params, key),
          do: {key, "Required."}

    missing ++
      Enum.flat_map(params, fn {key, value} ->
        case Map.fetch(allowed, key) do
          :error -> [{key, "Unknown query parameter."}]
          {:ok, schema} -> enum_errors(key, value, schema)
        end
      end)
  end

  defp body_errors(_conn, nil), do: []

  defp body_errors(%{body_params: %{"_json" => _}}, _schema),
    do: [{"body", "Send a JSON object."}]

  defp body_errors(%{body_params: params}, schema), do: walk(params, schema, nil)

  defp walk(value, schema, path) do
    schema = Spec.resolve(schema || %{})

    cond do
      variants = schema["oneOf"] || schema["anyOf"] ->
        variants(value, Enum.map(variants, &Spec.resolve/1), path)

      is_map(value) and is_map(schema["properties"]) ->
        object(value, schema, path)

      is_list(value) and is_map(schema["items"]) ->
        value
        |> Enum.with_index()
        |> Enum.flat_map(fn {item, i} -> walk(item, schema["items"], join(path, i)) end)

      true ->
        enum_errors(path, value, schema)
    end
  end

  defp object(value, schema, path) do
    properties = schema["properties"]

    missing =
      for key <- schema["required"] || [],
          not Map.has_key?(value, key),
          do: {join(path, key), "Required."}

    missing ++
      Enum.flat_map(value, fn {key, child} ->
        case Map.fetch(properties, key) do
          {:ok, child_schema} ->
            walk(child, child_schema, join(path, key))

          :error ->
            if schema["additionalProperties"] == false,
              do: [{join(path, key), "Unknown field."}],
              else: []
        end
      end)
  end

  defp variants(value, schemas, path) when is_map(value) do
    keys = for s <- schemas, is_map(s["properties"]), k <- Map.keys(s["properties"]), do: k
    closed? = schemas != [] and Enum.all?(schemas, &(&1["additionalProperties"] == false))

    merged = %{
      "required" =>
        schemas
        |> Enum.map(&MapSet.new(&1["required"] || []))
        |> Enum.reduce(&MapSet.intersection/2)
        |> MapSet.to_list(),
      "properties" =>
        Enum.reduce(schemas, %{}, fn s, acc -> Map.merge(s["properties"] || %{}, acc) end),
      "additionalProperties" => if(closed? and keys != [], do: false, else: true)
    }

    object(value, merged, path)
  end

  defp variants(value, schemas, path) do
    if Enum.any?(schemas, &(walk(value, &1, path) == [])),
      do: [],
      else: walk(value, hd(schemas), path)
  end

  defp enum_errors(path, value, %{"enum" => allowed}) when is_list(allowed) do
    if value in allowed,
      do: [],
      else: [{path || "body", "Use one of: #{Enum.join(allowed, ", ")}."}]
  end

  defp enum_errors(_path, _value, _schema), do: []

  defp join(nil, key), do: to_string(key)
  defp join(path, key), do: "#{path}.#{key}"
end
