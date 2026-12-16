# Authentication And Authorization

Authentication is implemented in `ThamaniDawaWeb.SessionController` and `ThamaniDawaWeb.UserAuth`.

## User Model

`ThamaniDawa.Accounts.User` stores:

- `organization_id`: required tenant boundary.
- `site_id`: optional default/assigned site.
- `invited_by_id`: optional inviter.
- `name`, `email`, `hashed_password`.
- `hashed_pin`: optional 4-digit secondary-auth PIN hash.
- `role`: `:admin`, `:pharmacist`, or `:lab_technician`.
- `is_active`.

Passwords and PINs are hashed with Bcrypt. Email is globally unique.

## Sessions

Login posts `email` and `password` (team accounts; administrators use GS1 Kenya, see below) to `SessionController.create/2`. On success, `Accounts.generate_user_session_token/1` creates a `users_tokens` row and stores the raw token in the session under `user_token`.

The `:browser` pipeline runs `fetch_current_scope_for_user/2`. That loads the session user and assigns `current_scope`, a `ThamaniDawa.Accounts.Scope` struct containing the user and `organization_id`.

Logout deletes the session token and renews/clears the session.

## GS1 Kenya Sign-In

`Gs1SsoController` and `ThamaniDawa.Gs1Sso` implement "Continue with GS1 Kenya" (OAuth authorization code flow with PKCE). Set the `GS1_OIDC_*` variables; the buttons are hidden until they are set.

- **Two ways in.** Administrators sign in only with GS1 Kenya: `SessionController.gs1_only?/1` refuses their email and password. Team accounts that an admin invites keep email and password. Superadmins and demo logins are exempt, and so is every account while GS1 sign-in is off (`Gs1Sso.enabled?/0` is false).
- **Signup is GS1 only.** With GS1 sign-in on, `/signup` shows just "Continue with GS1 Kenya" and ignores wizard events until GS1 returns an identity. The wizard then runs: operating models, main location, administrator (prefilled from GS1, no password). The email-and-API-key wizard remains only for when GS1 sign-in is off.
- **Register:** an unknown GS1 identity goes to `/signup` with no key or password step. The organization stores `gs1_member_id` and the API key GS1 Kenya issued. Between GS1 and the end of signup the identity is kept encrypted in the session.
- **Existing account, same email:** linked by `users.gs1_sso_sub` and signed in straight away, whether or not GS1 marks the email verified. Inactive accounts are refused.
- **Later sign-ins:** matched on `gs1_sso_sub`. When an admin signs in, the organization's key is refreshed. A pasted key is left alone until an admin presses Connect with GS1 Kenya in settings.
- **Second person from the same GS1 member:** gets an account in that organization with its operational roles, never admin.
- **Sessions:** every request sends `prompt=login`, so GS1 always asks for the password, and GS1 keeps no portal session for the sign-in. Logging out of Thamani Dawa therefore needs no GS1 call.

In GS1 Admin, under AI Ops > SSO Websites, tick these services for this app: `get_company_prefixes`, `lookup_gcp`, `list_glns`, `search_glns`, `get_serialisation_balance`, `get_barcode_batches`, `get_batch_serials`, `create_serialised_datamatrix`, `create_sscc`, `create_shipper_sscc`, `unpack_shipper_sscc`, `create_pallet_sscc`, `list_pallet_ssccs`, `get_pallet_shippers`, `get_sscc_contents`, `data_upload`, and the five healthcare mobile user services.

Deploy GS1 Admin's `POST /activate/lookup_gcp` before this client change and approve
`lookup_gcp` for the calling member as well as the SSO website. Contract manufacturer
registration, re-checks and GLN discovery use the organization's GS1 API token.
The endpoint checks GS1 Kenya's local registry first, then Verified by GS1 only
when no local company owns the prefix. Local GLN results are no longer capped at
100; overseas fallback results can include only the licensee GLN, so they are
explicitly marked `glns_complete:false` by the API.

Adding a contract manufacturer requires only the GCP. Its name is saved from
GS1's `company_name`, and its GLN directory opens automatically after adding it.
The directory displays its source and whether all local results were returned.
Manufacturers returned by GS1 can be added whether active or inactive. Their
reported status is retained internally and is not shown in the contract manufacturer
list. Contract GLNs returned by the API can be saved without a second GRP check,
including inactive directory records. Manually entered GLNs absent from that directory
still require registry verification. Missing prefixes and API failures still prevent
manufacturer registration.

## Route Guards

LiveView route groups use `ThamaniDawaWeb.UserAuth.on_mount/4`:

- `:mount_current_scope`: assign scope without requiring login.
- `:require_authenticated`: require any signed-in user.
- `:require_admin`: require `Scope.admin?/1`.
- `:require_pharmacy_access`: allow admins and pharmacists.
- `:require_lab_access`: allow admins and lab technicians.

Controllers receive `current_scope` from the browser pipeline.

## Role Mapping

| Role | Allowed routes |
| --- | --- |
| `admin` | `/org/*`, `/pharmacy/*`, `/lab/*` |
| `pharmacist` | `/pharmacy/*` |
| `lab_technician` | `/lab/*` |

After login, lab technicians are redirected to `/lab`; every other user is redirected to `/pharmacy`.

## Invites

Admins invite staff through `Accounts.invite_user/3`. The context:

1. Creates an unconfirmed user with name, email, role, and optional site.
2. Forces `organization_id` and `invited_by_id` from function arguments.
3. Validates that a chosen `site_id` belongs to the same organization.
4. Creates a one-time invite token.

`AcceptInviteLive` consumes the invite token and calls `Accounts.accept_invite/2` to set the password and invalidate outstanding invite tokens.

## PINs

`Accounts.set_user_pin/2` accepts only exactly four digits and stores `hashed_pin`. `Accounts.valid_pin?/2` verifies it. The current code defines the mechanism, but the router does not show a separate PIN-gated pipeline.

## Adding A Role

To add a role:

1. Add the atom to `@roles` in `ThamaniDawa.Accounts.User`.
2. Add helper predicates in `ThamaniDawa.Accounts.Scope` if needed.
3. Add or update `UserAuth.on_mount/4` guards.
4. Add routes in the proper `live_session`.
5. Update team invite UI role options and tests.
6. Create migrations only if the storage representation changes.
