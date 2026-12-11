curl -X POST \
  "https://api.thamanidawa.com/partner/v1/logistic-units" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "destination_gln": "0614141000029",
    "external_unit_id": "SHIPPER-001",
    "kind": "shipper",
    "serial_batch_id": "c2f4a1d0-6b1e-4a53-8f9a-1d2e3c4b5a69",
    "serials": [
      "000001",
      "000002"
    ],
    "ship_from_gln": "0614141000012"
  }'
