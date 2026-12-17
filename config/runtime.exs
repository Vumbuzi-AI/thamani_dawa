import Config

partner_limit = fn name, default, maximum ->
  case Integer.parse(System.get_env(name, Integer.to_string(default))) do
    {value, ""} when value >= 1 and value <= maximum -> value
    _ -> raise "#{name} must be an integer between 1 and #{maximum}"
  end
end

config :thamani_dawa,
  partner_write_limit: partner_limit.("TD_PARTNER_WRITE_LIMIT", 600, 60_000),
  partner_request_bytes: partner_limit.("TD_PARTNER_REQUEST_BYTES", 1_048_576, 10_485_760)

config :thamani_dawa, ThamaniDawa.QzSigning,
  certificate_path: System.get_env("QZ_CERTIFICATE_PATH", ".qz/digital-certificate.txt"),
  private_key_path: System.get_env("QZ_PRIVATE_KEY_PATH", ".qz/private-key.pem")

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# Load local secrets from a .env file (dev/test only — never committed).
# Production should set real environment variables on the host/platform.
# Drops one pair of surrounding quotes, so PORT="4000" reads as 4000.
unquote_env = fn value ->
  case Regex.run(~r/\A(["'])(.*)\1\z/s, value) do
    [_, _quote, inner] -> inner
    nil -> value
  end
end

if config_env() in [:dev, :test] do
  env_path = Path.join(File.cwd!(), ".env")

  if File.exists?(env_path) do
    env_path
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Enum.each(fn line ->
      case String.split(line, "=", parts: 2) do
        [key, value] -> System.put_env(String.trim(key), unquote_env.(String.trim(value)))
        _ -> :ok
      end
    end)
  end
end

if config_env() == :dev do
  if password = System.get_env("THAMANI_DB_PASSWORD") do
    config :thamani_dawa, ThamaniDawa.Repo, password: password
  end
end

# Hostnames for the surfaces this one app serves (see ThamaniDawaWeb.Hosts).
# Production defaults to thamanidawa.com; dev and test use *.localhost, which
# browsers resolve to the loopback address (try http://docs.localhost:5780).
# Every host can be overridden with its environment variable.
host_env = fn name, prod_default, dev_default ->
  case System.get_env(name) do
    value when value not in [nil, ""] -> String.downcase(String.trim(value))
    _ -> if config_env() == :prod, do: prod_default, else: dev_default
  end
end

td_hosts = [
  app: host_env.("TD_APP_HOST", "thamanidawa.com", "localhost"),
  docs: host_env.("TD_DOCS_HOST", "docs.thamanidawa.com", "docs.localhost"),
  api: host_env.("TD_API_HOST", "api.thamanidawa.com", "api.localhost"),
  sandbox_api:
    host_env.("TD_SANDBOX_API_HOST", "sandbox-api.thamanidawa.com", "sandbox-api.localhost")
]

# Docs routes are scoped with `host: "docs."` in the router.
unless String.starts_with?(td_hosts[:docs], "docs.") do
  raise "TD_DOCS_HOST must start with \"docs.\" (got #{inspect(td_hosts[:docs])})"
end

if td_hosts |> Keyword.values() |> Enum.uniq() |> length() != length(td_hosts) do
  raise "TD_APP_HOST, TD_DOCS_HOST, TD_API_HOST and TD_SANDBOX_API_HOST must all differ"
end

# When true, /developers and /developers/openapi.yaml on the app host redirect
# to the docs host. Off by default so the existing page keeps working until the
# docs host is live.
config :thamani_dawa, ThamaniDawaWeb.Hosts,
  app: td_hosts[:app],
  docs: td_hosts[:docs],
  api: td_hosts[:api],
  sandbox_api: td_hosts[:sandbox_api],
  redirect_developers: System.get_env("TD_DOCS_REDIRECT_DEVELOPERS") in ["1", "true"]

# The public docs MCP endpoint (POST /mcp on the docs host). All optional.
#   TD_MCP_RATE_LIMIT        requests per client IP per minute (default 60)
#   TD_MCP_ALLOWED_ORIGINS   comma-separated browser origins allowed besides the
#                            app's own hosts, e.g. https://claude.ai
#   TD_TRUSTED_PROXY_HOPS    reverse proxies that append to x-forwarded-for
#                            (default 0, which uses the socket address)
mcp_integer = fn name, default, min, max ->
  case System.get_env(name) do
    value when value in [nil, ""] ->
      default

    value ->
      case Integer.parse(value) do
        {number, ""} when number >= min and number <= max -> number
        _ -> raise "#{name} must be an integer from #{min} to #{max} (got #{inspect(value)})"
      end
  end
end

config :thamani_dawa, ThamaniDawaWeb.MCP,
  rate_limit: mcp_integer.("TD_MCP_RATE_LIMIT", 60, 1, 100_000),
  trusted_proxy_hops: mcp_integer.("TD_TRUSTED_PROXY_HOPS", 0, 0, 10),
  allowed_origins:
    "TD_MCP_ALLOWED_ORIGINS"
    |> System.get_env("")
    |> String.split(",", trim: true)
    |> Enum.map(&(&1 |> String.trim() |> String.trim_trailing("/")))
    |> Enum.reject(&(&1 == ""))

# "Continue with GS1 Kenya". Off until the client ID and secret are set.
if config_env() != :test do
  config :thamani_dawa, ThamaniDawa.Gs1Sso,
    enabled: System.get_env("GS1_OIDC_ENABLED", "true") in ~w(true 1 yes),
    issuer: System.get_env("GS1_OIDC_ISSUER", "https://gs1kenya.org"),
    client_id: System.get_env("GS1_OIDC_CLIENT_ID"),
    client_secret: System.get_env("GS1_OIDC_CLIENT_SECRET"),
    redirect_uri: System.get_env("GS1_OIDC_REDIRECT_URI")
end

# Hostnames for the surfaces this one app serves (see ThamaniDawaWeb.Hosts).
# Production defaults to thamanidawa.com; dev and test use *.localhost, which
# browsers resolve to the loopback address (try http://docs.localhost:5780).
# Every host can be overridden with its environment variable.
host_env = fn name, prod_default, dev_default ->
  case System.get_env(name) do
    value when value not in [nil, ""] -> String.downcase(String.trim(value))
    _ -> if config_env() == :prod, do: prod_default, else: dev_default
  end
end

td_hosts = [
  app: host_env.("TD_APP_HOST", "thamanidawa.com", "localhost"),
  docs: host_env.("TD_DOCS_HOST", "docs.thamanidawa.com", "docs.localhost"),
  api: host_env.("TD_API_HOST", "api.thamanidawa.com", "api.localhost"),
  sandbox_api:
    host_env.("TD_SANDBOX_API_HOST", "sandbox-api.thamanidawa.com", "sandbox-api.localhost")
]

# Docs routes are scoped with `host: "docs."` in the router.
unless String.starts_with?(td_hosts[:docs], "docs.") do
  raise "TD_DOCS_HOST must start with \"docs.\" (got #{inspect(td_hosts[:docs])})"
end

if td_hosts |> Keyword.values() |> Enum.uniq() |> length() != length(td_hosts) do
  raise "TD_APP_HOST, TD_DOCS_HOST, TD_API_HOST and TD_SANDBOX_API_HOST must all differ"
end

# When true, /developers and /developers/openapi.yaml on the app host redirect
# to the docs host. Off by default so the existing page keeps working until the
# docs host is live.
config :thamani_dawa, ThamaniDawaWeb.Hosts,
  app: td_hosts[:app],
  docs: td_hosts[:docs],
  api: td_hosts[:api],
  sandbox_api: td_hosts[:sandbox_api],
  redirect_developers: System.get_env("TD_DOCS_REDIRECT_DEVELOPERS") in ["1", "true"]

# The public docs MCP endpoint (POST /mcp on the docs host). All optional.
#   TD_MCP_RATE_LIMIT        requests per client IP per minute (default 60)
#   TD_MCP_ALLOWED_ORIGINS   comma-separated browser origins allowed besides the
#                            app's own hosts, e.g. https://claude.ai
#   TD_TRUSTED_PROXY_HOPS    reverse proxies that append to x-forwarded-for
#                            (default 0, which uses the socket address)
mcp_integer = fn name, default, min, max ->
  case System.get_env(name) do
    value when value in [nil, ""] ->
      default

    value ->
      case Integer.parse(value) do
        {number, ""} when number >= min and number <= max -> number
        _ -> raise "#{name} must be an integer from #{min} to #{max} (got #{inspect(value)})"
      end
  end
end

config :thamani_dawa, ThamaniDawaWeb.MCP,
  rate_limit: mcp_integer.("TD_MCP_RATE_LIMIT", 60, 1, 100_000),
  trusted_proxy_hops: mcp_integer.("TD_TRUSTED_PROXY_HOPS", 0, 0, 10),
  allowed_origins:
    "TD_MCP_ALLOWED_ORIGINS"
    |> System.get_env("")
    |> String.split(",", trim: true)
    |> Enum.map(&(&1 |> String.trim() |> String.trim_trailing("/")))
    |> Enum.reject(&(&1 == ""))

email_asset_base_url =
  case System.get_env("EMAIL_ASSET_BASE_URL") do
    url when is_binary(url) and url != "" -> String.trim_trailing(url, "/")
    _ -> "https://thamanidawa.com"
  end

config :thamani_dawa, :email_asset_base_url, email_asset_base_url

play_store_url = System.get_env("PLAY_STORE_URL")

if is_binary(play_store_url) and play_store_url != "" do
  config :thamani_dawa, :play_store_url, play_store_url
end

# Mail provider: MailSafi Postal, the same provider used by the medic app.
# Swoosh's Postal adapter appends /api/v1/send/message itself, so accept either
# medic's full send endpoint or the bare server base URL in POSTAL_API_URL.
if config_env() != :test do
  postal_api_key =
    case System.get_env("POSTAL_API_KEY") do
      key when is_binary(key) and key != "" ->
        key

      _ ->
        if config_env() == :prod do
          raise """
          environment variable POSTAL_API_KEY is missing.
          Create a MailSafi Postal server API key and expose it to the release.
          """
        end
    end

  postal_api_url =
    case System.get_env("POSTAL_API_URL") do
      url when is_binary(url) and url != "" -> url
      _ -> "https://postalmail.mailsafi.com/api/v1/send/message"
    end

  postal_base_url =
    postal_api_url
    |> String.trim_trailing("/")
    |> String.replace_suffix("/api/v1/send/message", "")

  # Dev falls back to the local mailbox until a key is supplied; production
  # always sends through Postal.
  if config_env() == :prod or not is_nil(postal_api_key) do
    config :thamani_dawa, ThamaniDawa.Mailer,
      adapter: Swoosh.Adapters.Postal,
      api_key: postal_api_key,
      base_url: postal_base_url

    config :swoosh, api_client: Swoosh.ApiClient.Req
  end

  sender_email =
    case System.get_env("POSTAL_FROM_ADDRESS") do
      address when is_binary(address) and address != "" -> address
      _ -> "noreply@thamanidawa.example"
    end

  sender_name =
    case System.get_env("POSTAL_FROM_NAME") do
      name when is_binary(name) and name != "" -> name
      _ -> "Thamani Dawa"
    end

  config :thamani_dawa, ThamaniDawa.Accounts.UserNotifier,
    sender_email: sender_email,
    sender_name: sender_name
end

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/thamani_dawa start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :thamani_dawa, ThamaniDawaWeb.Endpoint, server: true
end

config :thamani_dawa, ThamaniDawa.GtinLookup, api_key: System.get_env("GS1_GRP_API_KEY")
config :thamani_dawa, ThamaniDawa.Grp, api_key: System.get_env("GS1_GRP_API_KEY")

config :thamani_dawa, :google_maps, api_key: System.get_env("GOOGLE_MAPS_API_KEY")

daraja_enabled = System.get_env("DARAJA_ENABLED", "false") in ~w(true 1 yes)
config :thamani_dawa, :daraja_enabled, daraja_enabled

if daraja_enabled do
  config :thamani_dawa, ThamaniDawa.Daraja,
    base_url: System.get_env("DARAJA_BASE_URL", "https://sandbox.safaricom.co.ke"),
    consumer_key: System.get_env("DARAJA_CONSUMER_KEY"),
    consumer_secret: System.get_env("DARAJA_CONSUMER_SECRET"),
    shortcode: System.get_env("DARAJA_SHORTCODE"),
    passkey: System.get_env("DARAJA_PASSKEY"),
    callback_url: System.get_env("DARAJA_CALLBACK_URL"),
    callback_token: System.get_env("DARAJA_CALLBACK_TOKEN"),
    retry: false
end

# Encrypts stored secrets (GS1 and TNT API keys, webhook secrets, mobile PINs).
# Same in every environment, as with `mix phx.server`: EPCIS_CRED_ENCRYPTION_KEY
# if set, otherwise this built-in key. The built-in key is in the repository,
# so it hides secrets from a database dump but not from anyone with the code.
# Changing the key later makes data already encrypted under the old one unreadable.
epcis_cred_key =
  System.get_env("EPCIS_CRED_ENCRYPTION_KEY") || "9ibsDRVZhhbMjD1hJ47dCv+tZZm+171DJvIW2hdz/wg="

config :thamani_dawa, ThamaniDawa.Vault,
  json_library: Jason,
  ciphers: [
    default: {Cloak.Ciphers.AES.GCM, tag: "AES.GCM.V1", key: Base.decode64!(epcis_cred_key)}
  ]

config :thamani_dawa, ThamaniDawa.Epcis.Client,
  base_url: System.get_env("PPB_TNT_BASE_URL"),
  capture_path: System.get_env("PPB_TNT_CAPTURE_PATH", "/api/integration/facility/events"),
  api_key: System.get_env("PPB_TNT_API_KEY"),
  distributor_capture_path:
    System.get_env("PPB_TNT_DISTRIBUTOR_CAPTURE_PATH", "/api/integration/supplier/events"),
  distributor_api_key: System.get_env("PPB_TNT_DISTRIBUTOR_API_KEY"),
  manufacturer_capture_path:
    System.get_env("PPB_TNT_MANUFACTURER_CAPTURE_PATH", "/api/integration/manufacturer/events"),
  manufacturer_api_key: System.get_env("PPB_TNT_MANUFACTURER_API_KEY"),
  # No global on/off switch: whether an organization sends is its own
  # setting (Track & Trace in Settings → Billing, plus its API keys). Sending
  # needs PPB_TNT_BASE_URL, and is always off under `mix test` so the suite
  # never depends on live credentials.
  enabled: config_env() != :test

# TD_ENVIRONMENT: "production" (default) or "sandbox". A sandbox is a separate
# deployment with its own database and keys; its GS1 member API calls go to the
# in-memory simulator instead of GS1 Kenya. See docs/ENVIRONMENT.md.
td_environment =
  case ThamaniDawa.Environment.parse(System.get_env("TD_ENVIRONMENT")) do
    {:ok, environment} ->
      environment

    :error ->
      raise "TD_ENVIRONMENT must be production or sandbox (got #{inspect(System.get_env("TD_ENVIRONMENT"))})"
  end

config :thamani_dawa, :environment, td_environment

# TD_UPLOADS_DIR: where uploaded documents are written. Unset keeps the default,
# priv/static/uploads under the working directory (dev and test). The release
# image sets it to a persistent volume; see ThamaniDawa.Uploads.
case System.get_env("TD_UPLOADS_DIR") do
  dir when dir not in [nil, ""] -> config :thamani_dawa, :uploads_dir, String.trim(dir)
  _ -> :ok
end

# TD_ENVIRONMENT: "production" (default) or "sandbox". A sandbox is a separate
# deployment with its own database and keys; its GS1 member API calls go to the
# in-memory simulator instead of GS1 Kenya. See docs/ENVIRONMENT.md.
td_environment =
  case ThamaniDawa.Environment.parse(System.get_env("TD_ENVIRONMENT")) do
    {:ok, environment} ->
      environment

    :error ->
      raise "TD_ENVIRONMENT must be production or sandbox (got #{inspect(System.get_env("TD_ENVIRONMENT"))})"
  end

config :thamani_dawa, :environment, td_environment

# TD_UPLOADS_DIR: where uploaded documents are written. Unset keeps the default,
# priv/static/uploads under the working directory (dev and test). The release
# image sets it to a persistent volume; see ThamaniDawa.Uploads.
case System.get_env("TD_UPLOADS_DIR") do
  dir when dir not in [nil, ""] -> config :thamani_dawa, :uploads_dir, String.trim(dir)
  _ -> :ok
end

member_api = [
  base_url: System.get_env("GS1_MEMBER_API_BASE_URL")
]

member_api =
  cond do
    config_env() == :test ->
      Keyword.put(member_api, :client, ThamaniDawa.GS1.MemberApiStub)

    td_environment == :sandbox ->
      Keyword.put(member_api, :client, ThamaniDawa.GS1.MemberApiSimulator)

    true ->
      member_api
  end

config :thamani_dawa, ThamaniDawa.GS1.MemberApi, member_api

company_prefix = System.get_env("GS1_COMPANY_PREFIX")

if company_prefix not in [nil, ""] do
  config :thamani_dawa, ThamaniDawa.Gln, company_prefix: company_prefix
end

config :thamani_dawa, ThamaniDawaWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "5780"))]

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :thamani_dawa, ThamaniDawa.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  config :thamani_dawa, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :thamani_dawa, ThamaniDawaWeb.Endpoint,
    url: [host: td_hosts[:app], port: 443, scheme: "https"],
    # LiveView sockets are accepted from the app and docs hosts only.
    check_origin: ["//" <> td_hosts[:app], "//" <> td_hosts[:docs]],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :thamani_dawa, ThamaniDawaWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :thamani_dawa, ThamaniDawaWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :thamani_dawa, ThamaniDawa.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://swoosh.hexdocs.pm/Swoosh.html#module-installation for details.
end

# Server-to-server readiness checks from GS1 Kenya; never exposed to members.
config :thamani_dawa, :gs1_integration_secret, System.get_env("THAMANI_DAWA_INTEGRATION_SECRET")
