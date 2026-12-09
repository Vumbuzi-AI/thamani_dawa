curl -X POST \
  "https://api.thamanidawa.com/partner/v1/gs1/parse" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "scan": "(01)00012345600012(17)271231(10)LOT1(21)ABC123"
  }'
