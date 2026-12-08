defmodule ThamaniDawaWeb.Hosts do
  @moduledoc """
  The hostnames this app answers on, and the public URLs built from them.

  One Phoenix app serves several *surfaces*, told apart by the request host:

    * `:app`         the portal and marketing site (the default, see below)
    * `:docs`        the public developer docs
    * `:api`         the Partner API (production)
    * `:sandbox_api` the Partner API sandbox host

  Hosts come from `config :thamani_dawa, #{inspect(__MODULE__)}`, which
  `config/runtime.exs` fills from `TD_APP_HOST`, `TD_DOCS_HOST`, `TD_API_HOST`
  and `TD_SANDBOX_API_HOST`. A request whose host matches none of the docs or
  API hosts (`localhost`, an IP, a health check, a platform hostname) is the
  `:app` surface, so existing behaviour never changes for unknown hosts.

  Docs routes are scoped in the router with `host: "docs."`, so the configured
  docs host must start with `docs.`. `config/runtime.exs` enforces that.
  """

  @surfaces [:app, :docs, :api, :sandbox_api]

  @type surface :: :app | :docs | :api | :sandbox_api

  @doc "All surfaces."
  def surfaces, do: @surfaces

  @doc "The configured host for a surface."
  @spec host(surface()) :: String.t()
  def host(surface) when surface in @surfaces do
    config() |> Keyword.fetch!(surface) |> normalize()
  end

  @doc """
  Classifies a request host. Matching ignores case and a trailing dot. Anything
  that is not a configured docs or API host is the `:app` surface.
  """
  @spec surface(String.t() | nil) :: surface()
  def surface(host) when is_binary(host) do
    host = normalize(host)

    Enum.find([:docs, :api, :sandbox_api], :app, &(host(&1) == host))
  end

  def surface(_host), do: :app

  @doc """
  The public URL of a surface, with an optional path. The scheme and port come
  from the endpoint's `url:` config. With no scheme configured, production
  (which forces SSL) uses https and dev/test use http; a dev port is kept, the
  default ports 443 and 80 are omitted.
  """
  @spec url(surface(), String.t()) :: String.t()
  def url(surface, path \\ "") when surface in @surfaces and is_binary(path) do
    endpoint = Application.get_env(:thamani_dawa, ThamaniDawaWeb.Endpoint, [])
    endpoint_url = endpoint[:url] || []
    scheme = endpoint_url[:scheme] || if(endpoint[:force_ssl], do: "https", else: "http")

    port =
      endpoint_url[:port] ||
        if(scheme == "https", do: 443, else: get_in(endpoint, [:http, :port]))

    "#{scheme}://#{host(surface)}#{port_suffix(scheme, port)}#{path}"
  end

  @doc "Whether `/developers` on the app host redirects to the docs host."
  @spec redirect_developers?() :: boolean()
  def redirect_developers?, do: Keyword.get(config(), :redirect_developers, false) == true

  defp port_suffix("https", 443), do: ""
  defp port_suffix("http", 80), do: ""
  defp port_suffix(_scheme, port) when is_integer(port), do: ":#{port}"
  defp port_suffix(_scheme, _port), do: ""

  defp normalize(host), do: host |> String.downcase() |> String.trim_trailing(".")

  defp config, do: Application.fetch_env!(:thamani_dawa, __MODULE__)
end
