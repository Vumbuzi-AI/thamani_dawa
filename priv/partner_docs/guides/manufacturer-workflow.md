# Manufacturer workflow

A Manufacturer integration issues serials for a lot, packs them into shippers and pallets, and sends manifests of those units.

## Issue serials

`createSerialBatch` takes `external_batch_id`, `ship_from_gln`, an active organization `gtin`, `lot`, `quantity`, `production_date` and `expiry_date` in ISO format. Issuance runs as a job and does not depend on any order.

Poll `getSerialBatch` or the job `Location`. When it finishes, `listSerials` returns the stored serials in pages of up to 100. Pass `next_cursor` back as `cursor`. A generated serial is issued. The separate `packed` flag shows that it has been put in a shipper.

## Pack logistic units

`packLogisticUnit` builds shippers and pallets.

- For `kind` `shipper`, send `external_unit_id`, `ship_from_gln`, `destination_gln`, `serial_batch_id` and the distinct `serials` being packed.
- For `kind` `pallet`, send `external_unit_id`, `ship_from_gln`, the confirmed child `ssccs` and the GS1 packing `order_number`. The order number is label metadata. Packing does not create an order or a shipment.

`getLogisticUnit` returns the confirmed parent SSCC and the packed contents once the job is done. A lot's shipper allocation uses one destination GLN.

## Send a manifest of units

A Manufacturer manifest uses `units` instead of `parcels`:

```json-request
{"external_shipment_id": "SHIP-002", "units": [{"kind": "pallet", "sscc": "061600000000000050"}]}
```

`kind` is `shipper` or `pallet`. Supply an eligible SSCC, or the opaque `id` returned by `getLogisticUnit`. The unit must be confirmed at the site's GLN. A Manufacturer manifest returns `201`. Dispatch it with `dispatchShipment` as described in `orders-and-shipments`.
