defmodule ThamaniDawa.PartnerDocs.Spec do
  @moduledoc """
  The published Partner API contract, parsed from `docs/partner-api/openapi.yaml`.

  The yaml is the single source for the operations, parameters, schemas, grants,
  roles, examples and error codes that the docs, the code samples and the MCP
  servers present. It is read and parsed at compile time, so a malformed file
  fails the build and nothing is parsed per request.

  Only the operations listed in the yaml are published. Other `/partner/v1`
  routes exist in the router but are intentionally out of this contract.

  Grants: `x-grant` is the grant the controller checks first. `x-required-grants`
  lists every grant the operation needs when that is more than one (for example
  bulk import). `Operation.grants` always holds the complete list.
  """

  alias ThamaniDawa.PartnerDocs.Spec.{Operation, Parser}

  @yaml_path Path.expand("../../../docs/partner-api/openapi.yaml", __DIR__)
  @external_resource @yaml_path
  @raw File.read!(@yaml_path)
  @document YamlElixir.read_from_string!(@raw)

  @servers_block "servers:\n  - url: /partner/v1\n"
  unless String.contains?(@raw, @servers_block) do
    raise "openapi.yaml must keep its default `servers:` block (#{inspect(@servers_block)}); " <>
            "ThamaniDawa.PartnerDocs.Spec.openapi_yaml/1 replaces it when serving."
  end

  @operations Parser.operations(@document)

  @schemas @document["components"]["schemas"]

  @error_codes (for entry <- @document["x-error-codes"] do
                  %{code: entry["code"], status: entry["status"], meaning: entry["meaning"]}
                end)

  @doc "The raw yaml, exactly as stored in the repository."
  def raw, do: @raw

  @doc "The parsed OpenAPI document."
  def document, do: @document

  @doc "Every published operation, in file order."
  @spec operations() :: [Operation.t()]
  def operations, do: @operations

  @doc "The published operation ids."
  def operation_ids, do: Enum.map(@operations, & &1.id)

  @doc "Fetches an operation by its `operationId`."
  @spec operation(String.t()) :: {:ok, Operation.t()} | :error
  def operation(id) do
    case Enum.find(@operations, &(&1.id == id)) do
      nil -> :error
      operation -> {:ok, operation}
    end
  end

  @doc """
  The operations an integration with this `role` and these `grants` may call:
  the role must be one the operation allows and every grant it needs must be held.
  """
  @spec for_grants(:distributor | :manufacturer, [String.t()]) :: [Operation.t()]
  def for_grants(role, grants) when role in [:distributor, :manufacturer] do
    held = MapSet.new(grants)

    Enum.filter(@operations, fn op ->
      role in op.roles and Enum.all?(op.grants, &MapSet.member?(held, &1))
    end)
  end

  @doc "The named component schemas."
  def schemas, do: @schemas

  @doc "Resolves a `$ref` (or returns a non-reference value unchanged)."
  def resolve(value), do: Parser.deref(value, @document)

  @doc "The documented error codes: `%{code:, status:, meaning:}`."
  def error_codes, do: @error_codes

  @doc """
  The yaml with its `servers:` block replaced.

  `servers` is a list of `%{url: url}` maps, each optionally with `:description`.
  """
  @spec openapi_yaml([%{required(:url) => String.t(), optional(:description) => String.t()}]) ::
          String.t()
  def openapi_yaml([_ | _] = servers) do
    block =
      "servers:\n" <>
        Enum.map_join(servers, fn server ->
          "  - url: #{server.url}\n" <>
            if(server[:description],
              do: "    description: #{Jason.encode!(server.description)}\n",
              else: ""
            )
        end)

    String.replace(@raw, @servers_block, block, global: false)
  end
end
