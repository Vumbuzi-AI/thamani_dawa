# Webhooks

Webhooks tell your system when something changes, so you do not have to poll. Register an HTTPS endpoint with `createWebhook` and choose the event types it receives.

## Event types available now

| Type | Sent when |
| --- | --- |
| `job.completed`, `job.failed` | An asynchronous job finishes |
| `shipment.dispatched` | Dispatch is recorded |
| `shipment.cancelled` | A shipment is cancelled |
| `event.confirmed`, `event.rejected`, `event.unknown` | The PPB result for an EPCIS event is known |

## What a delivery looks like

Each delivery is a `POST` with a JSON body:

```json
{"id": "0b8e3f1a-52d4-4f0e-9c1d-3a6f6d1b2c44", "type": "shipment.dispatched", "created_at": "2026-12-04T09:00:00Z", "data": {}}
```

Deliveries are at least once. The same `id` can arrive more than once, so store the ids you have handled and skip repeats.

## Verify the signature

The `Thamani-Signature` header looks like `t=1764838800,v1=5f2c...`. `v1` is the hex HMAC-SHA256 of the timestamp, a dot and the raw request body, keyed with the endpoint's secret.

1. Split the header into `t` and `v1`.
2. Compute `HMAC_SHA256(secret, t + "." + raw_body)` as lower-case hex.
3. Compare it with `v1` in constant time.
4. Reject the delivery if `t` is more than a few minutes old.

Use the raw body exactly as received. Parsing and re-encoding the JSON first changes the bytes and breaks the signature.

The secret is shown once, in the `createWebhook` response. If you lose it, delete the endpoint and register it again.

## Retries and redelivery

A delivery that does not get a 2xx response is attempted up to 13 times with exponential backoff, starting at 30 seconds and capped at 4 hours between attempts (about 16 hours in total), then marked failed. Find failed deliveries with `listWebhookDeliveries` and `state=failed`, and send one again with `redeliverWebhook`. Pause an endpoint with `updateWebhook` and `"active": false`.
