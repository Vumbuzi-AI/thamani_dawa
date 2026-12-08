defmodule ThamaniDawaWeb.MCP.DocsServer do
  @moduledoc "The public docs MCP server: no sign-in, the tools in `ThamaniDawaWeb.MCP.DocsTools`."

  @behaviour ThamaniDawaWeb.MCP.Server

  alias ThamaniDawaWeb.MCP.{Config, DocsTools}

  @info %{
    "name" => "thamani-dawa-docs",
    "title" => "Thamani Dawa Partner API docs",
    "version" => "1.0.0"
  }

  @instructions """
  Read-only documentation for the Thamani Dawa Partner API v1. \
  Operations marked planned are designed but not available yet. \
  Start with list_operations or search_docs. Use get_operation for one operation, \
  generate_sample for cURL, Python, Node.js or Java code, and explain_error for an error code. \
  This server needs no credentials and cannot call the API.\
  """

  @impl true
  def info, do: @info

  @impl true
  def instructions(_context), do: @instructions

  @impl true
  def tools(_context), do: DocsTools.definitions()

  @impl true
  def call(name, arguments, _context) do
    if DocsTools.tool?(name), do: DocsTools.call(name, arguments), else: :unknown
  end

  @impl true
  def max_result_bytes, do: Config.get(:max_result_bytes)

  @impl true
  def authenticate(_conn), do: {:ok, nil}
end
