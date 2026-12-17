# Thamani Dawa Partner API v1

Distributor and Manufacturer integrations use `/partner/v1`. The ERP owns the order. Thamani Dawa owns serialized stock, packaging, dispatch and the EPCIS outbox. The [OpenAPI document](openapi.yaml) describes the HTTP contract.

## Provision an integration

Use the local Mix task from a private administrator terminal. Supply organization and site IDs from the local database.

```powershell
mix td.partner.credentials create ORG_ID distributor erp SITE_ID orders:read,orders:write,shipments:read,shipments:write,shipments:dispatch,imports:write,jobs:read
mix td.partner.credentials issue INTEGRATION_ID
mix td.partner.credentials revoke CREDENTIAL_ID
```

Send the full token in `Authorization: Bearer TOKEN` over HTTPS. The issue command displays the whole token once. The database stores only a SHA-256 hash of the generated secret. Rotate by issuing a replacement under the same integration, updating the client, then revoking the previous credential. The credential ID is the UUID between the `tdp_` prefix and the dot. Keep the token out of URLs and workstation logs.

The integration fixes the organization, role, namespace, permitted active sites and action grants. IDs from a different grant return 404. References are unique within integration and site, and survive rotation. Distributor sites must support distribution and Manufacturer sites manufacturing. GLNs, GTINs, serials and SSCCs are strings. Preserve leading zeros. Drafts store expected quantities. Fulfilment requires the real serialized trade item at the selected packaging level.

Every POST needs an `Idempotency-Key`. Persist a key for each logical request. Repeat the same key and payload after an uncertain response. Exact replays return the original result and location. A changed request with the same key returns 409. A fresh key with a matching external reference resolves to the existing resource when its business data matches. Keys are kept for 30 days, then deleted; after that the same key starts a new request, and the external reference still resolves to the existing resource. Only successful results are stored: a request that failed validation, conflicted or hit an error does not use up its key, so retry with the same key once the cause is fixed. Resources themselves are kept for the life of the integration.

| Operation | Distributor | Manufacturer |
| --- | --- | --- |
| Draft orders and shipment manifest, reads and dispatch | Yes | Yes |
| Serial issuance, shipper and pallet packing | | Yes |
| CSV, bulk JSON and browser import | Yes | |
| Job and result polling | Yes | Yes |

Use `TD_PARTNER_WRITE_LIMIT` for the per-integration commits per minute (default 600, range 1–60,000). Replays skip the limit. Every write response carries `RateLimit-Limit`, `RateLimit-Remaining` and `RateLimit-Reset` (seconds until the minute window resets); a 429 also carries `Retry-After`. Use `TD_PARTNER_REQUEST_BYTES` for request size (default 1 MiB, max 10 MiB). The browser upload cap is 1 MiB. Submit smaller files when a manifest hits the 10,000 CSV row, 2,000 import entry, 100 parcel or 2,000 item limit.

## Order, manifest and dispatch

`POST /partner/v1/orders` with the site and destination GLNs and expected quantities.

```json
{
  "external_order_id": "ERP-001",
  "ship_from_gln": "0614141000012",
  "destination_gln": "0614141000029",
  "lines": [{"gtin": "00012345600012", "quantity": 2}]
}
```

The response is `201` with a scoped draft and `Location: /partner/v1/orders/{id}`. Use `GET /orders/{id}`, or pass `external_order_id` and `ship_from_gln` to `GET /orders`. Paths below are relative to `/partner/v1`.

A Distributor manifest goes to `POST /orders/{id}/shipments`.

```json
{
  "external_shipment_id": "SHIP-001",
  "parcels": [
    {
      "external_parcel_id": "CASE-001",
      "items": [{"gtin": "00012345600012", "serial": "000042"}]
    }
  ]
}
```

Each item may instead provide a GS1 `scan` string. Omit `sscc` to allocate a new label, or supply an existing SSCC for content verification. The 202 response contains the shipment ID and job ID. Follow its `Location` header immediately or poll the shipment. Multiple manifests may fulfil one order up to its GTIN quantities. Reservations do not move physical stock.

Manufacturer manifests use `"units": [{"kind": "pallet", "sscc": "061600000000000050"}]` instead of parcels. Unit kinds are `shipper` or `pallet`. Supply an eligible SSCC or the opaque `id` returned by this integration's logistic-unit endpoint. A confirmed unit at the site's GLN is required. The local manifest returns 201.

Read via `GET /shipments/{id}` or by `external_shipment_id` and `ship_from_gln` on `GET /shipments`. After physical dispatch, POST the actual event timestamp and all confirmed SSCCs to `/shipments/{id}/dispatch`.

```json
{
  "event_time": "2026-12-02T09:35:00+03:00",
  "ssccs": ["061600000000000050"]
}
```

The response includes the shipment object. A representative result has `"allocation_state": "confirmed"`, `"physical_state": "dispatched"` and `"epcis_state": "queued"`. Use whole seconds for the event time. Labels, preview and manifests never initiate dispatch.

