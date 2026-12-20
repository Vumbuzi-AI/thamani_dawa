# Thamani Dawa Partner API — Specification v1 (Draft)

As of 2026-12-04

## Overview

Thamani Dawa becomes a track-and-trace middleware: a partner's ERP or WMS drives every operational step over HTTPS. Thamani Dawa handles GS1, serial and SSCC issuance, aggregation, EPCIS and PPB reporting. Onboarding (organization, sites, GLNs, GS1 prefix, users, API credentials) stays in the web portal.

**Starting point.** `/partner/v1` already exists (see [README.md](README.md) and [openapi.yaml](openapi.yaml)). It has bearer credentials scoped to an integration, grants, idempotency keys, jobs, orders, shipments, dispatch, serial batches, logistic units and distributor CSV import. This spec extends it to v1.1 and v2. It is not a rewrite.

**Two ways partners integrate**

- **Full service.** Thamani Dawa issues serials and SSCCs through GS1, builds the hierarchy, and reports to PPB. The partner sends business intents (produce lot X, pack these, ship to GLN Y).
- **Bring your own system.** The partner already serializes and aggregates, for example on a line-level L3 system. They push serials, hierarchies and events, and Thamani Dawa validates them, stores them and relays them to PPB.

**Portal only (not in the API)**

| Area | Why it stays in the portal |
| --- | --- |
| Organization, KYC, GS1 company prefix | Verified by a person; legal identity |
| Sites and GLNs | GLN verification against GS1 GRP; regulator-facing identity |
| Products and GTIN master | GTIN ownership is checked against the prefix; the API can only read and sync products |
| Users, roles, API credentials and webhook endpoints | Security boundary; self-serve under Settings, with no Mix task needed |
| PPB Hub credentials | Held for each organization, encrypted |

## Core concepts

Every resource belongs to one **integration**: an organization, a role, a namespace, permitted sites and grants. That is the tenancy boundary. Partner-supplied `external_*_id` values are unique within integration and site, so partners never have to store our IDs.

| API resource | Backing module today | Purpose |
| --- | --- | --- |
| `product` | `Manufacturing.Product`, `GtinLookup`, `GS1.VerifyGtin` | Read-only GTIN master, synced from GS1 |
| `location` | `Sites`, `GS1.Gln` | Read-only own sites, plus a GLN lookup for trading partners |
| `serial_batch` (lot) | `Manufacturing.Batch`, `Generation`, `Serial` | Lot, expiry and the issued SGTINs |
| `logistic_unit` | `ShipperSscc`, `Pallet`, `Aggregation` | Shipper or pallet SSCC and its children |
| `order` | `Partners.Order` | Partner-owned demand with expected quantities |
| `shipment` | `Partners.Shipment`, `Distributor.Shipment` | Manifest, allocation, dispatch |
| `receipt` | `GoodsReceipts`, `Distributor.MobileInboundResolve` | Inbound SSCC or SGTIN acceptance *(new in the API)* |
| `event` | `Epcis.Event`, `Epcis.Outbox` | EPCIS events and their PPB submission state |
| `job` | `Partners.Job` | Long-running operations |
| `webhook_delivery` | *new* | Outbound notifications |

**Identifier rules.** GTIN, GLN, SGTIN serial and SSCC are always strings, so leading zeros are kept. Every endpoint that accepts an identifier also accepts a raw GS1 scan string (`scan`), parsed by `Gs1Decoder`. Times are ISO 8601 with an offset, in whole seconds.

**States.** Each operational resource exposes three separate states: `allocation_state` (GS1 issuance), `physical_state` (packed, dispatched, received) and `epcis_state` (queued, confirmed, rejected, unknown). Partners must not read one state as proof of another.

## Authentication and conventions

These conventions are kept from v1 as they are; only the gaps are new.

