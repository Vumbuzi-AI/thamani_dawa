defmodule ThamaniDawa.PartnerDocs.Spec.Operation do
  @moduledoc "One published API operation."

  @enforce_keys [:id, :method, :path]
  defstruct [
    :id,
    :method,
    :path,
    :summary,
    :description,
    :tag,
    :grant,
    status: :live,
    roles: [],
    grants: [],
    parameters: [],
    request_body: nil,
    responses: %{},
    idempotent?: false,
    mcp_read?: false
  ]

  @type t :: %__MODULE__{
          id: String.t(),
          method: :get | :post | :patch | :delete,
          status: :live | :planned,
          path: String.t(),
          summary: String.t() | nil,
          description: String.t() | nil,
          tag: String.t() | nil,
          grant: String.t() | nil,
          roles: [:distributor | :manufacturer],
          grants: [String.t()],
          parameters: [map()],
          request_body: map() | nil,
          responses: %{optional(String.t()) => map()},
          idempotent?: boolean(),
          mcp_read?: boolean()
        }

  @doc "True when the operation is in the router today."
  def live?(%__MODULE__{status: status}), do: status == :live

  @doc """
  True for operations that change state: every non-GET, except a POST the spec
  marks `x-mcp-read: true` (it takes a body but only reads, like `parseScan`).
  MCP serves those as read tools, without the integration's write opt-in.
  """
  def write?(%__MODULE__{mcp_read?: true}), do: false
  def write?(%__MODULE__{method: method}), do: method != :get

  @doc "The path as it appears on the wire, relative to the API base, with params filled in."
  def path_with(%__MODULE__{path: path}, values) when is_map(values) do
    Regex.replace(~r/\{(\w+)\}/, path, fn whole, name ->
      Map.get(values, name, whole)
    end)
  end
end
