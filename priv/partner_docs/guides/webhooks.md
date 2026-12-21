# Webhooks

Webhooks tell your system when something changes, so you do not have to poll. Register an HTTPS endpoint with `createWebhook` and choose the event types it receives.

## Choosing events

Give each endpoint the event types it should receive, or `["*"]` for every event your integration can get, including event types added later. Manage endpoints with `createWebhook` and `updateWebhook`, or in the portal under **Partner API → Webhooks**, which also lists every event with a sample payload and can send a test delivery.

Events about the portal and the mobile app reach only integrations allowed to act from the site involved. Orders and Partner API shipments reach only the integration that owns them.

### Orders

| Type | Sent when |
| --- | --- |
| `order.created` | A new order is accepted through the API, a CSV import or the MCP. A replay of the same order is not sent again |
| `order.updated` | The order's `state` changes because a shipment against it was created, dispatched or cancelled |

### Partner API shipments

| Type | Sent when |
| --- | --- |
| `shipment.created` | A shipment is created against one of your orders |
| `shipment.dispatched` | Dispatch is recorded |
| `shipment.cancelled` | A shipment is cancelled |

### Portal and mobile shipments

Shipments your team prepares in the portal or the mobile app. `data` has the same shape as `getOutboundShipment`: an `id` such as `distributor-4182`, the `source` (`manufacturer` or `distributor`), `kind` (`shipment` or `return`), `status`, origin and destination, its `ssccs`, `pallet_ssccs` and `lines` (`gtin`, `lot`, `expiry_date`, `quantity`). Fetch the current state again at any time with `getOutboundShipment`, or list them with `listOutboundShipments`.

| Type | Sent when |
| --- | --- |
| `outbound_shipment.created` | A shipment or supplier return is started |
| `outbound_shipment.submitted` | It is submitted for approval |
| `outbound_shipment.approved` | Distributors: it is approved and can be shipped |
| `outbound_shipment.rejected` | Distributors: it is sent back, with `rejection_reason` |
| `outbound_shipment.dispatched` | It is dispatched |
| `outbound_shipment.cancelled` | It is cancelled, or a draft with nothing picked is deleted |

### Goods receipts (distributors)

| Type | Sent when |
| --- | --- |
| `receipt.created` | Stock is received and posted from the portal, the mobile app or `createReceipt`. `data` matches `getReceipt` plus `site_ids` |
| `receipt.reviewed` | A receipt flagged for review is marked reviewed |

### Serial batches and SSCCs (manufacturers)

| Type | Sent when |
| --- | --- |
| `batch.created` | A batch is created for a product |
| `batch.serials_generated` | A serial generation run finishes. `data.generation` has the counts |
| `batch.packing_confirmed` | Packing is confirmed for a print-now batch |
| `batch.completed` | Manufacturing is completed for the batch |
| `logistic_unit.packed` | A shipper case or pallet is packed with an SSCC. `data` has the `sscc`, `kind` (`shipper` or `pallet`), its `children` SSCCs, `lines` and `serials` |

### Jobs and PPB reporting

| Type | Sent when |
| --- | --- |
| `job.completed`, `job.failed` | An asynchronous job finishes |
| `event.confirmed`, `event.rejected`, `event.unknown` | The PPB result for an EPCIS event is known |

### Test deliveries

A test sent from the portal, or with `sendWebhookTest` (`POST /webhooks/{id}/test`), arrives as `webhook.test`, with `data.message` and `data.endpoint_id`. It is signed like any other delivery and needs no action. You cannot subscribe to it.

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