- **Auth.** `Authorization: Bearer tdp_<credential_id>.<secret>`. Only a SHA-256 hash is stored, and rotation is issue new, then revoke old. *New:* credentials are issued and revoked in the portal (`/onboarding/api-keys`), which replaces `mix td.partner.credentials`. There is a sandbox and production key pair for each integration.
- **Grants.** Keep `resource:action` grants. New grants: `products:read`, `locations:read`, `receipts:write`, `events:read`, `events:write`, `serials:write` (bring-your-own commissioning), `returns:write`, `webhooks:manage`.
- **Idempotency.** Every POST requires `Idempotency-Key`. An exact replay returns the original result, and a changed body with the same key returns 409. Keys are kept for 30 days (*new*; v1 keeps them forever).
- **Async.** Anything that touches GS1 or a queue returns `202` + `Location: /jobs/{id}`. Partners poll or subscribe to `job.completed`.
- **Pagination.** Cursor-based (`next_cursor`), up to 100 items for each page.
- **Limits.** `TD_PARTNER_WRITE_LIMIT` (600 writes a minute by default) and `TD_PARTNER_REQUEST_BYTES` (1 MiB by default). `429` carries `Retry-After`.
- **Errors.** Keep the v1 envelope: `{"error":{"code","message","request_id","details"}}`, with stable `code` values listed in the OpenAPI file.
- **Versioning.** Path version (`/partner/v1`, then `/partner/v2`). Additive changes land in place. Breaking changes need a new version and 6 months of overlap.
- **Environments.** A sandbox points at simulated GS1 and the PPB test hub; production uses the live ones. The sandbox base URL and its keys are separate.

## Endpoint reference

Of about 40 endpoints, 17 exist today. All paths are relative to `/partner/v1`. Status: **Live** = in the router today, **New** = to build.

### Master data (read-only)

| Method and path | Role | Status | Notes |
| --- | --- | --- | --- |
| `GET /me` | Both | Live | Integration, org, sites, grants, environment |
| `GET /locations` | Both | Live | Own sites and GLNs the integration may use |
| `GET /gs1/gln/{gln}` | Both | Live | Trading-partner lookup through `GS1.Gln`, cached |
| `GET /products`, `GET /products/{gtin}` | Both | Live | GTIN master with packaging levels |
| `GET /gs1/gtin/{gtin}` | Both | Live | GS1 verification (`VerifyGtin`), cached |
| `POST /gs1/parse` | Both | Live | Raw scan to AIs (GTIN, serial, lot, expiry, SSCC) |
| `GET /gs1/balance` | Manufacturer | Live | GS1 Kenya serialisation balance (cached) |
| `GET /ssccs/{sscc}` | Manufacturer | Live | Live GS1 contents of an SSCC the org minted |

### Manufacturer: serialization and aggregation

| Method and path | Status | Notes |
| --- | --- | --- |
| `POST /serial-batches` | Live | Lot, expiry, quantity; generation runs through GS1; returns 202 |
| `GET /serial-batches/{id}`, `/serials` | Live | Paginated SGTINs |
| `POST /serial-batches/{id}/serials` | New | **Bring your own serials:** push externally generated serials, which are checked for format and duplicates, then commissioned |
| `POST /serial-batches/{id}/decommission` | New | Damaged or unused serials (`Event.serial_decommission`) |
| `POST /ssccs` | Deferred | Bare SSCC allocation. GS1 Kenya's `create_sscc` is not retry-safe (a timeout can mint twice) and SSCCs are content-bound; needs a reconciliation design first |
| `POST /logistic-units` | Live | `kind=shipper` with serials, or `kind=pallet` with child SSCCs |
| `GET /logistic-units/{id}` | Live | Parent SSCC and its contents |
| `POST /logistic-units/{id}/unpack` | New | Disaggregate or repack (`ShipperRepack`) |
| `POST /hierarchies` | New | **Bring your own:** push a full pallet, shipper and item tree in one call |
| `GET /logistic-units/{id}/label` | New | GS1-128 / ZPL / PDF label |

### Orders, shipments and dispatch (both roles)

