curl -X POST \
  "https://api.thamanidawa.com/partner/v1/disposals" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "items": [
      {
        "batch_id": 3301,
        "quantity": 12
      }
    ],
    "kind": "supplier_return",
    "reason": "Damaged in transit",
    "site_gln": "0614141000012"
  }'
