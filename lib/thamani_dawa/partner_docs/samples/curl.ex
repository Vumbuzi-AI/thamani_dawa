defmodule ThamaniDawa.PartnerDocs.Samples.Curl do
  @moduledoc false

  alias ThamaniDawa.PartnerDocs.Samples
  alias ThamaniDawa.PartnerDocs.Samples.Request

  def render(%Request{} = request) do
    url = request.url <> Samples.query_string(request.query)

    lines =
      [
        "curl -X #{method(request.method)}",
        "  #{quote_arg(url)}",
        header("Authorization: Bearer $TD_API_KEY", :raw)
      ] ++
        idempotency(request) ++ body_lines(request.body)

    Enum.join(lines, " \\\n") <> "\n"
  end

  defp method(:get), do: "GET"
  defp method(:post), do: "POST"
  defp method(:patch), do: "PATCH"
  defp method(:delete), do: "DELETE"

  defp idempotency(%Request{idempotent?: true}),
    do: [header("Idempotency-Key: $(uuidgen)", :raw)]

  defp idempotency(_request), do: []

  defp body_lines(nil), do: []

  defp body_lines({:json, value}) do
    [
      header("Content-Type: application/json", :plain),
      "  -d " <> single_quote(indent_body(Jason.encode!(value, pretty: true)))
    ]
  end

  defp body_lines({:csv, _csv}) do
    [
      header("Content-Type: text/csv", :plain),
      "  --data-binary @#{Samples.csv_file()}"
    ]
  end

  # The body sits 2 spaces deeper than `-d '{`; the closing `}'` lines up with `-d`.
  defp indent_body(json) do
    case String.split(json, "\n") do
      [single] -> single
      [first | rest] -> Enum.join([first | Enum.map(rest, &("  " <> &1))], "\n")
    end
  end

  # Headers that contain a shell variable or substitution need double quotes.
  defp header(text, _kind), do: "  -H \"#{text}\""

  defp quote_arg(text), do: "\"#{text}\""

  defp single_quote(text), do: "'" <> String.replace(text, "'", "'\\''") <> "'"
end
