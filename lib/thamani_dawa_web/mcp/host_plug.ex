defmodule ThamaniDawaWeb.MCP.HostPlug do
  @moduledoc "Routes the main host to public docs MCP and API hosts to authenticated API MCP."
  @behaviour Plug

  alias ThamaniDawaWeb.MCP.{ApiServer, DocsServer}

  @docs_options ThamaniDawaWeb.MCP.Plug.init(server: DocsServer, surfaces: [:app])
  @api_options ThamaniDawaWeb.MCP.Plug.init(server: ApiServer, surfaces: [:api, :sandbox_api])

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    options = if conn.private[:td_surface] == :app, do: @docs_options, else: @api_options
    ThamaniDawaWeb.MCP.Plug.call(conn, options)
  end
end
