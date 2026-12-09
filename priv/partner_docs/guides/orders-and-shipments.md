# Orders, shipments and dispatch

The flow for a Distributor ERP: create the order, send a manifest of the serialized items, then record dispatch once the goods leave.

## 1. Create the order

`createOrder` takes the ship-from and destination GLNs and the expected quantity for each GTIN.

```json-request
{
  "external_order_id": "ERP-001",
  "ship_from_gln": "0614141000012",
  "destination_gln": "0614141000029",
  "lines": [{"gtin": "00012345600012", "quantity": 2}]
}
```

The response is `201` with a draft order and `Location: /partner/v1/orders/{id}`. Read it with `getOrder`, or find it by `external_order_id` and `ship_from_gln` with `lookupOrder`.

## 2. Send the shipment manifest

`createShipment` sends the parcels and the serialized items in each one.

```json-request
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

An item may carry a GS1 `scan` string instead of `gtin` and `serial`. Leave out `sscc` to have a new label allocated, or supply an existing SSCC to verify its contents. The `202` response holds the shipment ID and a job ID. Follow `Location` or call `getShipment`.

Several manifests can fulfil one order, up to its GTIN quantities. A reservation does not move physical stock.

## 3. Record dispatch

After the goods physically leave, call `dispatchShipment` with the real event time and every confirmed SSCC.

```json-request
{
  "event_time": "2026-12-02T09:35:00+03:00",
  "ssccs": ["061600000000000050"]
}
```

Use whole seconds for `event_time`. Creating a manifest, previewing or printing labels never dispatches a shipment. Only this call does. The response is the shipment, for example with `allocation_state` `confirmed`, `physical_state` `dispatched` and `epcis_state` `queued`.

## Read a shipment later

Use `getShipment` with the ID, or `lookupShipment` with `external_shipment_id` and `ship_from_gln`.
