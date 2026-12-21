defmodule ThamaniDawaWeb.Docs.Reference do
  @moduledoc """
  Turns one `ThamaniDawa.PartnerDocs.Spec` operation into what its reference
  page shows (Doop frame Ru52NpOn2F): headers, parameters, body and response
  fields, the documented statuses, and request samples from
  `ThamaniDawa.PartnerDocs.Samples` with the API base URL filled in.

  Planned operations get no samples: the page shows the intended shape only.
  """

  alias ThamaniDawa.PartnerDocs.{Groups, Samples, Spec}
  alias ThamaniDawa.PartnerDocs.Spec.Operation
  alias ThamaniDawaWeb.Docs.Strings
  alias ThamaniDawaWeb.Hosts

  @max_depth 4

  @type row :: %{name: String.t(), type: String.t(), constraint: String.t(), required?: boolean()}

  @doc """
  The base URL used in every sample. Live and test share it: the key (and the
  account's test mode) decides whether a call acts for real.
  """
  def api_base, do: Hosts.url(:app, "/partner/v1")

  @doc "Everything the reference page needs for `operation`."
  def build(%Operation{} = op) do
    {:ok, group} = Groups.for_operation(op.id)

    %{
      op: op,
      group: group,
      method: op.method |> Atom.to_string() |> String.upcase(),
      title: op.summary || op.id,
      headers: headers(op),
      path_params: params(op, "path"),
      query_params: params(op, "query"),
      body: body(op),
      responses: responses(op),
      response_fields: response_fields(op),
      errors: errors(op),
      samples: samples(op),
      response_example: response_example(op)
    }
  end

  # --- request -------------------------------------------------------------

  defp headers(op) do
    auth = %{
      name: "Authorization",
      type: "string",
      constraint: "Bearer td_live_<credential_id>.<secret> or td_test_<credential_id>.<secret>",
      required?: true
    }

    key = %{
      name: "Idempotency-Key",
      type: "string",
      constraint: "1 to 128 chars. Replay returns the original result.",
      required?: true
    }

    if op.idempotent?, do: [auth, key], else: [auth]
  end

  defp params(op, location) do
    for %{"in" => ^location} = param <- op.parameters do
      schema = Spec.resolve(param["schema"] || %{})

      %{
        name: param["name"],
        type: type(schema),
        constraint: constraint(schema, param["description"]),
        required?: param["required"] == true
      }
    end
  end

  @doc """
  The request body as `[%{name:, media:, rows:}]`: one entry per schema
  variant (a `oneOf`) and per media type, so the page can switch between them.
  """
  def body(%Operation{request_body: nil}), do: []

  def body(%Operation{request_body: %{"content" => content}}) do
    for {media, %{"schema" => schema}} <-
          Enum.sort_by(content, &(elem(&1, 0) != "application/json")),
        {name, rows} <- variants(schema),
        rows != [] do
      %{name: name || media_label(media), media: media, rows: rows}
    end
  end

  defp media_label("application/json"), do: "JSON"
  defp media_label("text/csv"), do: "CSV"
  defp media_label(media), do: media

  # --- response ------------------------------------------------------------

  defp responses(op) do
    for {status, response} <- Enum.sort(op.responses),
        String.starts_with?(status, "2") do
      response = Spec.resolve(response)
      %{status: status, description: response["description"]}
    end
  end

  defp success(op) do
    Enum.find_value(Enum.sort(op.responses), fn {status, response} ->
      response = Spec.resolve(response)

      if String.starts_with?(status, "2") and is_map(response["content"]) do
        {status, response["content"]["application/json"]}
      end
    end)
  end

  defp response_fields(op) do
    case success(op) do
      {_status, %{"schema" => schema}} -> variants(unwrap_data(schema))
      _ -> []
    end
  end

  # Responses are `{"data": ...}`; show the fields of `data`.
  defp unwrap_data(schema) do
    case Spec.resolve(schema) do
      %{"properties" => %{"data" => data}} -> data
      other -> other
    end
  end

  defp response_example(op) do
    case success(op) do
      {status, %{} = media} ->
        example =
          media["example"] ||
            case media["examples"] do
              %{} = examples when map_size(examples) > 0 ->
                examples |> Enum.sort() |> hd() |> elem(1) |> Spec.resolve() |> Map.get("value")

              _ ->
                nil
            end

        if example, do: %{status: status, json: Jason.encode!(example, pretty: true)}

      _ ->
        nil
    end
  end

  @doc """
  The example body of one response status as pretty JSON, or nil. `variant`
  picks a named example (for example "distributor") when the status has several.
  """
  def example(%Operation{} = op, status, variant \\ nil) do
    with %{} = response <- op.responses[status],
         %{"content" => %{"application/json" => media}} <- Spec.resolve(response),
         value when not is_nil(value) <- pick_example(media, variant) do
      Jason.encode!(value, pretty: true)
    else
      _ -> nil
    end
  end

  defp pick_example(%{"example" => example}, _variant), do: example

  defp pick_example(%{"examples" => %{} = examples}, variant) when map_size(examples) > 0 do
    chosen = (variant && examples[variant]) || examples |> Enum.sort() |> hd() |> elem(1)
    chosen |> Spec.resolve() |> Map.get("value")
  end

  defp pick_example(_media, _variant), do: nil

  defp errors(op) do
    for {status, _response} <- Enum.sort(op.responses),
        String.match?(status, ~r/^[45]\d\d$/) do
      %{status: status, meaning: error_meaning(status)}
    end
  end

  defp error_meaning(status) do
    if "response_#{status}" in Strings.keys(), do: Strings.t("response_#{status}"), else: status
  end

  # --- samples -------------------------------------------------------------

  @doc """
  Samples as `[%{variant:, code: %{curl: ..., python: ..., node: ..., java: ...}}]`,
  with the API base URL. Empty for planned operations.
  """
  def samples(%Operation{status: :planned}), do: []

  def samples(%Operation{} = op) do
    for {variant, opts} <- Samples.variants(op) do
      opts = Keyword.put(opts, :base_url, api_base())

      code =
        for language <- Samples.languages(), into: %{} do
          {:ok, code} = Samples.generate(op, language, opts)
          {language, code}
        end

      %{variant: variant, code: code}
    end
  end

  # --- schemas -------------------------------------------------------------

  @doc "Field rows for a schema, one list per `oneOf` variant: `[{name | nil, [row]}]`."
  def variants(schema) do
    case Spec.resolve(schema) do
      %{"oneOf" => options} ->
        for option <- options, do: {ref_name(option), rows(Spec.resolve(option), "", 0)}

      resolved ->
        [{nil, rows(resolved, "", 0)}]
    end
  end

  defp ref_name(%{"$ref" => "#/components/schemas/" <> name}), do: name
  defp ref_name(%{"title" => title}), do: title
  defp ref_name(_), do: nil

  defp rows(_schema, _prefix, depth) when depth > @max_depth, do: []

  defp rows(%{"allOf" => parts}, prefix, depth) do
    merged =
      Enum.reduce(parts, %{"properties" => %{}, "required" => []}, fn part, acc ->
        part = Spec.resolve(part)

        %{
          "properties" => Map.merge(acc["properties"], part["properties"] || %{}),
          "required" => acc["required"] ++ (part["required"] || [])
        }
      end)

    rows(Map.put(merged, "type", "object"), prefix, depth)
  end

  defp rows(%{"properties" => props} = schema, prefix, depth) do
    required = schema["required"] || []

    props
    |> Enum.sort_by(fn {name, _} -> {name not in required, property_order(schema, name)} end)
    |> Enum.flat_map(fn {name, prop} ->
      prop = Spec.resolve(prop)
      full = prefix <> name <> if(array?(prop), do: "[]", else: "")

      row = %{
        name: full,
        type: type(prop),
        constraint: constraint(prop, prop["description"]),
        required?: name in required
      }

      [row | children(prop, full, depth)]
    end)
  end

  defp rows(_schema, _prefix, _depth), do: []

  # Keep the yaml's property order where we can (maps lose it), falling back to name.
  defp property_order(_schema, name), do: name

  defp children(%{"type" => "array", "items" => items}, name, depth) do
    items = Spec.resolve(items)
    if object?(items), do: rows(items, name <> ".", depth + 1), else: []
  end

  defp children(%{"type" => type} = prop, name, depth) when type == "object" or is_list(type) do
    if object?(prop), do: rows(prop, name <> ".", depth + 1), else: []
  end

  defp children(_prop, _name, _depth), do: []

  defp array?(prop), do: prop["type"] == "array"

  defp object?(schema), do: is_map(schema["properties"]) or is_list(schema["allOf"])

  @doc "A short type label: `uuid`, `string | null`, `enum`, `array`."
  def type(schema) do
    schema = Spec.resolve(schema)

    cond do
      is_list(schema["enum"]) ->
        "enum"

      is_list(schema["oneOf"] || schema["anyOf"]) ->
        (schema["oneOf"] || schema["anyOf"])
        |> Enum.map(&type/1)
        |> Enum.uniq()
        |> Enum.join(" | ")

      true ->
        base_type(schema)
    end
  end

  defp base_type(schema) do
    types = List.wrap(schema["type"] || if(object?(schema), do: "object", else: "any"))
    format = schema["format"]

    types
    |> Enum.map(fn
      "string" when format in ["uuid", "date", "date-time", "uri", "email"] -> format
      other -> other
    end)
    |> Enum.join(" | ")
  end

  @doc "The constraint column: enum values, lengths, digits, ranges, or the description."
  def constraint(schema, description) do
    schema = schema |> Spec.resolve() |> non_null()

    parts =
      [
        enum(schema),
        digits(schema),
        length(schema, "minLength", "maxLength", " chars"),
        length(schema, "minItems", "maxItems", ""),
        range(schema)
      ]
      |> Enum.reject(&is_nil/1)

    case parts do
      [] -> short(description)
      parts -> Enum.join(parts, ". ")
    end
  end

  # `anyOf: [X, {type: null}]` constrains like X.
  defp non_null(%{"anyOf" => options} = schema) do
    case Enum.reject(options, &(&1 == %{"type" => "null"})) do
      [only] -> Spec.resolve(only)
      _ -> schema
    end
  end

  defp non_null(schema), do: schema

  defp enum(%{"enum" => values}) when is_list(values),
    do: values |> Enum.reject(&is_nil/1) |> Enum.join(" | ")

  defp enum(_), do: nil

  defp digits(%{"pattern" => "^[0-9]{" <> rest}) do
    case Regex.run(~r/^(\d+)\}\$$/, rest) do
      [_, n] -> "#{n} digits"
      _ -> nil
    end
  end

  defp digits(_), do: nil

  defp length(schema, min_key, max_key, unit) do
    case {schema[min_key], schema[max_key]} do
      {nil, nil} -> nil
      {min, nil} -> "at least #{min}#{unit}"
      {nil, max} -> "max #{max}#{unit}"
      {min, max} -> "#{min} to #{max}#{unit}"
    end
  end

  defp range(schema) do
    case {schema["minimum"], schema["maximum"]} do
      {nil, nil} -> nil
      {min, nil} -> "at least #{min}"
      {nil, max} -> "max #{max}"
      {min, max} -> "#{min} to #{max}"
    end
  end

  defp short(nil), do: ""

  defp short(description) do
    description |> String.split(~r/(?<=\.)\s/, parts: 2) |> hd() |> String.trim()
  end
end
