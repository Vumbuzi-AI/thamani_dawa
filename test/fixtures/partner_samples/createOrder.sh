curl -X POST \
  "https://api.thamanidawa.com/partner/v1/orders" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "destination_gln": "0614141000029",
    "external_order_id": "ERP-001",
    "lines": [
      {
        "gtin": "00012345600012",
        "quantity": 2
      }
    ],
    "ship_from_gln": "0614141000012"
  }'
