# ThamaniDawa

ThamaniDawa is a Phoenix 1.8 application for running a tenant-scoped pharmacy and diagnostic lab operation. It gives an organization admin a team/site setup area, pharmacists a stock and prescription-dispensing portal, and lab technicians a lab-order/result-verification portal.

Major areas:

- Public home, login, signup, and invite-acceptance flows
- Organization admin for team invites and site management
- Organization catalogue, suppliers, central stock, dispatch, requisitions, sites, team, dashboards, and earnings
- Pharmacy stock receipt/browse/scan, requisitions, patients, prescriptions, FEFO dispensing, quick sales, payments, and receipts
- Lab test catalogue, stock receipt/browse/scan, requisitions, patients, orders, specimens, results/amendments, consumable usage, and payments

## Prerequisites

- Elixir: `~> 1.15` from `mix.exs`
- Erlang/OTP: no `.tool-versions` pin is committed; use an OTP release compatible with Elixir 1.15+
- PostgreSQL with local credentials from `config/dev.exs`: user `postgres`, password `postgres`, host `localhost`
- Node is only needed indirectly for Phoenix asset tooling; assets are built through the Mix-managed esbuild and Tailwind packages

## Setup

```sh
mix setup
```

This installs dependencies, creates/migrates the database, runs `priv/repo/seeds.exs`, installs asset tools if missing, and builds assets.

## Run

```sh
mix phx.server
```

Open http://localhost:4000. The runtime `PORT` env var can override the port; dev defaults to `4000`.

## Continue with GS1 Kenya

Companies can register and sign in with their GS1 Kenya account. Their API key
is fetched automatically. The buttons stay hidden until this is set up:

1. In GS1 Admin, open AI Ops > SSO Websites and add this app with the callback
   `http://localhost:5780/auth/gs1/callback`. Tick the API services listed in
   [docs/AUTH.md](docs/AUTH.md).
2. Set these in `.env`, using the client ID and secret you were given:

   ```
   GS1_OIDC_ISSUER=http://localhost:8000
   GS1_OIDC_CLIENT_ID=
   GS1_OIDC_CLIENT_SECRET=
   GS1_OIDC_REDIRECT_URI=http://localhost:5780/auth/gs1/callback
   GS1_MEMBER_API_BASE_URL=http://localhost:8000/activate
   ```

3. Run `mix ecto.migrate` and restart.

The issuer and the member API must be the same GS1 Admin: keys issued locally
do not work on the live site. In production use `https://gs1kenya.org` and
`https://gs1kenya.org/activate`, with that site's own client ID and secret.

## Seeded Demo Care Logins

`priv/repo/seeds.exs` creates the rerunnable **Demo Care Pharmacy and Diagnostics**
scenario. Rerunning it restores the demo credentials, valid GS1 identifiers,
future-dated expiries, and generous stock floors while preserving workflow records.
Organization users use password `password` and PIN `1234`.

| Email                   | Roles                                             | Default area     |
| ----------------------- | ------------------------------------------------- | ---------------- |
| `admin@gmail.com`       | Admin, pharmacist, lab technician, distributor    | `/org/dashboard` |
| `pharmacist@gmail.com`  | Pharmacist                                        | `/pharmacy`      |
| `lab@gmail.com`         | Lab technician                                    | `/lab`           |
| `pharmalab@gmail.com`   | Pharmacist and lab technician                     | `/pharmacy`      |
| `distributor@gmail.com` | Distributor                                       | `/distributor`   |

The platform account is `superadmin@gmail.com` / `password123`. The distributor
mobile user is `packer.demo` with PIN `4321`.

## Common Commands

```sh
mix setup              # first-time setup
mix ecto.setup         # create, migrate, and seed the database
mix ecto.reset         # drop the database, then run ecto.setup
mix run priv/repo/seeds.exs
mix phx.server
mix test
mix format
mix credo --strict
mix assets.build
mix assets.deploy
mix precommit
```

`mix precommit` compiles with warnings as errors, checks unused deps, formats, runs Credo, and runs tests. There are no intentionally blocked destructive aliases in this project; `mix ecto.reset` is destructive because it drops the local database.

## Opening a Pull Request

Before opening a pull request:

1. Run `./scripts/check_linters.sh` and fix any formatting, Credo, or test failures.
2. Fill out the pull request summary, changes, and how-to-test sections.
3. Add screenshots or screen recordings for UI changes. Use `N/A` when there are no visual changes.
4. Complete the pull request checklist, including docs, migrations, seeds, and secrets checks when relevant.

### Commit Messages

Use the format `name/what-pr-does` for commit messages.

Examples:

```sh
michael/add-lab-order-filters
sarah/fix-prescription-validation
```

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Domains](docs/DOMAINS.md)
- [Portals](docs/PORTALS.md)
- [Authentication and Authorization](docs/AUTH.md)
- [Data Model](docs/DATA_MODEL.md)
- [Workflows](docs/WORKFLOWS.md)
- [Manual test playbook](docs/MANUAL_TEST_PLAYBOOK.md)
- [Real-world workflow gap analysis](docs/REAL_WORLD_WORKFLOW_GAP_ANALYSIS.md)
- [Environment](docs/ENVIRONMENT.md)
