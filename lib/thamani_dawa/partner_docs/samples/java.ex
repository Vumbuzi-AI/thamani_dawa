defmodule ThamaniDawa.PartnerDocs.Samples.Java do
  @moduledoc false

  alias ThamaniDawa.PartnerDocs.Samples
  alias ThamaniDawa.PartnerDocs.Samples.Request

  @doc "The public class name for an operation's sample, so the file is `Name.java`."
  def class_name(<<first::binary-size(1), rest::binary>>), do: String.upcase(first) <> rest

  def render(%Request{} = request) do
    url = request.url <> Samples.query_string(request.query)

    lines =
      ["// JDK 17 or newer."] ++
        Enum.map(imports(request), &"import #{&1};") ++
        [
          "",
          "public class #{class_name(request.operation_id)} {",
          "    public static void main(String[] args) throws Exception {"
        ] ++
        body_declaration(request.body) ++
        idempotency_note(request) ++
        [
          "        HttpRequest request = HttpRequest.newBuilder()",
          "            .uri(URI.create(#{Jason.encode!(url)}))"
        ] ++
        Enum.map(headers(request), &"            .header(#{&1})") ++
        [
          "            #{method_call(request)}",
          "            .build();",
          "",
          "        HttpResponse<String> response =",
          "            HttpClient.newHttpClient().send(request, HttpResponse.BodyHandlers.ofString());",
          "        System.out.println(response.statusCode());",
          "        System.out.println(response.body());",
          "    }",
          "}"
        ]

    Enum.join(lines, "\n") <> "\n"
  end

  defp imports(request) do
    Enum.sort(
      [
        "java.net.URI",
        "java.net.http.HttpClient",
        "java.net.http.HttpRequest",
        "java.net.http.HttpResponse"
      ] ++
        if(match?({:csv, _}, request.body),
          do: ["java.nio.file.Files", "java.nio.file.Path"],
          else: []
        ) ++ if(request.idempotent?, do: ["java.util.UUID"], else: [])
    )
  end

  defp headers(request) do
    ["\"Authorization\", \"Bearer \" + System.getenv(\"TD_API_KEY\")"] ++
      if(request.idempotent?,
        do: ["\"Idempotency-Key\", UUID.randomUUID().toString()"],
        else: []
      ) ++
      case request.body do
        {:json, _} -> ["\"Content-Type\", \"application/json\""]
        {:csv, _} -> ["\"Content-Type\", \"text/csv\""]
        nil -> []
      end
  end

  defp idempotency_note(%Request{idempotent?: true}),
    do: [
      "        // Store the Idempotency-Key with your ERP transaction and reuse it when retrying."
    ]

  defp idempotency_note(_request), do: []

  defp body_declaration(nil), do: []

  defp body_declaration({:json, value}) do
    json =
      value
      |> Jason.encode!(pretty: true)
      |> String.split("\n")
      |> Enum.map(&("            " <> &1))

    ["        String body = \"\"\""] ++ json ++ ["            \"\"\";"]
  end

  defp body_declaration({:csv, _}),
    do: ["        String body = Files.readString(Path.of(\"#{Samples.csv_file()}\"));"]

  defp method_call(%Request{method: :get}), do: ".GET()"

  defp method_call(%Request{method: :delete}), do: ".DELETE()"

  defp method_call(%Request{method: :post, body: nil}),
    do: ".POST(HttpRequest.BodyPublishers.noBody())"

  defp method_call(%Request{method: :post}),
    do: ".POST(HttpRequest.BodyPublishers.ofString(body))"

  defp method_call(%Request{method: :patch}),
    do: ".method(\"PATCH\", HttpRequest.BodyPublishers.ofString(body))"
end
