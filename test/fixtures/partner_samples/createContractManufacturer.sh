curl -X POST \
  "https://api.thamanidawa.com/partner/v1/contract-manufacturers" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "gln": "6161234000017"
  }'
