defmodule ThamaniDawaWeb.MCP.Server do
  @moduledoc """
  What a stateless MCP server built on `ThamaniDawaWeb.MCP.Plug` and
  `ThamaniDawaWeb.MCP.JsonRpc` provides: its identity and its tools.

  `context` is whatever the server's `authenticate/1` returned for the request
  (`nil` for servers that need no sign-in), so the tool list can depend on the
  caller.
  """

  @type context :: term()
  @type tool_result ::
          {:ok, String.t(), map()} | {:tool_error, String.t(), map()} | {:error, String.t()}

  @doc "`serverInfo` for `initialize`."
  @callback info() :: map()

  @doc "`instructions` for `initialize`."
  @callback instructions(context()) :: String.t()

  @doc "The tools this caller may see, as `tools/list` returns them."
  @callback tools(context()) :: [map()]

  @doc "Runs a tool from `tools/1`. Unknown names return `:unknown`."
  @callback call(name :: String.t(), arguments :: map(), context()) :: tool_result() | :unknown

  @doc "Largest tool result, text and structured content together."
  @callback max_result_bytes() :: pos_integer()

  @doc """
  Checks the request's credentials. `{:ok, context}` lets it through.
  `{:error, :unauthorized}` answers 401 with `WWW-Authenticate`.
  """
  @callback authenticate(Plug.Conn.t()) :: {:ok, context()} | {:error, :unauthorized}

  @doc "The `WWW-Authenticate` value for a 401. Servers without sign-in never send one."
  @callback www_authenticate(Plug.Conn.t()) :: String.t()

  @optional_callbacks www_authenticate: 1
end
