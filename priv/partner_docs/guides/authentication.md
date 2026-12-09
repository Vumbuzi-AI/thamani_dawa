# Authentication

Send your credential as a bearer token on every request.

```http
Authorization: Bearer tdp_<credential_id>.<secret>
```

The token is shown in full once, when Thamani Dawa issues it to your integration. Thamani Dawa stores only a hash of the secret, so a lost token cannot be recovered and must be replaced. The credential ID is the UUID between the `tdp_` prefix and the dot.

Keep the token out of URLs, source control and workstation logs. Read it from an environment variable, as every code sample here does with `TD_API_KEY`.

## What a credential fixes

- The organization and the role, Distributor or Manufacturer.
- The permitted active sites. Distributor sites must support distribution and Manufacturer sites manufacturing.
- The action grants, such as `orders:read` or `shipments:dispatch`.

An operation needs the grants listed in its reference page. A missing grant returns `403 forbidden`. An ID or site outside the credential's scope returns `404 not_found`, the same response as an ID that does not exist.

References you supply, such as `external_order_id`, are unique within an integration and site, and they survive credential rotation.

## Rotate a credential

1. Ask for a replacement credential under the same integration.
2. Update your client to use it.
3. Have the previous credential revoked.

A missing, invalid, inactive or revoked credential returns `401 unauthorized`.
