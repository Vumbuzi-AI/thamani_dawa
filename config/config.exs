# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :thamani_dawa,
  ecto_repos: [ThamaniDawa.Repo],
  generators: [timestamp_type: :utc_datetime],
  # Accounts allowed to see every registered user, their usage, and to log in
  # as them (`/admin/users`). Matched case-insensitively on email.
  platform_operator_emails: ["gs1@gs1kenya.org"],
  # Demo accounts created by priv/repo/seeds.exs. Hidden from All users so the
  # list and its usage figures show real people only.
  seed_account_emails: [
    "superadmin@gmail.com",
    "admin@gmail.com",
    "pharmacist@gmail.com",
    "lab@gmail.com",
    "pharmalab@gmail.com",
    "distributor@gmail.com",
    "manufacturer@gmail.com",
    "manufacturer-distributor@gmail.com",
    "riverside.admin@gmail.com"
  ]

# Configure the endpoint
config :thamani_dawa, ThamaniDawaWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: ThamaniDawaWeb.ErrorHTML, json: ThamaniDawaWeb.ErrorJSON],
    layout: false,
    root_layout: {ThamaniDawaWeb.Layouts, :root}
  ],
  pubsub_server: ThamaniDawa.PubSub,
  live_view: [signing_salt: "mRZDJjbN"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production, config/runtime.exs switches this to the MailSafi Postal
# adapter used by the medic app. Dev also uses Postal when POSTAL_API_KEY is set.
config :thamani_dawa, ThamaniDawa.Mailer, adapter: Swoosh.Adapters.Local

# Configure the "from" address used on outgoing account emails.
config :thamani_dawa, ThamaniDawa.Accounts.UserNotifier,
  sender_name: "Thamani Dawa",
  sender_email: "noreply@thamanidawa.example"

# Public base URL for assets embedded in outgoing emails. `localhost` is not
# reachable from mail clients, so emails use the platform domain by default.
config :thamani_dawa, :email_asset_base_url, "https://thamanidawa.com"

# Configure how long each kind of auth token stays valid. Centralized here
# so the windows can be tuned per environment without touching code.
config :thamani_dawa, ThamaniDawa.Accounts.UserToken,
  session_validity_in_days: 60,
  session_idle_timeout_in_minutes: 30,
  invite_validity_in_days: 7,
  reset_password_validity_in_days: 1,
  confirm_validity_in_days: 3

# Phone sessions are separate from the browser cookie. The browser token
# dies after 30 idle minutes; a dispenser's phone must not.
config :thamani_dawa, ThamaniDawa.Accounts.MobileSession,
  access_token_hours: 12,
  refresh_token_days: 90

config :thamani_dawa, ThamaniDawa.GtinLookup, base_url: "https://grp.gs1.org"

config :thamani_dawa, ThamaniDawa.Manufacturing.Generation,
  combined_shipper_creation: true,
  gs1_idempotency: true,
  serial_chunk_size: 500,
  max_reconciliation_resends: 3,
  stuck_request_minutes: 5

config :thamani_dawa, Oban,
  repo: ThamaniDawa.Repo,
  queues: [
    epcis: 1,
    gs1: 1,
    gs1_generation: 1,
    ppb: 1,
    kmlttb: 1,
    partner_intake: 2,
    partner_allocation: 2,
    partner_webhooks: 5,
    notifications: 3
  ],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 30},
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(15)},
    {Oban.Plugins.Cron,
     crontab: [
       {"*/2 * * * *", ThamaniDawa.Manufacturing.GenerationSweepWorker},
       {"* * * * *", ThamaniDawa.Partners.Webhooks.JobSweep},
       {"17 3 * * *", ThamaniDawa.Partners.IdempotencyPruner},
       {"*/15 * * * *", ThamaniDawa.ContractManufacturers.RegistrationWorker}
     ]}
  ]

config :thamani_dawa, ThamaniDawa.Epcis.Client,
  capture_path: "/api/integration/facility/events",
  distributor_capture_path: "/api/integration/supplier/events",
  distributor_api_key: nil,
  manufacturer_capture_path: "/api/integration/manufacturer/events",
  manufacturer_api_key: nil,
  enabled: false

config :thamani_dawa, ThamaniDawa.Epcis.Urn, default_prefix_length: 7

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  thamani_dawa: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --external:path --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ],
  # The public developer docs: their own script and plain CSS (no Tailwind),
  # written to priv/static/assets/docs/docs.{js,css}.
  docs: [
    args:
      ~w(js/docs.js css/docs.css --bundle --target=es2022 --outdir=../priv/static/assets/docs --entry-names=[name] --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  thamani_dawa: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [
    :request_id,
    :gs1_sub,
    :email_verified,
    :organization_id_present,
    :organization_name_present,
    :can_manage_api,
    :organization_id,
    :expected_organization_id,
    :returned_organization_id,
    :api_key_present,
    :status,
    :reason,
    :gcp,
    :response
  ]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Distributor shipment workflow. Staff download the mobile app from /download-app.

# Serialisation pricing and invoice issuer details are PLACEHOLDERS pending
# confirmation — see ThamaniDawa.Distributor.Pricing for every setting.
config :thamani_dawa, ThamaniDawa.Distributor.Pricing,
  prepay_tiers: [{1, "2.00"}, {10_000, "1.50"}, {100_000, "1.00"}],
  flex_rate: "2.50",
  vat_rate: "0.16",
  minimum_prepay_quantity: 100,
  flex_cycle_days: 30,
  buffer_limit: 500

config :thamani_dawa, :distributor_invoice_issuer, %{
  name: "Thamani Dawa",
  address: "Nairobi, Kenya",
  email: "billing@thamanidawa.example",
  pin: "P000000000X",
  paybill: "000000",
  bank: "Bank details to be confirmed"
}

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
