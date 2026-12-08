defmodule ThamaniDawaWeb.MCP.Config do
  @moduledoc """
  Settings for the docs MCP endpoint, read from
  `config :thamani_dawa, ThamaniDawaWeb.MCP` (set from environment variables in
  `config/runtime.exs`). Every key has a default, so tests and iex need no setup.
  """

  @defaults [
    # Requests per client IP per window.
    rate_limit: 60,
    rate_window_ms: 60_000,
    # Largest accepted JSON-RPC request body.
    max_body_bytes: 32_768,
    # Largest accepted tool result (text and structured content together).
    max_result_bytes: 100_000,
    # The same for the API server, whose results are API responses (up to 100 items a page).
    api_max_result_bytes: 1_000_000,
    # Extra browser origins (for example "https://claude.ai") besides the app's own hosts.
    allowed_origins: [],
    # Reverse proxies in front of the app that append to x-forwarded-for. 0 trusts only the socket.
    trusted_proxy_hops: 0
  ]

  def get(key), do: Keyword.fetch!(settings(), key)

  def settings do
    Keyword.merge(@defaults, Application.get_env(:thamani_dawa, ThamaniDawaWeb.MCP, []))
  end
end
