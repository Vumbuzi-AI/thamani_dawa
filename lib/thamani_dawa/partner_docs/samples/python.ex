defmodule ThamaniDawa.PartnerDocs.Samples.Python do
  @moduledoc false

  alias ThamaniDawa.PartnerDocs.Samples
  alias ThamaniDawa.PartnerDocs.Samples.Request

  def render(%Request{} = request) do
    imports =
      ["import os"] ++
        if(request.idempotent?, do: ["import uuid"], else: []) ++ ["", "import requests"]

    args =
      ["    #{Jason.encode!(request.url)},", "    headers={"] ++
        header_lines(request) ++
        ["    },"] ++ query_lines(request.query) ++ body_lines(request.body)

    note =
      if request.idempotent?,
        do: [
          "# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.\n"
        ],
        else: []

    Enum.join(imports, "\n") <>
      "\n\n" <>
      Enum.join(note) <>
      "response = requests.#{request.method}(\n" <>
      Enum.join(args, "\n") <>
      "\n    timeout=30,\n)\nresponse.raise_for_status()\n" <> print_line(request)
  end

  # A DELETE answers 204 with no body.
  defp print_line(%Request{method: :delete}), do: "print(response.status_code)\n"
  defp print_line(_request), do: "print(response.json())\n"

  defp header_lines(request) do
    [~S|        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",|] ++
      if(request.idempotent?, do: [~S|        "Idempotency-Key": str(uuid.uuid4()),|], else: []) ++
      case request.body do
        {:csv, _} -> [~S|        "Content-Type": "text/csv",|]
        _ -> []
      end
  end

  defp query_lines([]), do: []
  defp query_lines(query), do: ["    params=" <> literal(Map.new(query), 4) <> ","]

  defp body_lines(nil), do: []
  defp body_lines({:json, value}), do: ["    json=" <> literal(value, 4) <> ","]

  defp body_lines({:csv, _}),
    do: ["    data=open(#{Jason.encode!(Samples.csv_file())}, \"rb\").read(),"]

  @doc false
  def literal(value, indent) when is_map(value) do
    if map_size(value) == 0 do
      "{}"
    else
      pad = String.duplicate(" ", indent + 4)

      body =
        value
        |> Enum.sort_by(fn {key, _} -> key end)
        |> Enum.map_join("\n", fn {key, val} ->
          "#{pad}#{Jason.encode!(to_string(key))}: #{literal(val, indent + 4)},"
        end)

      "{\n#{body}\n#{String.duplicate(" ", indent)}}"
    end
  end

  def literal([], _indent), do: "[]"

  def literal(value, indent) when is_list(value) do
    pad = String.duplicate(" ", indent + 4)
    body = Enum.map_join(value, "\n", &"#{pad}#{literal(&1, indent + 4)},")
    "[\n#{body}\n#{String.duplicate(" ", indent)}]"
  end

  def literal(nil, _indent), do: "None"
  def literal(true, _indent), do: "True"
  def literal(false, _indent), do: "False"
  def literal(value, _indent) when is_number(value), do: to_string(value)
  def literal(value, _indent) when is_binary(value), do: Jason.encode!(value)
end
