curl -X PATCH \
  "https://api.thamanidawa.com/partner/v1/webhooks/7c9e6679-7425-40de-944b-e07fc1f90ae7" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "active": false
  }'
