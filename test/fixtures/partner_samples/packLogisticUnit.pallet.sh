curl -X POST \
  "https://api.thamanidawa.com/partner/v1/logistic-units" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "external_unit_id": "PALLET-001",
    "kind": "pallet",
    "order_number": "PO-1001",
    "ship_from_gln": "0614141000012",
    "ssccs": [
      "061600000000000050"
    ]
  }'
