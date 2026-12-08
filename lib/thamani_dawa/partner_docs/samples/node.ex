defmodule ThamaniDawa.PartnerDocs.Samples.Node do
  @moduledoc false

  alias ThamaniDawa.PartnerDocs.Samples
  alias ThamaniDawa.PartnerDocs.Samples.Request

  def render(%Request{} = request) do
    imports =
      [
        "// Node.js 18 or newer. Save as an .mjs file.",
        if(request.idempotent?, do: ~S|import { randomUUID } from "node:crypto";|),
        if(match?({:csv, _}, request.body), do: ~S|import { readFileSync } from "node:fs";|)
      ]
      |> Enum.reject(&is_nil/1)

    url = request.url <> Samples.query_string(request.query)

    headers =
      ["    Authorization: `Bearer ${process.env.TD_API_KEY}`,"] ++
        if(request.idempotent?, do: [~S|    "Idempotency-Key": randomUUID(),|], else: []) ++
        case request.body do
          {:json, _} -> [~S|    "Content-Type": "application/json",|]
          {:csv, _} -> [~S|    "Content-Type": "text/csv",|]
          nil -> []
        end

    options =
      [
        "  method: #{Jason.encode!(request.method |> to_string() |> String.upcase())},",
        "  headers: {"
      ] ++
        headers ++ ["  },"] ++ body_lines(request.body)

    note =
      if request.idempotent?,
        do:
          "// Store the Idempotency-Key with your ERP transaction and reuse it when retrying.\n",
        else: ""

    Enum.join(imports, "\n") <>
      "\n\n" <>
      note <>
      "const response = await fetch(#{Jason.encode!(url)}, {\n" <>
      Enum.join(options, "\n") <>
      "\n});\n" <>
      "if (!response.ok) {\n  throw new Error(`${response.status} ${await response.text()}`);\n}\n" <>
      print_line(request)
  end

  # A DELETE answers 204 with no body.
  defp print_line(%Request{method: :delete}), do: "console.log(response.status);\n"
  defp print_line(_request), do: "console.log(await response.json());\n"

  defp body_lines(nil), do: []

  defp body_lines({:json, value}) do
    json = value |> Jason.encode!(pretty: true) |> String.replace("\n", "\n  ")
    ["  body: JSON.stringify(#{json}),"]
  end

  defp body_lines({:csv, _}), do: ["  body: readFileSync(#{Jason.encode!(Samples.csv_file())}),"]
end
