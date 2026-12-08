# Asynchronous jobs

Some operations queue work and return `202 Accepted` instead of the finished resource: `createSerialBatch`, `packLogisticUnit`, `createImport`, and `createShipment` for a Distributor manifest.

The `202` body names the resource and its job. The `Location` header points at where to read it.

## Poll until the job finishes

1. Read the `Location` header from the `202` response.
2. Call `getJob` with the job ID, or read the resource itself, for example `getShipment` or `getSerialBatch`.
3. Wait between polls and stop when the job reports a final state.
4. For an import, call `listJobResults` for the per-row results. Pass `next_cursor` back as `cursor` while it is present. Add `format=csv` for a dated, Excel-safe attachment.

Use the `Location` from the response rather than building the URL yourself. Keep the job ID, resource ID, your external references and the `request_id` from error responses. They are what you quote when reconciling a result.

## Shipment states

A shipment reports three separate states. They change independently.

- `allocation_state`: queued, confirmed, rejected or needs review.
- `physical_state`: for example `dispatched` after you record dispatch.
- `epcis_state`: not started, queued, confirmed, rejected or unknown.

An `epcis_state` of `queued` means the shipping event is waiting to be sent. Do not treat an SSCC, a dispatch confirmation or `queued` as proof that the event was stored downstream. Only `confirmed` reports a stored event.
