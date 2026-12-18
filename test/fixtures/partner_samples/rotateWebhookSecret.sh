curl -X POST \
  "https://api.thamanidawa.com/partner/v1/webhooks/7c9e6679-7425-40de-944b-e07fc1f90ae7/rotate-secret" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "overlap_hours": 24
  }'
