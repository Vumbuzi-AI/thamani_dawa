defmodule ThamaniDawaWeb.MCP.JsonRpc do
  @moduledoc """
  Stateless MCP over JSON-RPC 2.0, shared by the docs server and the API server
  (see `ThamaniDawaWeb.MCP.Server`).

  Handles `initialize`, `ping`, `tools/list` and `tools/call`. Notifications are
  accepted and ignored. There are no sessions, server-initiated messages or
  streams, so every request is answered by itself.
  """

  alias ThamaniDawaWeb.MCP.DocsServer

  @versions ["2025-11-25", "2025-06-18", "2025-03-26"]

  # JSON-RPC error codes.
  @parse_error -32_700
  @invalid_request -32_600
  @method_not_found -32_601
  @invalid_params -32_602

  def supported_versions, do: @versions
  def latest_version, do: hd(@versions)

  @doc "The body for a malformed or invalid message with no usable id."
  def error_body(code, message), do: error(nil, code, message)

  def parse_error, do: @parse_error
  def invalid_request, do: @invalid_request

  @doc """
  Handles one decoded JSON-RPC message. Returns `{:reply, map}` to send back as
  JSON, `{:invalid, map}` for a message that is not valid JSON-RPC (HTTP 400), or
  `:accepted` for a notification or client response (HTTP 202, no body).
  """
  @spec handle(term(), module(), term()) :: {:reply, map()} | {:invalid, map()} | :accepted
  def handle(message, server \\ DocsServer, context \\ nil)

  def handle(messages, _server, _context) when is_list(messages),
    do: {:invalid, error(nil, @invalid_request, "Batch requests are not supported.")}

  def handle(%{"jsonrpc" => "2.0", "method" => method} = message, server, context)
      when is_binary(method) do
    case Map.fetch(message, "id") do
      :error ->
        :accepted

      {:ok, id} when is_binary(id) or is_integer(id) ->
        {:reply, request(id, method, Map.get(message, "params"), {server, context})}

      {:ok, _bad_id} ->
        {:invalid, error(nil, @invalid_request, "The id must be a string or an integer.")}
    end
  end

  # A response from the client to a server request. This server sends none.
  def handle(%{"jsonrpc" => "2.0", "id" => _} = message, _server, _context)
      when is_map_key(message, "result") or is_map_key(message, "error"),
      do: :accepted

  def handle(_message, _server, _context),
    do: {:invalid, error(nil, @invalid_request, "Not a valid JSON-RPC 2.0 request.")}

  defp request(id, "initialize", %{} = params, {server, context}) do
    requested = params["protocolVersion"]
    version = if requested in @versions, do: requested, else: latest_version()

    result(id, %{
      "protocolVersion" => version,
      "capabilities" => %{"tools" => %{"listChanged" => false}},
      "serverInfo" => server.info(),
      "instructions" => server.instructions(context)
    })
  end

  defp request(id, "initialize", _params, _server),
    do: error(id, @invalid_params, "initialize needs params with a protocolVersion.")

  defp request(id, "ping", _params, _server), do: result(id, %{})

  defp request(id, "tools/list", _params, {server, context}),
    do: result(id, %{"tools" => server.tools(context)})

  defp request(id, "tools/call", %{"name" => name} = params, {server, context})
       when is_binary(name) do
    arguments = Map.get(params, "arguments") || %{}

    if is_map(arguments) do
      case server.call(name, arguments, context) do
        :unknown ->
          error(id, @invalid_params, "Unknown tool #{inspect(String.slice(name, 0, 64))}.")

        outcome ->
          result(id, tool_result(outcome, server.max_result_bytes()))
      end
    else
      error(id, @invalid_params, "arguments must be an object.")
    end
  end

  defp request(id, "tools/call", _params, _server),
    do: error(id, @invalid_params, "tools/call needs a tool name.")

  defp request(id, method, _params, _server),
    do: error(id, @method_not_found, "Method not found: #{String.slice(method, 0, 64)}.")

  defp tool_result({:ok, text, structured}, max), do: bounded(text, structured, false, max)
  defp tool_result({:error, message}, _max), do: failure(message)

  # A tool that ran but reports a failure the model should read (an API error).
  defp tool_result({:tool_error, text, structured}, max), do: bounded(text, structured, true, max)

  # Results are capped, so one call cannot flood the client's context.
  defp bounded(text, structured, error?, max) do
    if byte_size(text) + byte_size(Jason.encode!(structured)) > max do
      failure("The result is too large. Ask for something narrower (filters or a smaller page).")
    else
      %{
        "content" => [%{"type" => "text", "text" => text}],
        "structuredContent" => structured,
        "isError" => error?
      }
    end
  end

  defp failure(message),
    do: %{"content" => [%{"type" => "text", "text" => message}], "isError" => true}

  defp result(id, result), do: %{"jsonrpc" => "2.0", "id" => id, "result" => result}

  defp error(id, code, message),
    do: %{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => message}}
end