## Manufacturer production and packing

POST `/serial-batches` with `external_batch_id`, `ship_from_gln`, an active organization `gtin`, `lot`, `quantity`, `production_date` and `expiry_date` in ISO format. Issuance runs in the generation queue and is independent of orders. Poll `/serial-batches/{id}` or the job location. `GET /serial-batches/{id}/serials` returns stored serials in pages of up to 100. Pass back `next_cursor`. A generated serial is issued. The separate `packed` flag indicates an association with a shipper.

POST `/logistic-units` with `kind=shipper`, `external_unit_id`, `ship_from_gln`, `destination_gln`, `serial_batch_id` and the actual distinct `serials` being packed. For `kind=pallet`, supply `external_unit_id`, `ship_from_gln`, the confirmed child `ssccs` and the GS1 packing `order_number`. That order reference is label metadata. Packing does not create a Thamani Dawa order or shipment. GET `/logistic-units/{id}` returns the confirmed parent SSCC and the packed contents when ready.

## Distributor bulk intake

Use [the CSV template](distributor-manifest.csv). Each row represents one actual serialized item. The CSV reader groups rows by shipment and parcel and derives order quantities from all rows for each order and GLN pair in the file. Keep the order rows together across retries. Use JSON when the ERP needs to provide planned quantities independently from its serialized shipment rows.

POST `/imports?mode=validate&ship_from_gln=0614141000012` with the file itself as the body and `Content-Type: text/csv` (for example `curl --data-binary @manifest.csv`; a multipart form upload such as `curl -F` gets 415), or send JSON with `mode`, `ship_from_gln`, and either a `csv` string or an array of `entries`. A JSON entry wraps the exact order and shipment bodies in `order` and `shipment` keys. Omit `shipment` for a quantity-only draft. Each import covers one ship-from site. Validate runs read-only stock checks and stores an import report. Submit rechecks stock and rights and holds each invalid shipment as a whole while other shipments progress. Correct held rows and re-upload the file. Matching completed shipments replay. For a JSON submission to dispatch after allocation, explicitly provide `"dispatch": {"event_time": "..."}` and the dispatch grant. CSV and browser submissions only prepare shipments.

`GET /jobs/{id}` reads the current state. `GET /jobs/{id}/results` returns cursor-paginated JSON. Pass back `next_cursor` when present. For a dated Excel-safe attachment use `GET /jobs/{id}/results?format=csv`. The Distributor Orders page offers Import orders to users with shipment preparation rights. Provision the site-scoped Distributor integration namespace `browser-import` with `imports:write,orders:write,shipments:write,jobs:read` to enable it.

## Status, errors and reconciliation

| HTTP | Meaning |
| --- | --- |
| 200 | Local read, dispatch or a matching external reference |
| 201 | Synchronous local creation |
| 202 | The persisted job is queued. Follow the Location header. |
| 400 | Malformed request or missing idempotency key |
| 401 | Missing, invalid, inactive or revoked credential |
| 403 | Required action grant absent |
| 404 | Resource or site unavailable in this credential's scope |
| 409 | Changed replay, external reference, stock or state conflict |
| 413 | Request exceeds intake size or row limits |
| 422 | Named field or row validation failed |
| 429 | Integration limit reached. Retry after the response header interval. |

```json
{"error":{"code":"validation_failed","message":"The request failed validation.","request_id":"request-id","details":{"fields":{"lines.0.gtin":"Use a valid GTIN."}}}}
```

Allocation is queued, confirmed, rejected or needs review. The generic Distributor mint endpoint has no lookup by request reference. If a response is ambiguous and no resulting SSCC can be identified, keep the reservation and stop. Reconcile the allocation with the authorized GS1 member account before releasing stock or issuing again. Existing-label verification checks actual GTIN/serial membership. For Manufacturer serials and shippers, use the persisted generation request and its reconciliation before making another attempt. A lot's shipper allocation uses one destination GLN in the current manufacturing workflow.

Physical dispatch is local and atomic with stock movement and EPCIS outbox insertion. The EPCIS field reads the shipping outbox record. Pending appears as queued. A hard reject or blocked record appears as rejected. A stored event reported by HTTP 201 appears as confirmed. An acknowledgement such as HTTP 202, a duplicate response without stored-event evidence, or exhausted retry evidence appears as unknown. Do not interpret an SSCC, dispatch confirmation or capture acknowledgement as proof the Hub stored the shipping event. Keep the job/resource IDs, shipment/parcel refs, request ID and integration namespace for reconciliation.

Before a pilot release, measure GS1 quotas, batching, time to label and EPCIS confirmation for each role. Confirm the customer export has actual serialized items, verify GLN and packaging mappings, establish when labels print, and agree on the dispatch release policy when reporting is delayed. This change is developed and exercised locally with simulated upstreams.
