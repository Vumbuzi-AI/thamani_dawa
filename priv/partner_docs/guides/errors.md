# Errors

Failures use one envelope.

```json
{"error":{"code":"validation_failed","message":"The request failed validation.","request_id":"request-id","details":{"fields":{"lines.0.gtin":"Use a valid GTIN."}}}}
```

`code` is stable and meant for your code. `message` is for people. Quote `request_id` when you contact support. For a `422`, `details.fields` maps each field path to a message. Treat a code you do not recognize by its HTTP status.

## Status codes

| HTTP | Meaning |
| --- | --- |
| 200 | A read, a dispatch or a matching external reference |
| 201 | Synchronous creation |
| 202 | Work is queued. Follow the `Location` header. |
| 400 | Malformed request or a missing idempotency key |
| 401 | Missing, invalid, inactive or revoked credential |
| 403 | The required action grant is absent |
| 404 | The resource or site is not available in this credential's scope |
| 409 | Changed replay, external reference, stock or state conflict |
| 413 | The request exceeds the size or row limits |
| 422 | A named field or row failed validation |
| 429 | The integration limit was reached. Wait for the `Retry-After` interval. |

Use the `explain_error` tool or the `reference/` pages to see which codes each operation can return.

## Retrying

- Retry `429` after the `Retry-After` interval, with the same `Idempotency-Key`.
- Retry network errors and timeouts with the same key and payload.
- Do not retry `400`, `401`, `403`, `404`, `413` or `422` unchanged. Fix the request first.
- A `409` with `stock_conflict` means reserved stock is gone or an item is already reserved. Check stock before sending a new request.
