import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
# Credentials come from the environment so the local password is not committed.
config :thamani_dawa, ThamaniDawa.Repo,
  username: System.get_env("DB_USERNAME") || "postgres",
  password: System.get_env("DB_PASSWORD") || "postgres",
  hostname: System.get_env("DB_HOST") || "localhost",
  database: "thamani_dawa_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :thamani_dawa, ThamaniDawaWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "iO1JsiXD3SPffcJ5D9UO/9AvjvIo8tdKaYEyLEAcYbR03Blz0hzVKtkd/qXQv3M+",
  server: false

# In test we don't send emails
config :thamani_dawa, ThamaniDawa.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

config :thamani_dawa, ThamaniDawa.GtinLookup,
  api_key: "test-api-key",
  plug: {Req.Test, ThamaniDawa.GtinLookup},
  # Stubbed responses are final: retrying a stubbed 500/transport error would
  # just burn the test's timeout budget on backoff.
  retry: false

config :thamani_dawa, ThamaniDawa.Gs1Sso,
  issuer: "https://gs1.example",
  client_id: "test-client",
  client_secret: "test-secret",
  redirect_uri: "https://app.example/auth/gs1/callback",
  plug: {Req.Test, ThamaniDawa.Gs1Sso}

config :thamani_dawa, ThamaniDawa.Gln, company_prefix: "0614141"

# The GS1 registry is stubbed out so tests never reach the network.
# `ThamaniDawa.Gs1RegistryStub` answers with a licence for every identifier
# it is asked about, unless the identifier is listed under
# `:gs1_unknown_identifiers`.
config :thamani_dawa, ThamaniDawa.Grp,
  api_key: "test-api-key",
  plug: ThamaniDawa.Gs1RegistryStub,
  retry: false

# The PPB facilities register is stubbed out the same way — see
# `ThamaniDawa.PpbRegistryStub` for the canned dataset.
config :thamani_dawa, ThamaniDawa.Ppb,
  plug: ThamaniDawa.PpbRegistryStub,
  retry: false

# The KMLTTB lab facilities register is stubbed out the same way — see
# `ThamaniDawa.KmlttbRegistryStub` for the canned dataset.
config :thamani_dawa, ThamaniDawa.Kmlttb,
  plug: ThamaniDawa.KmlttbRegistryStub,
  retry: false

# Disabled in tests — otherwise a result cached by one test (behind the
# shared, globally-named cache process) could shadow a different stub
# response expected by another test using the same identifier.
config :thamani_dawa, ThamaniDawa.RegistryCache, enabled: false

config :thamani_dawa, ThamaniDawa.Daraja,
  base_url: "https://daraja.test",
  consumer_key: "test-consumer-key",
  consumer_secret: "test-consumer-secret",
  shortcode: "174379",
  passkey: "test-passkey",
  callback_url: "https://example.test/api/mpesa/callback/test-callback-token",
  callback_token: "test-callback-token",
  plug: {Req.Test, ThamaniDawa.Daraja},
  retry: false

config :thamani_dawa, :demo_login_accounts, [
  %{
    id: "superadmin",
    name: "Platform Superadmin",
    role: "Superadmin",
    email: "superadmin@gmail.com",
    password: "password123"
  },
  %{
    id: "admin",
    name: "Amina Kamau",
    role: "Admin",
    email: "admin@gmail.com",
    password: "password"
  },
  %{
    id: "pharmacist",
    name: "Grace Njeri",
    role: "Pharmacist",
    email: "pharmacist@gmail.com",
    password: "password"
  },
  %{
    id: "lab",
    name: "Laban Omondi",
    role: "Lab technician",
    email: "lab@gmail.com",
    password: "password"
  },
  %{
    id: "pharma-lab",
    name: "Zawadi Muthoni",
    role: "Pharmacy + lab",
    email: "pharmalab@gmail.com",
    password: "password"
  },
  %{
    id: "distributor",
    name: "David Mwangi",
    role: "Distributor",
    email: "distributor@gmail.com",
    password: "password"
  },
  %{
    id: "manufacturer",
    name: "Esther Wanjiru",
    role: "Manufacturer",
    email: "manufacturer@gmail.com",
    password: "password"
  },
  %{
    id: "manufacturer-distributor",
    name: "Samuel Kiptoo",
    role: "Manufacturer + distributor",
    email: "manufacturer-distributor@gmail.com",
    password: "password"
  }
]

# Print only warnings and errors during test
config :logger, level: :warning

config :thamani_dawa, ThamaniDawa.Manufacturing.Generation,
  combined_shipper_creation: false,
  gs1_idempotency: false,
  serial_chunk_size: 5_000,
  max_reconciliation_resends: 3,
  stuck_request_minutes: 1,
  reconcile_settle_seconds: 0

config :thamani_dawa, Oban, testing: :manual

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

config :thamani_dawa, Oban, testing: :manual

config :thamani_dawa, ThamaniDawa.Epcis.Client, client: ThamaniDawa.EpcisClientStub

config :thamani_dawa, ThamaniDawa.Partners.Webhooks,
  allow_insecure_urls: true,
  req_options: [plug: {Req.Test, ThamaniDawa.Partners.Webhooks}]

config :thamani_dawa, ThamaniDawa.OAuth.MetadataDocument,
  req_options: [plug: {Req.Test, ThamaniDawa.OAuth.MetadataDocument}]

# Fixtures and the dev seed use the simulator SSCC prefix 6160000; only real
# production deployments refuse simulated (practice-prefix) SSCCs.
config :thamani_dawa, :reject_practice_ssccs, false
