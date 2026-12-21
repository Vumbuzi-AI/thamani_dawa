curl -X POST \
  "https://api.thamanidawa.com/partner/v1/contract-manufacturers/12/sites" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "address": "Namanga Road, Kitengela",
    "gln": "6161234000017",
    "name": "Kitengela plant"
  }'
