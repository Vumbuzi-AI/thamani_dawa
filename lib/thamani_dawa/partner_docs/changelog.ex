defmodule ThamaniDawa.PartnerDocs.Changelog do
  @moduledoc """
  The Partner API changelog from `priv/partner_docs/changelog.exs`, read at
  compile time. Every route an entry names must be an operation in the spec;
  `unknown_routes/0` lists any that are not, and the test keeps it empty.
  """

  alias ThamaniDawa.PartnerDocs.Spec

  @path Path.expand("../../../priv/partner_docs/changelog.exs", __DIR__)
  @external_resource @path
  {entries, _binding} = Code.eval_file(@path)
  @entries entries

  @type entry :: %{
          date: Date.t() | nil,
          version: String.t(),
          kind: :released | :planned,
          summary: String.t(),
          changes: [{String.t(), [String.t()]}]
        }

  @doc "Entries, planned first, then released newest first."
  @spec entries() :: [entry()]
  def entries, do: @entries

  @doc "Released entries only, newest first (the RSS feed)."
  def released, do: Enum.filter(@entries, &(&1.kind == :released))

  @doc "Routes named in the changelog that are not operations in the spec."
  def unknown_routes do
    known = MapSet.new(Spec.operations(), &route/1)

    for entry <- @entries,
        {_label, routes} <- entry.changes,
        route <- routes,
        not MapSet.member?(known, route),
        do: route
  end

  @doc "The operation for a `\"METHOD /path\"` route, if the spec has one."
  def operation(route) do
    Enum.find(Spec.operations(), &(route(&1) == route))
  end

  defp route(op), do: String.upcase(Atom.to_string(op.method)) <> " " <> op.path
end
