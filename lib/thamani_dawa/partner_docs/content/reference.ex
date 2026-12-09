defmodule ThamaniDawa.PartnerDocs.Content.Reference do
  @moduledoc false

  alias ThamaniDawa.PartnerDocs.{Samples, Spec}
  alias ThamaniDawa.PartnerDocs.Spec.Operation

  def title(%Operation{status: :planned, id: id}), do: id <> " (planned)"
  def title(%Operation{id: id}), do: id

  def summary(%Operation{status: :planned} = op),
    do: "Planned, not available yet. #{op.summary} (#{method(op)} #{op.path})"

  def summary(%Operation{} = op), do: "#{op.summary} (#{method(op)} #{op.path})"

  defp method(%Operation{method: method}), do: method |> to_string() |> String.upcase()

  @doc "The Markdown reference for one operation."
  @spec markdown(Operation.t()) :: String.t()
  def markdown(%Operation{} = op) do
    [
      "# #{title(op)}",
      "`#{method(op)} /partner/v1#{op.path}`",
      status_note(op),
      op.summary,
      op.description,
      facts(op),
      parameters(op),
      request_body(op),
      responses(op),
      samples(op)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  defp status_note(%Operation{status: :planned}),
    do:
      "**Status: planned.** Not available yet. Calls to this path return 404 until it ships, and the shape may change."

  defp status_note(_op), do: nil

  defp facts(op) do
    [
      "- Roles: #{Enum.map_join(op.roles, ", ", &to_string/1)}",
      "- Grants needed: #{if op.grants == [], do: "none", else: Enum.join(op.grants, ", ")}",
      "- Idempotency-Key: #{if op.idempotent?, do: "required", else: "not used"}"
    ]
    |> Enum.join("\n")
  end

  defp parameters(%Operation{parameters: params}) do
    case Enum.reject(params, &(&1["name"] == "Idempotency-Key")) do
      [] ->
        nil

      params ->
        rows = Enum.map(params, &parameter_row/1)

        "## Parameters\n\n" <>
          Enum.join(
            ["| Name | In | Required | Description |", "| --- | --- | --- | --- |" | rows],
            "\n"
          )
    end
  end

  defp parameter_row(param) do
    required = if param["required"], do: "yes", else: "no"

    description =
      String.replace(to_string(param["description"]), ["|", "\n"], fn
        "|" -> "\\|"
        "\n" -> " "
      end)

    "| `#{param["name"]}` | #{param["in"]} | #{required} | #{description} |"
  end

  defp request_body(%Operation{request_body: nil}), do: nil

  defp request_body(%Operation{request_body: %{"content" => content} = body}) do
    lines =
      for {media, spec} <- Enum.sort_by(content, &elem(&1, 0)) do
        schema = schema_name(spec["schema"])
        examples = spec |> Map.get("examples", %{}) |> Map.keys() |> Enum.sort()

        "- `#{media}`" <>
          if(schema, do: ", schema `#{schema}`", else: "") <>
          if(examples == [], do: "", else: ", named examples: #{Enum.join(examples, ", ")}")
      end

    Enum.join(
      ["## Request body", body["description"], Enum.join(lines, "\n")] |> Enum.reject(&is_nil/1),
      "\n\n"
    )
  end

  defp responses(%Operation{responses: responses}) do
    rows =
      for {status, response} <- Enum.sort_by(responses, &elem(&1, 0)) do
        description = response |> Spec.resolve() |> Map.get("description", "") |> describe(status)
        "| #{status} | #{String.replace(description, "|", "\\|")} |"
      end

    "## Responses\n\n" <> Enum.join(["| Status | Meaning |", "| --- | --- |" | rows], "\n")
  end

  # Error responses share one envelope. Say which codes the status carries.
  defp describe("Stable error envelope", status) do
    codes =
      for %{status: code_status, code: code} <- Spec.error_codes(),
          Integer.to_string(code_status) == status,
          do: "`#{code}`"

    "Error: " <> Enum.join(codes, ", ")
  end

  defp describe(description, _status), do: description

  defp schema_name(%{"$ref" => "#/components/schemas/" <> name}), do: name
  defp schema_name(_schema), do: nil

  defp samples(op) do
    # The base URL is filled in at runtime by Content, from the configured host.
    case Samples.generate(op, :curl, base_url: "{{TD_API_BASE}}") do
      {:ok, code} -> "## cURL sample\n\n```sh\n#{String.trim_trailing(code)}\n```"
      {:error, _reason} -> nil
    end
  end
end
