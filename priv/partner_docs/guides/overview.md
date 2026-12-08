# Partner API overview

How the Thamani Dawa Partner API divides work between your ERP and Thamani Dawa, and where to start.

The Partner API lets a Distributor or Manufacturer ERP create orders, prepare shipment manifests, issue serials, pack logistic units and record dispatch in Thamani Dawa. Your ERP owns the order. Thamani Dawa owns serialized stock, packaging, dispatch and the EPCIS outbox.

All requests go to `/partner/v1` on the API host over HTTPS and exchange JSON, except the CSV import. GTINs, GLNs, serials and SSCCs are always strings, so keep their leading zeros.

## What your integration can do

Your credential fixes the organization, the role (Distributor or Manufacturer), the permitted sites and the actions it may call. A request for an ID outside that scope returns `404 not_found`.

| Work | Distributor | Manufacturer |
| --- | --- | --- |
| Draft orders, shipment manifests, reads and dispatch | Yes | Yes |
| Serial issuance, shipper and pallet packing | | Yes |
| CSV and bulk JSON import | Yes | |
| Job and result polling | Yes | Yes |

## Where to read next

- `authentication` explains the bearer credential and grants.
- `idempotency` explains the `Idempotency-Key` that every POST needs.
- `async-jobs` explains the 202 responses and how to poll them.
- `errors` lists every error code the 15 operations return.
- `orders-and-shipments` walks through order, manifest and dispatch.
- `manufacturer-workflow` covers serial batches and logistic units.
- `bulk-import` covers the Distributor CSV and JSON import.

Each operation also has a reference page named `reference/<operationId>`, for example `reference/createOrder`.
