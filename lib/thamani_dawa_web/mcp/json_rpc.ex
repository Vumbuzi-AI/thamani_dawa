defmodule ThamaniDawaWeb.MCP.JsonRpc do
  @moduledoc """
  Stateless MCP over JSON-RPC 2.0 for the docs server.

  Handles `initialize`, `ping`, `tools/list` and `tools/call`. Notifications are
  accepted and ignored. There are no sessions, server-initiated messages or
  streams, so every request is answered by itself.
  """

  alias ThamaniDawaWeb.MCP.{Config, DocsTools}

  @versions ["2025-11-25", "2025-06-18", "2025-03-26"]
  @server_info %{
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
  @spec handle(term()) :: {:reply, map()} | {:invalid, map()} | :accepted
  def handle(messages) when is_list(messages),
    do: {:invalid, error(nil, @invalid_request, "Batch requests are not supported.")}

  def handle(%{"jsonrpc" => "2.0", "method" => method} = message) when is_binary(method) do
    case Map.fetch(message, "id") do
      :error ->
        :accepted

      {:ok, id} when is_binary(id) or is_integer(id) ->
        {:reply, request(id, method, Map.get(message, "params"))}

      {:ok, _bad_id} ->
        {:invalid, error(nil, @invalid_request, "The id must be a string or an integer.")}
    end
  end

  # A response from the client to a server request. This server sends none.
  def handle(%{"jsonrpc" => "2.0", "id" => _} = message)
      when is_map_key(message, "result") or is_map_key(message, "error"),
      do: :accepted

  def handle(_message),
    do: {:invalid, error(nil, @invalid_request, "Not a valid JSON-RPC 2.0 request.")}

  defp request(id, "initialize", %{} = params) do
    requested = params["protocolVersion"]
    version = if requested in @versions, do: requested, else: latest_version()

    result(id, %{
      "protocolVersion" => version,
      "capabilities" => %{"tools" => %{"listChanged" => false}},
      "serverInfo" => @server_info,
      "instructions" => @instructions
    })
  end

  defp request(id, "initialize", _params),
    do: error(id, @invalid_params, "initialize needs params with a protocolVersion.")

  defp request(id, "ping", _params), do: result(id, %{})

  defp request(id, "tools/list", _params), do: result(id, %{"tools" => DocsTools.definitions()})

  defp request(id, "tools/call", %{"name" => name} = params) when is_binary(name) do
    arguments = Map.get(params, "arguments", %{})

    cond do
      not is_map(arguments) ->
        error(id, @invalid_params, "arguments must be an object.")

      not DocsTools.tool?(name) ->
        error(id, @invalid_params, "Unknown tool #{inspect(String.slice(name, 0, 64))}.")

      true ->
        result(id, tool_result(name, arguments))
    end
  end

  defp request(id, "tools/call", _params),
    do: error(id, @invalid_params, "tools/call needs a tool name.")

  defp request(id, method, _params),
    do: error(id, @method_not_found, "Method not found: #{String.slice(method, 0, 64)}.")

  defp tool_result(name, arguments) do
    case DocsTools.call(name, arguments) do
      {:ok, text, structured} -> bounded(text, structured)
      {:error, message} -> failure(message)
    end
  end

  # Results are capped. Docs are small, so hitting the cap means a bug or an odd request.
  defp bounded(text, structured) do
    max = Config.get(:max_result_bytes)

    if byte_size(text) + byte_size(Jason.encode!(structured)) > max do
      failure("The result is too large. Ask for something narrower.")
    else
      %{
        "content" => [%{"type" => "text", "text" => text}],
        "structuredContent" => structured,
        "isError" => false
      }
    end
  end

  defp failure(message),
    do: %{"content" => [%{"type" => "text", "text" => message}], "isError" => true}

  defp result(id, result), do: %{"jsonrpc" => "2.0", "id" => id, "result" => result}

  defp error(id, code, message),
    do: %{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => message}}
end
