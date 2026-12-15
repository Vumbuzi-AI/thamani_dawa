# Manufacturer aggregation mobile API

Permission keys and client-side gating rules are defined in
[Mobile permissions contract](permissions.md). Every endpoint is also enforced
server-side and returns `403 forbidden` when its required permission is absent.

The mobile app is a scanning client, not an allocation authority. It must not
calculate counts, infer container contents, allocate identifiers, or finalize
an aggregation locally. The web portal creates serialized batches; this API
performs the physical packing steps against the server's durable session
state.

All calls use the existing mobile access token:

```http
Authorization: Bearer <mobile-access-token>
Idempotency-Key: <new UUID for each mutating intent>
Content-Type: application/json
```

Only users with manufacturer access for the token's organization can use these
routes. Responses use the application envelope: success is `{"data": ...}`
and failure is `{"error":{"code","message"}}`. Retry an identical mutating
request with the same idempotency key if the client did not receive a
response; do not create a new key until the outcome is known.

## Serialization and generated shipper labels

The web **Generate serials** wizard has an **Also create shipper labels**
option. Either way, its GS1 serial request uses `create_shippers: false` and
creates no SSCC in that call. With the option off, the second step keeps the
customer PO and GS1 destination optional, exactly as before: the serialisation
API does not need them, and blank order/destination fields are allowed for
every organization. The explicit **manufacturing for stock** radio is hidden
and rejected server-side until an admin enables it in
**Manufacturer → Settings**.

With the option on, the wizard requires a positive unit count per shipper that
divides the primary quantity evenly, plus a destination GLN selected from the
GS1 GLN directory. The intent is saved in the generation operation and batch
before the worker runs. The worker allocates all product serials first, then
mints final shipper labels one at a time in GS1 serial order. Each successful
shipper is stored as completed with its exact serial chunk, party details,
verification/completion timestamps, and EPCIS packing event. Generated shippers
do **not** use a confirmation scan, have no confirmation-session endpoints, and
are immediately eligible for pallet packing. The web serials page shows
**Shipper N of M** while this runs and lets the operator print one shipper
label followed by that shipper's unit labels; reprinting a set reuses the saved
codes and never calls GS1.

An uncertain GS1 response, or a local save failure after GS1 succeeded, leaves
the operation at `reconciliation_required` with a plain message such as "We
couldn't confirm whether GS1 created shipper 8. Earlier shippers are safe.
Check before trying again." A clear rejection fails the operation. In both
cases earlier shippers remain valid and are never blindly retried; a resumed
run skips serial chunks already linked to a saved shipper.

