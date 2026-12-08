defmodule ThamaniDawaWeb.MCP.Dispatch do
  @moduledoc """
  Runs one Partner API request in-process for the API MCP server.

  The request goes through `ThamaniDawaWeb.Endpoint` like any HTTP request on
  the same host, so the host gateway, `PartnerApiAuth`, grant checks,
  idempotency, write limits and controllers all apply unchanged. The only
  difference is that the caller is already authenticated: the integration is
  handed over in `conn.private`, which no HTTP client can set.

  It runs in its own short-lived process so the test adapter's reply message
  never lands in the MCP request's mailbox.
  """

  import Plug.Conn

  @timeout 30_000

  @type response :: %{status: pos_integer(), body: term(), location: String.t() | nil}

  @spec run(map(), map()) :: {:ok, response()} | {:error, String.t()}
  def run(context, request) do
    task = Task.async(fn -> call(context, request) end)

    case Task.yield(task, @timeout) || Task.shutdown(task) do
      {:ok, response} -> {:ok, response}
      _ -> {:error, "The API did not answer in time. Retry; writes are idempotent."}
    end
  end

  defp call(context, request) do
    uri =
      case request.query do
        [] -> request.path
        pairs -> request.path <> "?" <> URI.encode_query(pairs)
      end

    body = if request.body, do: Jason.encode!(request.body), else: ""
    method = request.method |> Atom.to_string() |> String.upcase()

    conn =
      %Plug.Conn{}
      |> Plug.Adapters.Test.Conn.conn(method, uri, body)
      |> Map.merge(%{
        host: context.host,
        scheme: context.scheme,
        port: context.port,
        remote_ip: context.remote_ip
      })
      |> put_req_header("accept", "application/json")
      |> put_req_header("user-agent", "thamani-dawa-mcp")
      |> maybe_header("content-type", request.body && "application/json")
      |> maybe_header("idempotency-key", request.idempotency_key)
      |> put_private(:partner_mcp_integration, context.integration)
      |> ThamaniDawaWeb.Endpoint.call([])

    %{
      status: conn.status,
      body: decode(conn),
      location: conn |> get_resp_header("location") |> List.first()
    }
  end

  defp maybe_header(conn, _name, nil), do: conn
  defp maybe_header(conn, name, value), do: put_req_header(conn, name, value)

  defp decode(%Plug.Conn{resp_body: body}) when body in [nil, ""], do: nil

  defp decode(conn) do
    body = IO.iodata_to_binary(conn.resp_body)

    case Jason.decode(body) do
      {:ok, decoded} -> decoded
      {:error, _reason} -> body
    end
  end
end
