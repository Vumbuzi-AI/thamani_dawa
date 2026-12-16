# Idempotency

Send an `Idempotency-Key` header on POST requests that create or change orders, shipments, serial batches, logistic units, receipts, disposals and imports. It lets you retry a request after a timeout or a dropped connection without creating the work twice. Six operations do not take an `Idempotency-Key`: `parseScan` (`POST /gs1/parse`), `resolveStock` (`POST /stock/resolve`), and the webhook management calls `createWebhook` (`POST /webhooks`), `updateWebhook` (`PATCH /webhooks/{id}`), `deleteWebhook` (`DELETE /webhooks/{id}`) and `redeliverWebhook` (`POST /webhook-deliveries/{id}/redeliver`).

The key is 1 to 128 printable ASCII characters. A UUID works well. Send exactly one `Idempotency-Key` header. A POST that needs a key and has no valid one returns `400 idempotency_key_required`.

## Rules

1. Generate one key for each logical request and store it with your own transaction record.
2. After an uncertain response, repeat the same key with the same payload. An exact replay returns the original result and `Location`.
3. A changed request under the same key returns `409 idempotency_conflict`.
4. A fresh key whose external reference matches an existing resource returns that resource when its business data matches. A mismatch returns `409 reference_conflict`.
5. Replays do not count toward the integration's write limit.

Thamani Dawa keeps keys, results and resources for the life of the integration, and no automatic purge is configured.

## Example

This example uses the API host configured for this site. Use the hosts your Thamani Dawa contact gives you.

```bash
curl -X POST \
  "{{TD_API_BASE}}/orders" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: 5d0f4a52-93a5-4f0b-a2c8-38c7ac1c4ad1" \
  -H "Content-Type: application/json" \
  -d @order.json
```

Run the same command again and the response is the original `201` with the same order. Edit `order.json` and run it again and you get `409 idempotency_conflict`.