| Method and path | Status | Notes |
| --- | --- | --- |
| `POST/GET /orders`, `GET /orders/{id}` | Live | Expected quantities |
| `POST /orders/{id}/shipments` | Live | Parcels (distributor) or units (manufacturer) |
| `GET /shipments`, `GET /shipments/{id}` | Live | Three-state view |
| `POST /shipments/{id}/dispatch` | Live | Atomic stock move, then the EPCIS outbox |
| `POST /shipments/{id}/cancel` | Live | Before dispatch only; releases reservations |
| `POST /imports` | Live | Distributor CSV or JSON bulk intake |

### Distributor: receiving, stock and returns

| Method and path | Status | Notes |
| --- | --- | --- |
| `GET /receipts/incoming` | Live | Advance shipment notices addressed to my GLNs (`receiving/incoming` in the mobile API) |
| `POST /receipts` | Live | Receive 1–100 SSCCs as one goods receipt, or an own-org consignment; emits the receiving event. Per-SGTIN receipts and discrepancy reporting are not built yet |
| `GET /stock` | Live | On-hand serialized stock by GTIN, lot and site |
| `POST /stock/resolve` | Live | SSCC or scan to its contents and status |
| `POST /returns` | Merged | Supplier returns are `POST /disposals` with `kind: supplier_return` (same approval workflow) |
| `POST /disposals` | Live | Destroy or expire (`InventoryDisposals`) |

### Events and jobs

| Method and path | Status | Notes |
| --- | --- | --- |
| `GET /events` | Live | EPCIS events for my sites, filtered by type, SSCC or SGTIN, with `epcis_state` |
| `POST /events` | New | **Bring your own:** EPCIS 2.0 JSON-LD, validated against the PPB profile, then sent to the outbox |
| `POST /events/{id}/retry` | New | Re-queue a rejected event after a fix |
| `GET /trace/{sgtin or sscc}` | New | Full chain of custody for one identifier |
| `GET /jobs/{id}`, `/results` | Live | Unchanged |
| `GET /recalls` | New | Active recalls that touch my stock (read) |

## Outbound: webhooks and PPB reporting

Today partners can only poll. v1.1 adds signed webhooks so ERPs learn about GS1 and PPB outcomes without polling. PPB reporting stays fully owned by Thamani Dawa.

```mermaid
flowchart LR
  P["Partner ERP / WMS<br/>manufacturer or distributor"] -- API calls --> TD["Thamani Dawa<br/>/partner/v1 · serials, SSCCs, aggregation<br/>orders, shipments, receipts<br/>EPCIS outbox · webhook dispatcher"]
  TD -- webhooks --> P
  TD <-- lookups --> GS1["GS1 Kenya<br/>GTIN, GLN, serial, SSCC"]
  TD -- EPCIS 2.0 events --> PPB["PPB TNT Hub"]
  PPB -. ack / reject relayed as event.confirmed / event.rejected .-> P
```

### Webhooks

**Status: Live** (`/partner/v1/webhooks`, `/webhook-deliveries`, portal: Partner API → Webhooks → Endpoints, Deliveries and Event catalogue). The live event types are listed in `ThamaniDawa.Partners.Webhooks.Catalog` and the webhooks guide: `order.*`, `shipment.created|dispatched|cancelled`, `outbound_shipment.*` (portal and mobile shipments, also readable through `GET /outbound-shipments` and `GET /outbound-shipments/{id}`), `receipt.created|reviewed`, `batch.*`, `logistic_unit.packed`, `job.*` and `event.*`. An endpoint may subscribe to `*` for every event, including ones added later. The portal and `POST /webhooks/{id}/test` send a `webhook.test` delivery. The rest of the table below is planned.

