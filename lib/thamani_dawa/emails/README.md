# Canonical email templates

The approved Doop email library is implemented in `templates/` as compiled HEEx
and matching EEx plain text. These files are the runtime source of truth. They
ship in releases; delivery does not fetch designs or images from Doop.

`ThamaniDawa.Accounts.UserNotifier` selects these designs for invitations,
confirmation links, password resets, mobile PINs and recall notices. The configured
Swoosh adapter handles delivery without any provider-specific template setup.

For previews or future mail events:

```elixir
assigns = %{recipient_name: "Jane", action_url: url, confirm_validity_days: 3}
ThamaniDawa.Emails.Template.render(:confirm_email, assigns)
ThamaniDawa.Emails.Template.render_text(:confirm_email, assigns)
```

Supply plain values; HEEx escapes them automatically. Never pass user-supplied
HTML or action URLs. Account URLs must come from the existing token issuance
flow. Required fields and URL schemes are checked before delivery. Do not log
rendered messages, PINs or action tokens.

Assets use `:email_asset_base_url` (default `https://thamanidawa.com`) and the
repository's logo and official store badges. The Apple PNG is a 2× raster export
of the existing SVG. Store destinations come from `ThamaniDawa.AppStores`,
including the configured Google Play listing. Token expiry copy comes from
`Accounts.UserToken` so it agrees with token validation.

The mobile manufacturer/distributor variants remain available for rendering.
They currently share the same copy and credentials flow. The password-changed
design is also available as `:proposed_password_changed`; it has no automatic
delivery trigger.

Edit the corresponding HTML and text templates together when changing copy.
Keep the inline email styles, table layout, Outlook conditional comments and
visible fallback URLs. Verify in real email clients before a production rollout.
