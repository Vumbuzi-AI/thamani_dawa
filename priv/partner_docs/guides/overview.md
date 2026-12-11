# Partner API overview

How the Thamani Dawa Partner API divides work between your ERP and Thamani Dawa, and where to start.

The Partner API lets a Distributor or Manufacturer ERP create orders, prepare shipment manifests, issue serials, pack logistic units and record dispatch in Thamani Dawa. Your ERP owns the order. Thamani Dawa owns serialized stock, packaging, dispatch and the EPCIS outbox.

All requests go to `/partner/v1` on the API host over HTTPS and exchange JSON, except the CSV import. GTINs, GLNs, serials and SSCCs are always strings, so keep their leading zeros.

## What your integration can do

Your credential fixes the organization, the role (Distributor or Manufacturer), the permitted sites and the actions it may call. A request for an ID outside that scope returns `404 not_found`.

| Work | Distributor | Manufacturer |
| --- | --- | --- |
| `GET /me`, locations, GS1 lookups and scan parsing | Yes | Yes |
| Draft orders, shipment manifests, reads, dispatch and cancel | Yes | Yes |
| EPCIS events and webhooks | Yes | Yes |
| Products, serial issuance, shipper and pallet packing, GS1 balance | | Yes |
| CSV and bulk JSON import, receiving, stock and disposals | Yes | |
| Job and result polling | Yes | Yes |

Some operations are marked **planned**. They are designed but not available yet, and calls to them return 404 until they ship. Their reference pages say so at the top.

## Where to read next

- [`authentication`](/authentication) explains the bearer credential and grants.
- [`idempotency`](/idempotency) explains the `Idempotency-Key` header and the six operations that do not take one.
- [`async-jobs`](/jobs) explains the 202 responses and how to poll them.
- [`errors`](/errors) lists the error codes and what to do about each.
- [`orders-and-shipments`](/guides/orders-and-shipments) walks through order, manifest and dispatch.
- [`manufacturer-workflow`](/guides/manufacturer-workflow) covers serial batches and logistic units.
- [`bulk-import`](/guides/bulk-import) covers the Distributor CSV and JSON import.
- [`webhooks`](/webhooks) explains signed notifications and how to verify them.

Each operation also has a reference page named `reference/<operationId>`, for example [`reference/createOrder`](/reference/createOrder).
