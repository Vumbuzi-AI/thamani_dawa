# Bulk import for Distributors

`createImport` brings in many orders and shipments in one request, as a CSV file or as JSON. It is for Distributors and returns `202` with a job.

## Send a CSV

Each CSV row is one serialized item. The header is:

```text
external_order_id,external_shipment_id,external_parcel_id,ship_from_gln,destination_gln,sscc,scan,gtin,serial
```

This request uses the API host configured for this site. Use the hosts your Thamani Dawa contact gives you.

```bash
curl -X POST \
  "{{TD_API_BASE}}/imports?mode=validate&ship_from_gln=0614141000012" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: text/csv" \
  --data-binary @manifest.csv
```

The reader groups rows by shipment and parcel, and works out order quantities from every row for each order and GLN pair in the file. Keep an order's rows together across retries. If your ERP has planned quantities that differ from the serialized rows, send JSON instead.

## Send JSON

Send `mode`, `ship_from_gln` and either a `csv` string or an `entries` array. An entry wraps the exact order and shipment bodies under `order` and `shipment`. Leave out `shipment` for a quantity-only draft.

## Validate, then submit

- `mode=validate` runs read-only stock checks and stores a report. Nothing is allocated.
- `mode=submit` rechecks stock and rights. A shipment with a problem is held as a whole while the others continue. Fix the held rows and upload the file again. Shipments that already completed replay without change.

Each import covers one ship-from site. For a JSON submission to dispatch after allocation, include `"dispatch": {"event_time": "..."}`. It also needs the dispatch grant. CSV submissions only prepare shipments.

## Read the result

Poll `getJob`, then call `listJobResults` for the rows. It is cursor-paginated. Add `format=csv` for a CSV attachment.

## Limits

An import is limited to 10,000 CSV rows, 2,000 import entries, 100 parcels per shipment and 2,000 items per shipment. A larger request returns `413 request_too_large`. Split the file and send the parts separately.
