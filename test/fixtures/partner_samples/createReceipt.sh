curl -X POST \
  "https://api.thamanidawa.com/partner/v1/receipts" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "from_gln": "0614141000029",
    "ship_to_gln": "0614141000012",
    "ssccs": [
      "061600000000000050"
    ]
  }'
