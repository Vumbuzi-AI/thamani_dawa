curl -X POST \
  "https://api.thamanidawa.com/partner/v1/serial-batches" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "expiry_date": "2028-11-30",
    "external_batch_id": "LOT-2026-114",
    "gtin": "00012345600012",
    "lot": "L114",
    "production_date": "2026-12-01",
    "quantity": 5000,
    "ship_from_gln": "0614141000012"
  }'
