# Manual manufacturer workflow test guide

## Start locally

```bash
mix ecto.migrate
mix phx.server
```

Use a manufacturer-role account at `http://localhost:5780/manufacturer`
(the configured development port; override with `PORT` if needed).
Configure the organization's GS1 and manufacturer TrackIQ credentials in the
existing organization settings. In development/test, use the existing member
API stub/configuration; never point a test at production allocation endpoints.

## Web preparation

The explicit **manufacturing for stock** choice is off by default. An admin can
expose it in **Manufacturer → Settings** with **Allow manufacturing for stock
during serial generation**. This toggle does not gate deferred destinations:
the serial wizard's order and destination fields are optional for every
organization, because GS1's serialisation endpoint does not need them.

1. Open **Manufacturer → Products** and select a GS1-synchronised product.
2. Select **Generate serials**. Step 1 is **Batch details**: it records the
   lot, dates, packs to serialize, and packs per shipper; the pack quantity
   must divide evenly. The origin facility/company/address is resolved from
   the signed-in manufacturing site and shown as a read-only summary; no
   manual From GLN, company, or address fields exist.
3. Step 2 is **Order details**. It defaults to **Yes, for an existing customer
   order**. The PO and destination are optional: leave them blank to assign a
   genuine destination when shippers are created. If you enter a GLN, choose it
   from the registry search; destination company/address are read-only and
   cannot be typed. When the stock setting is enabled, a second **No,
   manufacturing for stock** radio appears; selecting it hides the order fields.
4. Press **Generate serials** once. This requests only product serials; it
   does not allocate SSCCs. Visit **Inventory → Batches** and refresh after
   the allocation worker runs.

Expected state: product serialization is pending, allocating, completed,
failed, or reconciliation-required. A completed serialization with zero SSCCs
is valid and ready for later aggregation.

5. Open **Manufacturer → Aggregation**, then select **Create shippers** for the
   batch. The page shows the batch values captured during serial generation and
   makes no GS1 call. Press **Create shippers** to mark the batch ready for the
   mobile app. Destination-free batches display a warning until a genuine GLN
   is selected at shipper/pallet creation; serialization remains unaffected.

Download batch serials from the batch/product serial export action. The CSV is
locally persisted generated serials and does not create packing relationships.

## Exercise the real mobile API with curl

Obtain a mobile access token through the existing `/api/v1/login` flow, then
set variables:

```bash
API=http://localhost:5780/api/v1
TOKEN='mobile-access-token'
AUTH=(-H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json')
```

Use a new `Idempotency-Key` for every new intent. Reuse the same key only to
retry an unacknowledged request.

```bash
# list ready / aggregating batches
curl "${AUTH[@]}" "$API/manufacturer/aggregation/batches"

# mark the batch ready for packing (no SSCC is created)
curl "${AUTH[@]}" -H 'Idempotency-Key: prepare-1' \
  -d '{"method":"during_packing"}' \
  "$API/manufacturer/aggregation/batches/42/prepare"

# start a shipper session
curl "${AUTH[@]}" -H 'Idempotency-Key: shipper-start-1' \
  -d '{"batch_id":42}' \
  "$API/manufacturer/aggregation/shipper-sessions"

# scan a product DataMatrix; repeat until capacity
curl "${AUTH[@]}" -H 'Idempotency-Key: scan-1' \
  -d '{"raw":"(01)06161527660031(10)BATCH001(21)SERIAL001"}' \
  "$API/manufacturer/aggregation/shipper-sessions/101/scans"

# final parent verification; an incorrect SSCC returns parent_mismatch and preserves progress
curl "${AUTH[@]}" -H 'Idempotency-Key: verify-1' \
  -d '{"raw":"(00)006141411234567890"}' \
  "$API/manufacturer/aggregation/shipper-sessions/101/verify-parent"
```

After product capacity the response stage is `awaiting_sscc`; call `POST
/manufacturer/aggregation/shipper-sessions/:id/request-sscc`. It returns 202
while a durable worker calls `create_shipper_sscc` with the serials scanned in
that session. Once the response reports an available allocation, call
`assign-sscc`, print the returned SSCC from its Inventory label page, then call
`verify-parent`. Reprinting never allocates another SSCC.

For recovery, stop after any accepted scan and call `GET
/manufacturer/aggregation/sessions/:id`; it returns the persisted count,
items, assigned parent and stage. Resume with that same session ID.

For a pallet:

```bash
curl "${AUTH[@]}" -H 'Idempotency-Key: pallet-start-1' -d '{}' \
  "$API/manufacturer/aggregation/pallet-sessions"
curl "${AUTH[@]}" -H 'Idempotency-Key: pallet-scan-1' \
  -d '{"raw":"(00)006141411234567890"}' \
  "$API/manufacturer/aggregation/pallet-sessions/202/scans"
curl "${AUTH[@]}" -H 'Idempotency-Key: pallet-finish-1' -d '{}' \
  "$API/manufacturer/aggregation/pallet-sessions/202/finish-loading"
curl "${AUTH[@]}" -H 'Idempotency-Key: pallet-allocate-1' -d '{}' \
  "$API/manufacturer/aggregation/pallet-sessions/202/allocate-sscc"
curl "${AUTH[@]}" -H 'Idempotency-Key: pallet-verify-1' \
  -d '{"raw":"(00)006141411234567883"}' \
  "$API/manufacturer/aggregation/pallet-sessions/202/verify-parent"
```

The pallet scan rejects different known destinations and mixing destination-
assigned with destination-free shippers. Mixed products/lots with the same
destination are valid.

## Labels, inventory, and TrackIQ

Use **Manufacturer → Inventory → Shippers/Pallets** and the existing label
views for manual browser printing. Browser printing is manual; the platform
only records label preparation and the final scan evidence, not printer output.
Completed shippers expose locally verified contents and CSV exports. TrackIQ
events appear in the manufacturer EPCIS view as pending, accepted, rejected,
or blocked; packing waits for accepted commissioning, and pallet packing waits
for accepted shipper packing.
