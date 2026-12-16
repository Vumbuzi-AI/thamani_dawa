curl -X POST \
  "https://api.thamanidawa.com/partner/v1/stock/resolve" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "scan": "(00)061600000000000050",
    "site_gln": "0614141000012"
  }'