- Endpoints are registered in the portal or through `POST /webhooks` (`webhooks:manage`), each with its own event types and secret.
- Delivery is `POST` JSON `{id, type, created_at, data}`. The `Thamani-Signature: t=<ts>,v1=<hmac-sha256>` header covers the timestamp and body.
- Delivery is at least once, so receivers deduplicate on `id`. Retries back off exponentially for 24 hours, then the delivery is marked failed and can be redelivered with `POST /webhook-deliveries/{id}/redeliver`.
- They are built on the existing outbox pattern: a `webhook_outbox` table written in the same transaction as the business change, drained by an Oban worker.

| Event type | Fired when |
| --- | --- |
| `job.completed`, `job.failed` | Any async job finishes |
| `serial_batch.issued` | Serials are generated or commissioned |
| `logistic_unit.confirmed` | SSCC minted and contents verified |
| `shipment.allocated`, `shipment.dispatched` | Allocation confirmed; physical dispatch done |
| `shipment.incoming` | Someone ships to one of my GLNs (an advance notice for the receiver) |
| `receipt.completed`, `receipt.discrepancy` | Goods received, with or without differences |
| `event.confirmed`, `event.rejected`, `event.unknown` | PPB Hub result for an EPCIS event, with the reject reason |
| `recall.issued` | A recall touches stock the partner holds |

### PPB reporting

Every operational endpoint writes its EPCIS event to `Epcis.Outbox` in the same transaction (see [PPB_TNT_INTEGRATION.md](../PPB_TNT_INTEGRATION.md)). `SubmissionWorker` sends to the PPB Hub using the organization's credentials. Partners never call PPB directly, and they see the result through `epcis_state`, `GET /events` and `event.*` webhooks.

| Partner action | EPCIS event sent to PPB |
| --- | --- |
| Serials issued or pushed | ObjectEvent ADD, `commissioning` |
| Shipper or pallet packed | AggregationEvent ADD, `packing` |
| Unpack or repack | AggregationEvent DELETE, `unpacking` |
| Dispatch | ObjectEvent OBSERVE, `shipping` |
| Receipt | ObjectEvent OBSERVE, `receiving` |
| Decommission, damage or disposal | ObjectEvent DELETE, `decommissioning` |

Bring-your-own `POST /events` go through the same validator and outbox, so the PPB profile rules (identifier construction, no forbidden events, per section 5.3 of the PPB doc) apply the same way whoever generated the data.

## Build plan and open questions

Ship it in three increments. Each one is usable by a pilot partner on its own.

1. **v1.1: self-serve and visibility.** Portal credential management, sandbox keys, `GET /me`, `/locations`, `/products`, GS1 lookups and `/gs1/parse`, `GET /events`, `GET /trace`, webhooks, and a published OpenAPI with a docs page.
2. **v1.2: complete the operational loop.** Receipts, stock, returns, disposals, shipment cancel, unpack and repack, decommission, bare SSCC allocation, labels.
3. **v2: bring your own system.** Externally generated serials, `POST /hierarchies`, `POST /events` with PPB-profile validation, event retry. This needs a PPB sign-off that third-party-originated data relayed by Thamani Dawa is acceptable.

**Cross-cutting work.** Extract the logic now in mobile controllers (`Distributor.MobileApi`, `Manufacturing.Mobile`) into context functions that the partner API and the mobile app share. Then contract-test every endpoint against `openapi.yaml`, and keep Bruno collections (`docs/bruno`) up to date for partners.

### Open questions

- [ ] Pricing: charge for each serial or SSCC issued (`Distributor.Billing`, `SerialPayment` already exist) or a flat fee for each integration?
- [ ] For bring-your-own serials, who holds liability toward PPB if partner data is wrong, and does PPB require the partner to hold its own Hub credentials?
- [ ] Can a partner act for third parties (for example a 3PL or contract manufacturer packing for several brand owners), or is it strictly one organization per integration?
- [ ] GS1 quotas: what are the rate limits on generation and SSCC minting for each prefix, and do we queue or reject above them?
- [ ] How long to keep data (idempotency keys, job results, events): 30 days for keys is proposed. What does PPB require for events?
- [ ] Is an SLA needed for the sandbox and for production (uptime, webhook latency)?
