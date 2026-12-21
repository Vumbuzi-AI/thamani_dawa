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

### Demo hosts on td.uzskicorp.agency

The demo runs the same app on subdomains of `td.uzskicorp.agency`, set only through the variables above. Nothing in the code names these hosts.

| Variable | Demo value | Status |
| --- | --- | --- |
| `TD_APP_HOST` | `app.td.uzskicorp.agency` | Decided |
| `TD_DOCS_HOST` | `docs.td.uzskicorp.agency` | Decided |
| `TD_API_HOST` | `api.td.uzskicorp.agency` | Proposal, not decided |
| `TD_SANDBOX_API_HOST` | `sandbox-api.td.uzskicorp.agency` | Proposal, not decided |

These are two levels below the Cloudflare zone, and Cloudflare's free Universal SSL certificate covers only one level (`*.uzskicorp.agency`). The certificate choice is still open, so the demo DNS waits on it.

Session cookies are host-only (no `domain:` option), so a sign-in on the app host is never sent to the docs host. Keep it that way: the docs are public.

To try the demo names on your own machine, map them to the loopback address in `/etc/hosts` and set the variables when you start the server:

```
127.0.0.1 app.td.uzskicorp.agency docs.td.uzskicorp.agency
```

```sh
TD_APP_HOST=app.td.uzskicorp.agency TD_DOCS_HOST=docs.td.uzskicorp.agency MIX_ENV=dev mix phx.server
```

Then open `http://docs.td.uzskicorp.agency:<port>/`, where `<port>` is the port your server runs on (5780 by default, or `PORT` if you set it). Generated links and social image URLs keep that port, and `/login` on the docs host is a 404.

### Adding another surface

1. Add the surface to `@surfaces` in `ThamaniDawaWeb.Hosts` and a `TD_*_HOST` variable in `config/runtime.exs`.
2. Give its routes their own pipeline and add that pipeline to `@allowed_pipelines` in `ThamaniDawaWeb.Plugs.HostGateway`. `HostGatewayTest` fails if a surface has no entry.
3. If the surface serves LiveViews, add its host to `check_origin` in `config/runtime.exs`.

### Docs MCP server

`POST /mcp` on the docs host is a read-only, stateless MCP server over the public docs. It needs no sign-in, has no sessions or streams, and serves only the 15 published operations and their guides. `GET` and `DELETE` return 405.

| Variable | Default | Meaning |
| --- | --- | --- |
| `TD_MCP_RATE_LIMIT` | `60` | Requests per client IP per minute (1 to 100,000). Over the limit returns 429 with `Retry-After`. The count is kept in memory on each node |
| `TD_MCP_ALLOWED_ORIGINS` | none | Comma-separated browser origins allowed besides the app's own four hosts, for example `https://claude.ai`. A request with any other `Origin` header gets 403. Requests with no `Origin` header (CLI and desktop clients) always pass |
| `TD_TRUSTED_PROXY_HOPS` | `0` | Reverse proxies that append to `x-forwarded-for`. At `0` the rate limit keys on the socket address, which behind a proxy is the proxy. Set it to the number of proxies so the limit keys on the real client. Never set it higher than the real number: the client controls the entries on the left |

Fixed caps: request body 32 KiB (413 above), search query 200 characters, 20 search results, tool results 100 KB.

> **Warning: `TD_TRUSTED_PROXY_HOPS`.** Set it to exactly the number of proxies in front of the app that append to `x-forwarded-for`. Too high, and a client can put any address in the header and get a fresh MCP rate-limit bucket on every request. Too low (or `0` behind a proxy), and every client shares the proxy's bucket, so one busy agent rate-limits everyone. Check it again whenever a load balancer or CDN is added or removed.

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

## Sandbox deployments

A sandbox is a separate deployment of the same app, with its own database,
its own partner keys and its own hosts. Partners build against it before they
get production keys.

| Variable | Default | Meaning |
| --- | --- | --- |
| `TD_ENVIRONMENT` | `production` in a release; `sandbox` in local dev | `production` or `sandbox`. Anything else stops the app at boot. Local `mix phx.server` defaults to `sandbox`, so it never calls GS1 Kenya. `GET /partner/v1/me` returns it as `environment`. To let one account work with test calls only, do not change this: an admin turns on **Test mode** on that account's Partner API page (`organizations.partner_test_mode`). |
| `GS1_GRP_API_KEY` | required for GS1 registry checks | The GS1 GRP key used to verify GTINs, company prefixes and GLNs. With no key, those checks fail as a configuration error (the Partner API answers 503) instead of calling GS1 with a shared key. |

When `TD_ENVIRONMENT=sandbox`:

- GS1 member API calls go to `ThamaniDawa.GS1.MemberApiSimulator`, never to
  GS1 Kenya, so `GS1_MEMBER_API_BASE_URL` is ignored. The simulator mints
  check-digit-valid SSCCs and serials under the made-up prefix `6160000`.
- **The simulator keeps its state in memory. It resets when the sandbox
  restarts.** Serials and SSCC contents created before a restart stay in the
  sandbox database but can no longer be read back from the simulator. Run one
  app node per sandbox, since nodes do not share simulator state.
- The API MCP may expose `dispatchShipment` as a write tool (it stays hidden
  in production).

Running a sandbox:

1. Give it its own database (`DATABASE_URL`) and secrets (`SECRET_KEY_BASE`).
   Never point a sandbox at the production database.
2. Set `TD_ENVIRONMENT=sandbox` and its hosts. Point DNS for the sandbox API
   host (`TD_SANDBOX_API_HOST`, for example `sandbox-api.example.com`) and a
   docs or app host at this deployment only. The four `TD_*_HOST` values must
   still differ, so leave `TD_API_HOST` at a name that does not resolve to the
   sandbox.
3. Migrate, then seed a demo organization, admin user and keys:

   ```sh
   TD_ENVIRONMENT=sandbox TD_SANDBOX_PASSWORD=... mix td.sandbox.seed
   ```

   The task refuses to run unless `TD_ENVIRONMENT=sandbox`. It creates the
   organization "Sandbox Pharma" with a plant and a warehouse, the admin
   `sandbox-admin@example.com` (`TD_SANDBOX_EMAIL` to change it), and a
   manufacturer and a distributor integration with every grant their role
   allows. It prints one new key per integration each time it runs; store them
   straight away. Running it again reuses everything else.

Locally, `mix phx.server` runs the app as a sandbox against your dev database.
Set `TD_ENVIRONMENT=production` only when you mean to call GS1 Kenya with the
organization's real member API key.

## MCP OAuth

The API MCP server (`/mcp` on `TD_API_HOST` and `TD_SANDBOX_API_HOST`) takes a
`tdp_` partner key or an OAuth 2.1 access token. The authorization server is
the app host (`TD_APP_HOST`): `/.well-known/oauth-authorization-server`,
`/oauth/register`, `/oauth/authorize` (behind the normal login; an organization
admin picks one integration) and `/oauth/token`. Each API host serves
`/.well-known/oauth-protected-resource`. URLs come from the `TD_*_HOST`
values, so nothing needs setting beyond the hosts.

Access tokens last 10 minutes and are bound to one `/mcp` URL; refresh tokens
last 30 days and rotate on every use. Reusing a spent refresh token or code
revokes everything that authorization issued. Override the lifetimes (seconds)
with `config :thamani_dawa, ThamaniDawa.OAuth, access_ttl: ..., refresh_ttl: ...,
code_ttl: ...`. MCP write tools still need the integration's
`mcp_writes_enabled` flag (`mix td.partner.credentials mcp-writes ID on`).