There is one mobile shipper flow: the during-packing flow below. It remains
for operators physically packing units against a batch that was serialized
without generated labels. Its sessions are recoverable through
`GET .../sessions/:id`. After serialization, **Manufacturer → Aggregation →
Prepare for packing** only marks a batch ready; it makes no GS1 call. The
preparation page can record a destination GLN or, when the destination has no
GLN, a destination address. The mobile
`PUT /api/v1/manufacturer/batches/:id/parties` route can do the same before a
shipper session starts (see [Destination address](#destination-address)).

`create_shipper_sscc` needs a destination: a GLN or an address. The backend
never invents a destination or customer PO. A destination-free batch therefore
serializes successfully but reports `sscc_prerequisites_missing` when physical
packing starts. Set the destination before starting a during-packing session.
This is a known blocked prerequisite, not `reconciliation_required`.

## Destination address

When the destination's GLN is not known, send its address instead. GS1
Activate accepts the address in place of `to.gln` on
`create_serialised_datamatrix` and `create_shipper_sscc`; pallets need nothing
extra because `create_pallet_sscc` takes only shipper SSCCs.

`PUT /api/v1/manufacturer/batches/:id/parties` accepts either form:

```json
{"from_gln": "<origin-gln>", "to_gln": "<destination-gln>"}
```

```json
{
  "from_gln": "<origin-gln>",
  "to": {
    "company_name": "Kampala Medical Stores",
    "address": "Plot 4, Jinja Road",
    "city": "Kampala",
    "country": "UG",
    "contact_name": "Receiving Clerk",
    "contact_phone": "+256700123456"
  }
}
```

| Field | Required | Notes |
|---|---|---|
| `to.company_name` | yes | Up to 150 characters. |
| `to.address` | yes | Street or physical location, up to 120 characters. |
| `to.city` | yes | Up to 60 characters. |
| `to.country` | no | Two-letter ISO 3166-1 code from the supported list. Defaults to `KE`. |
| `to.contact_name` | no | Up to 100 characters. |
| `to.contact_phone` | no | Free text, up to 40 characters, stored as typed. It is passed to GS1 only when it is `+` and the country code (for example `+254712345678`); otherwise GS1 gets the shipper without a phone. |

- A `to` object without company, address and city returns `422 invalid_destination`.
- Field-level problems (too long or an unknown country) return `422 validation_failed` with an `errors` object.
- `GET .../batches/:id` and the aggregation batch list return the address as `to` (null for GLN destinations).
- Open draft boxes take the new destination as soon as the parties change.
- Shippers only join a pallet going to the same destination. For address destinations that means the same company, address, city and country.
- A shipment to an address destination is dispatched normally, but PPB requires a destination GLN on shipping events, so its EPCIS shipping event is recorded as blocked ("Not sent") and never submitted.

## GET /api/v1/manufacturer/aggregation/batches

Lists batches with serialized identifiers and their derived aggregation
context. The important fields are:

```json
{
  "data": {
    "batches": [
      {
        "id": 42,
        "batch_no": "BATCH-A",
        "status": "prepared",
        "pack_quantity": 100,
        "packs_per_shipper": 10,
        "expected_shipper_count": 10,
        "preparation_method": "during_packing",
        "serialization_completed": true,
        "sscc_allocation_status": "not_required",
        "sscc_quantity": 0,
        "allocated_shipper_count": 0,
        "available_shipper_count": 0,
        "sscc_prerequisites_missing": false,
        "aggregation_eligible": true,
        "from_gln": "<origin-gln>",
        "order_number": "PO-EXAMPLE",
        "to_gln": "<destination-gln>",
        "to": null,
        "product": {"id": 7, "gtin": "<gtin>", "name": "Product"}
      }
    ]
  }
}
```

`serialization_completed` is independent of SSCC status. A completed batch may
legitimately have `sscc_quantity: 0`. `aggregation_eligible` is advisory only;
the server still authorizes every transition.

## POST /api/v1/manufacturer/aggregation/batches/:batch_id/prepare

Marks a serialized batch ready for mobile packing. Requires an
`Idempotency-Key`. The body may omit `method`; `during_packing` is the only
supported value and any other value is rejected with
`unsupported_preparation_method`. No identifier is allocated by this route.

```json
{"method":"during_packing"}
```

Response:

```json
{
  "data": {
    "batch": {
      "id": 42,
      "preparation_method": "during_packing",
      "serialization_completed": true,
      "sscc_allocation_status": "not_required",
      "sscc_quantity": 0,
      "aggregation_eligible": true
    },
    "sscc_allocation_status": "not_required",
    "sscc_quantity": 0
  }
}
```

`sscc_allocation_status` and `sscc_quantity` remain untouched by preparation.
The first shipper SSCC is armed only by `request-sscc` after a session reaches
capacity.

## GET /api/v1/manufacturer/aggregation/sessions/:id

This is the recovery route. Use it after reconnecting or reopening the app;
never reconstruct a session from local scan history. Session stages are
`scanning`, `awaiting_sscc`, `awaiting_label_verification`, and `completed`.

```json
{
  "data": {
    "id": 101,
    "session_type": "shipper",
    "stage": "scanning",
    "preparation_method": "during_packing",
    "expected_item_count": 10,
    "captured_item_count": 3,
    "capacity_reached": false,
    "allocation_status": "not_required",
    "label_ready": false,
    "expected_parent_sscc": null,
    "parent_verification_pending": false,
    "parent_sscc": null,
    "pallet_sscc": null,
    "batch": {"id": 42, "batch_no": "BATCH-A"},
    "items": []
  }
}
```

`capacity_reached`, `allocation_status`, `label_ready`,
`expected_parent_sscc`, and `parent_verification_pending` are derived client
hints. They are not substitutes for the server's stage and do not authorize a
transition.

## During-packing shipper

1. Prepare the batch (see the prepare route above), then start a session:

   ```http
   POST /api/v1/manufacturer/aggregation/shipper-sessions
   ```

   ```json
   {"batch_id": 42}
   ```

2. Scan each DataMatrix:

   ```http
   POST /api/v1/manufacturer/aggregation/shipper-sessions/101/scans
   ```

   ```json
   {"raw": "(01)<gtin>(10)BATCH-A(21)SERIAL-001"}
   ```

   The server parses GS1 AIs, validates product/lot/tenant and persists the
   serial. A duplicate scan returns an error and does not increase the count.
   At capacity the session moves to `awaiting_sscc`.

3. Request allocation once:

   ```http
   POST /api/v1/manufacturer/aggregation/shipper-sessions/101/request-sscc
   ```

   It returns `202` with `{"allocation":"pending"}` while the durable worker
   calls `create_shipper_sscc` once with the serials scanned in this session. Poll the session or repeat the
   same idempotent request; a repeated request does not create a second GS1 call. An uncertain response is marked `reconciliation_required` and is never blindly retried. When it returns `{"allocation":"available"}`,
   claim that confirmed SSCC:

   ```http
   POST /api/v1/manufacturer/aggregation/shipper-sessions/101/assign-sscc
   ```

   The response is `awaiting_label_verification` and includes the expected
   parent SSCC. The web printing workstation may prepare that label. After it
   is applied, scan the same SSCC to verify it:

   ```http
   POST /api/v1/manufacturer/aggregation/shipper-sessions/101/verify-parent
   ```

   ```json
   {"raw": "(00)<shipper-sscc>"}
   ```

   A mismatch leaves children and the intended parent unchanged. A match
   atomically finalizes the local relationship and initiates TrackIQ packing.
   Reopening the app before verification must use `GET .../sessions/:id`; it
   must not request another SSCC.

## Shipper session corrections

A scan can be removed before the shipper is finalized with:

```http
DELETE /api/v1/manufacturer/aggregation/shipper-sessions/101/scans/<serial>
```

An unfinished scanning session can be cancelled with:

```http
POST /api/v1/manufacturer/aggregation/shipper-sessions/101/cancel
```

Both routes are generic to shipper sessions, require a fresh `Idempotency-Key`,
and are scoped to the token's organization: another organization's session id
returns `not_found`. Removing a scan returns the session to `scanning`;
cancelling releases an assigned, unverified label when one is held. These are
scanning-only corrections. Generated shippers are already final, so they have
no cancellation or confirmation route.

## Pallets (packer flow)

Before opening or resuming a pallet, the mobile client should show destinations
derived from loose, pallet-eligible shippers at the packer's site. The user
searches destination fields only; the client must not offer an independent
destination picker or search by SSCC, product, or batch.

```http
GET /api/v1/manufacturer/pallets/destinations?search=warehouse
```

```json
{
  "data": {
    "destinations": [
      {
        "gln": "6164000000018",
        "name": "Example Warehouse",
        "address": "Industrial Area",
        "city": "Nairobi",
        "country": "KE",
        "shipper_count": 2,
        "unit_count": 20,
        "shippers": [
          {
            "id": 41,
            "sscc": "061640000000000018",
            "gtin": "06164000000015",
            "batch": "BATCH-A",
            "order_number": "PO-EXAMPLE",
            "unit_count": 10
          }
        ]
      }
    ]
  }
}
```

Each group contains only completed shippers from the current site that have
contents and are not already on a pallet, shipment, another active pallet
draft, or another pallet session. An empty `search` returns every eligible
destination. Search matches destination name, GLN, address, city, or country;
it intentionally does not match a shipper SSCC. Once the user chooses a group,
show its `shippers` for selection. The first accepted shipper supplies the
pallet destination, and every later shipper is required by the server to share
that same destination.

The packer flow keeps one owned draft per mobile user. Only Save reads
`Idempotency-Key`; create, scan, and delete rely on the server's draft state and
are repeatable as described below. Start the draft once and reuse the returned
`id` until the pallet is saved:

```http
POST /api/v1/manufacturer/pallets
```

The first call returns `201`; a repeat returns `200` with the same draft. A
draft body looks like this:

```json
{
  "data": {
    "id": "<draft-uuid>",
    "status": "draft",
    "to_gln": "<destination-gln>",
    "to_name": "Example Warehouse",
    "suggested_po": "PO-EXAMPLE",
    "shippers": []
  }
}
```

Fetch the current draft at any time with
`GET /api/v1/manufacturer/pallets/:id`. A draft belonging to another user or
organization returns `not_found`.

Claim a completed shipper by scanning its label:

```http
POST /api/v1/manufacturer/pallets/:id/scans
```

```json
{"raw":"(00)<shipper-sscc>"}
```

A new claim returns `201`; repeating a shipper already on this draft returns
`200` with the same scan payload:

```json
{
  "data": {
    "sscc": "<shipper-sscc>",
    "gtin": "<gtin>",
    "batch_no": "BATCH-A",
    "count": 10,
    "claimed_at": "2026-11-27T09:00:00Z"
  }
}
```

Remove a claim with
`DELETE /api/v1/manufacturer/pallets/:id/scans/<shipper-sscc>`; the response is
`204`. Removing the last claim clears the draft destination.

Save with a fresh `Idempotency-Key` for the first attempt and the confirmed PO:

```http
POST /api/v1/manufacturer/pallets/:id/save
Idempotency-Key: <new UUID>
```

```json
{"order_number":"PO-EXAMPLE"}
```

The response is the saved pallet:

```json
{
  "data": {
    "id": "<draft-uuid>",
    "status": "saved",
    "sscc": "<pallet-sscc>",
    "shipper_count": 2,
    "order_number": "PO-EXAMPLE",
    "from_gln": "<origin-gln>",
    "from_name": "Factory",
    "to_gln": "<destination-gln>",
    "to_name": "Example Warehouse"
  }
}
```

Retry the same Save with the same key after an uncertain response; it returns
the same pallet without another GS1 call. A different key on an already-saved
draft also returns the saved pallet. On an unsaved draft, reusing a key with a
different PO returns `idempotency_conflict`. Missing the header returns
`bad_request`; a blank PO returns `po_required`; saving without claims returns
`empty_pallet`.

The first accepted shipper locks the destination. Later shippers must have the
same destination, and a shipper with no destination is rejected. The PO is
suggested when every claimed shipper shares the same non-blank `order_number`,
otherwise `suggested_po` is `null`; the client still has to confirm it at Save.
The confirmed PO is stored on the pallet only. The pallet's destination party
name and address come from the shippers, or from GS1 directory lookup when
missing; a failed lookup leaves the address `nil` and does not fail the save.
Mixed products and lots are allowed, but duplicate, in-transit, uncompleted,
blocked, already-parented, already-shipped, cross-organization, claimed, and
different-destination shippers are rejected.

## Pallet sessions (label-verification flow)

The older `/api/v1/manufacturer/aggregation/pallet-sessions/*` routes remain for
the session-based label-verification flow. They now use the same eligibility
rules as the packer flow:

1. Start `POST /api/v1/manufacturer/aggregation/pallet-sessions` with `{}`.
2. Scan completed shipper labels at
   `POST /api/v1/manufacturer/aggregation/pallet-sessions/:id/scans` with
   `{"raw":"(00)<shipper-sscc>"}`.
3. Finish physical loading with
   `POST /api/v1/manufacturer/aggregation/pallet-sessions/:id/finish-loading`.
   This changes the stage to `awaiting_sscc`; it does not finalize the pallet.
4. Request the pallet identity with `POST .../allocate-sscc`. The server creates
   one SSCC only after loading has finished. Destination comes from the
   captured shippers; include only the PO for batches whose order details were
   deferred:

   ```json
   {"order_number":"PO-EXAMPLE"}
   ```

5. After applying the label call `POST .../verify-parent` with its scanned
   SSCC. Only a matching scan finalizes the pallet and initiates TrackIQ
   SSCC-to-SSCC packing.

## Error and recovery rules

Important error codes include `bad_request`, `idempotency_conflict`,
`not_found`, `not_editable`, `empty_pallet`, `po_required`, `unreadable`,
`unknown_shipper`, `shipper_blocked`, `shipper_not_completed`,
`shipper_in_transit`, `already_aggregated`, `on_shipment`, `empty_shipper`,
`already_claimed`, `missing_destination`, `different_destination`,
`duplicate_scan`, `wrong_product_or_batch`, `capacity_reached`,
`parent_mismatch`, `no_available_sscc`, `sscc_prerequisites_missing`,
`unsupported_preparation_method`, `unexpected_serial`, `serial_reserved`,
`serials_not_available`, `shipper_not_ready`, `scan_not_found`,
`reconciliation_required`, `invalid_session_stage`, `unavailable`,
`unconfigured`, `unauthorized`, `forbidden`, `invalid_destination`,
`unknown_serial`, and `gs1_rejected`. `gs1_rejected` carries GS1's own reason
in the message (for example "GS1 rejected the shipper: to.gln not found.").
`not_unpacked` now only means the serial is already packed. A failure response means the
scan or transition was not accepted; the client should show the error and
retain focus for the next scan.

If network acknowledgement is uncertain, fetch the session before rescanning.
The backend's unique constraints make an accepted product/shipper unavailable
to another active aggregation session. Calls to GS1
`create_serialised_datamatrix` and `create_shipper_sscc` carry an
`Idempotency-Key` derived from the request body, so a retried request returns
GS1's original result instead of issuing new codes; a `409` (still processing)
is retried. Other GS1 create endpoints have no idempotency, so confirmed
allocations are retained locally and uncertain outcomes are marked
`reconciliation_required`. TrackIQ status is external
reporting state; a locally completed session is retained when TrackIQ is
unavailable.

## External limitation

GS1 `create_shipper_sscc` requires a destination GLN or a destination address
and carries the serial aggregation. Pallet `create_sscc` additionally requires a customer PO and
destination GLN; a destination address is not required when directory lookup
cannot resolve one. The backend never invents a PO or destination. A shipper
without the required destination reports `sscc_prerequisites_missing`; a pallet
without a confirmed PO reports `po_required`. Neither is an uncertain outcome
and neither must be shown as reconciliation-required. Future
receiving/aggregation-sync support is a GS1 API requirement, not an endpoint
implemented by this application.
