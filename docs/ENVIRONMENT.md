# Environment

## Development

Configuration source: `config/dev.exs`.

| Setting | Value | Required | Notes |
| --- | --- | --- | --- |
| Database username | `postgres` | Yes | Local Postgres user |
| Database password | `postgres` | Yes | Local Postgres password |
| Database host | `localhost` | Yes | Local Postgres host |
| Database name | `thamani_dawa_dev` | Yes | Created by `mix ecto.setup` |
| Endpoint IP | `127.0.0.1` | Yes | Loopback only |
| Endpoint port | `4000` | No | Set in `runtime.exs` through `PORT`, defaults to `4000` |
| `secret_key_base` | committed dev secret | Yes | Dev only |
| `dev_routes` | `true` | No | Enables LiveDashboard and mailbox |
| `POSTAL_API_KEY` | No | unset | Enables real MailSafi Postal delivery; otherwise emails stay in `/dev/mailbox` |
| `POSTAL_API_URL` | No | `https://postalmail.mailsafi.com/api/v1/send/message` | Full send endpoint or bare Postal base URL |
| `POSTAL_FROM_ADDRESS` | No | `noreply@thamanidawa.example` | From address on outgoing mail |
| `POSTAL_FROM_NAME` | No | `Thamani Dawa` | From name on outgoing mail |
| `EMAIL_ASSET_BASE_URL` | No | `https://thamanidawa.com` | Public base URL for images embedded in emails |

Dev uses file watchers for Mix-managed esbuild and Tailwind.

## Test

Configuration source: `config/test.exs`.

| Setting | Value | Required | Notes |
| --- | --- | --- | --- |
| Database name | `thamani_dawa_test#{MIX_TEST_PARTITION}` | Yes | Supports partitioned tests |
| Endpoint port | `4002` | No | Server disabled by default |
| Mailer | `Swoosh.Adapters.Test` | Yes | No real email delivery |
| `MIX_TEST_PARTITION` | unset by default | Optional | Used by CI/test partitioning |

## Production Runtime

Configuration source: `config/runtime.exs` when `config_env() == :prod`.

| Env var | Required | Default | Purpose |
| --- | --- | --- | --- |
| `DATABASE_URL` | Yes | none | Ecto database URL, e.g. `ecto://USER:PASS@HOST/DATABASE` |
| `SECRET_KEY_BASE` | Yes | none | Signs/encrypts cookies and LiveView data |
| `PORT` | No | `4000` | HTTP listen port |
| `POOL_SIZE` | No | `10` | Repo connection pool size |
| `ECTO_IPV6` | No | false | Enables IPv6 socket options when `true` or `1` |
| `DNS_CLUSTER_QUERY` | No | nil | DNS clustering query |
| `PHX_SERVER` | No | false | Starts endpoint server in releases |
| `POSTAL_API_KEY` | Yes | none | MailSafi Postal server API key (same provider as medic) |
| `POSTAL_API_URL` | No | `https://postalmail.mailsafi.com/api/v1/send/message` | Full send endpoint or bare Postal base URL |
| `POSTAL_FROM_ADDRESS` | No | `noreply@thamanidawa.example` | From address on outgoing mail |
| `POSTAL_FROM_NAME` | No | `Thamani Dawa` | From name on outgoing mail |

The production endpoint URL is `https://` plus `TD_APP_HOST` (`thamanidawa.com` by default).

## Hostnames for the app, docs and partner API

One Phoenix app answers on several hosts and `ThamaniDawaWeb.Plugs.HostGateway` keeps each host on its own surface. Requests on a host that matches none of the docs or API hosts (localhost, an IP, a platform hostname, a health check) are treated as the app.

| Variable | Production default | Dev/test default | Surface |
| --- | --- | --- | --- |
| `TD_APP_HOST` | `thamanidawa.com` | `localhost` | Portal and marketing site, plus the existing `/partner/v1` and `/developers` paths |
| `TD_DOCS_HOST` | `docs.thamanidawa.com` | `docs.localhost` | Public developer docs: `/`, `/openapi.yaml` and the `/mcp` docs MCP server. Must start with `docs.` |
| `TD_API_HOST` | `api.thamanidawa.com` | `api.localhost` | Partner API, `/partner/v1` only |
| `TD_SANDBOX_API_HOST` | `sandbox-api.thamanidawa.com` | `sandbox-api.localhost` | Partner API sandbox host, `/partner/v1` only |
| `TD_DOCS_REDIRECT_DEVELOPERS` | false | false | When `1` or `true`, `/developers` and `/developers/openapi.yaml` on the app host redirect (301) to the docs host |

Startup fails if `TD_DOCS_HOST` does not start with `docs.`, or if any two of the four hosts are the same. The docs and API hosts are not restricted in how the app host behaves: on the docs host and the API hosts, paths outside their surface return 404. Production also accepts LiveView sockets from the app and docs hosts (`check_origin`). Browsers resolve `*.localhost` to the loopback address, so `http://docs.localhost:5780` works in dev.

### Docs MCP server

`POST /mcp` on the docs host is a read-only, stateless MCP server over the public docs. It needs no sign-in, has no sessions or streams, and serves only the 15 published operations and their guides. `GET` and `DELETE` return 405.

| Variable | Default | Meaning |
| --- | --- | --- |
| `TD_MCP_RATE_LIMIT` | `60` | Requests per client IP per minute (1 to 100,000). Over the limit returns 429 with `Retry-After`. The count is kept in memory on each node |
| `TD_MCP_ALLOWED_ORIGINS` | none | Comma-separated browser origins allowed besides the app's own four hosts, for example `https://claude.ai`. A request with any other `Origin` header gets 403. Requests with no `Origin` header (CLI and desktop clients) always pass |
| `TD_TRUSTED_PROXY_HOPS` | `0` | Reverse proxies that append to `x-forwarded-for`. At `0` the rate limit keys on the socket address, which behind a proxy is the proxy. Set it to the number of proxies so the limit keys on the real client. Never set it higher than the real number: the client controls the entries on the left |

Fixed caps: request body 32 KiB (413 above), search query 200 characters, 20 search results, tool results 100 KB.

Production also enables SSL forcing in `config/prod.exs`, sends mail through MailSafi Postal via `Swoosh.Adapters.Postal` with `Swoosh.ApiClient.Req`, and expects static assets to be digested with `mix assets.deploy`.

## Mix Aliases

| Alias | Commands |
| --- | --- |
| `mix setup` | `deps.get`, `ecto.setup`, `assets.setup`, `assets.build` |
| `mix ecto.setup` | `ecto.create`, `ecto.migrate`, `run priv/repo/seeds.exs` |
| `mix ecto.reset` | `ecto.drop`, `ecto.setup` |
| `mix test` | `ecto.create --quiet`, `ecto.migrate --quiet`, `test` |
| `mix assets.setup` | install Tailwind and esbuild if missing |
| `mix assets.build` | compile, Tailwind build, esbuild build |
| `mix assets.deploy` | minified Tailwind/esbuild and `phx.digest` |
| `mix precommit` | warnings-as-errors compile, unused dep check, format, Credo, tests |

No aliases are intentionally blocked or overridden. `mix ecto.reset` is intentionally destructive because it drops the local database before rebuilding it.
