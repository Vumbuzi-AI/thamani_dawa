defmodule ThamaniDawa.PartnerDocs.Spec.Parser do
  @moduledoc false
  # Turns the parsed OpenAPI document into `Operation` structs. Lives in its own
  # module because `ThamaniDawa.PartnerDocs.Spec` calls it while compiling.

  alias ThamaniDawa.PartnerDocs.Spec.Operation

  @methods ~w(get post patch delete)

  def operations(document) do
    for {path, item} <- document["paths"],
        method <- @methods,
        op = item[method],
        do: operation(path, method, op, document)
  end

  def deref(%{"$ref" => "#/" <> pointer}, doc) do
    pointer
    |> String.split("/")
    |> Enum.reduce(doc, &Map.fetch!(&2, &1))
    |> deref(doc)
  end

  def deref(other, _doc), do: other

  defp status("live", _id), do: :live
  defp status("planned", _id), do: :planned

  defp status(other, id),
    do: raise("#{id}: x-status must be live or planned, got #{inspect(other)}")

  defp operation(path, method, op, doc) do
    parameters = for p <- op["parameters"] || [], do: deref(p, doc)
    roles = op["x-role"] |> List.wrap() |> Enum.map(&String.to_existing_atom/1)
    grant = op["x-grant"]
    grants = Enum.uniq(Enum.reject([grant | op["x-required-grants"] || []], &is_nil/1))

    %Operation{
      id: op["operationId"],
      status: status(op["x-status"], op["operationId"]),
      method: String.to_existing_atom(method),
      path: path,
      summary: op["summary"],
      description: op["description"],
      tag: op |> Map.get("tags", []) |> List.first(),
      grant: grant,
      roles: roles,
      grants: grants,
      parameters: parameters,
      request_body: op["requestBody"],
      responses: op["responses"] || %{},
      mcp_read?: op["x-mcp-read"] == true,
      idempotent?:
        Enum.any?(parameters, &(&1["name"] == "Idempotency-Key" and &1["in"] == "header"))
    }
  end
end
