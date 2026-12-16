defmodule ThamaniDawaWeb.Plugs.HostGateway do
  @moduledoc """
  Keeps each public host on its own surface.

  The router matches on path (and, for docs, a `host:` scope), so without a
  gateway every route would answer on every host: the docs host would serve
  `/login` and the API host would serve the marketing site. This plug looks the
  request up in the router and lets it through only when the matched route was
  declared for the host's surface:

    * docs host:           routes behind `:docs_html`, `:docs_asset` or `:docs_mcp`
    * API and sandbox API: routes behind `:partner_api`

  Everything else on those hosts is a 404 (a JSON error envelope on API hosts).
  The `:app` surface is not restricted, so the portal and the existing
  `/partner/v1` path on the app host work as before.

  It runs before body parsing, so rejected requests are never parsed. The
  surface is stored in `conn.private[:td_surface]`, and `conn.host` is
  lower-cased so the router's docs `host:` scope matches whatever the client
  sent.
  """

  import Plug.Conn

  alias ThamaniDawaWeb.{Hosts, Router}
  alias ThamaniDawaWeb.Partner.V1.ErrorJSON

  @allowed_pipelines %{
    docs: [:docs_html, :docs_asset, :docs_mcp],
    api: [:partner_api, :api_mcp],
    sandbox_api: [:partner_api, :api_mcp]
  }

  @doc """
  The router pipelines each restricted surface may reach. Every surface except
  `:app` must have an entry, so a new surface cannot ship open by accident (the
  gateway test checks this against `Hosts.surfaces/0`).
  """
  @spec allowed_pipelines() :: %{atom() => [atom()]}
  def allowed_pipelines, do: @allowed_pipelines

  def init(opts), do: opts

  def call(conn, _opts) do
    # Host names are case-insensitive, but the router's `host:` scopes match
    # exactly, so normalise before anything else looks at the host.
    conn = normalize_host(conn)
    surface = Hosts.surface(conn.host)
    conn = put_private(conn, :td_surface, surface)

    if surface == :app or allowed?(surface, conn) do
      conn
    else
      reject(conn, surface)
    end
  end

  defp normalize_host(%Plug.Conn{host: host} = conn) when is_binary(host),
    do: %{conn | host: String.downcase(host)}

  defp normalize_host(conn), do: conn

  defp allowed?(surface, conn) do
    case Phoenix.Router.route_info(
           Router,
           lookup_method(conn.method),
           conn.request_path,
           conn.host
         ) do
      %{pipe_through: pipelines} -> Enum.any?(pipelines, &(&1 in @allowed_pipelines[surface]))
      :error -> false
    end
  end

  # Plug.Head turns HEAD into GET later in the endpoint; mirror that here.
  defp lookup_method("HEAD"), do: "GET"
  defp lookup_method(method), do: method

  defp reject(conn, surface) when surface in [:api, :sandbox_api],
    do: ErrorJSON.send(conn, :not_found)

  defp reject(conn, :docs) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(404, "Not found")
    |> halt()
  end
end
