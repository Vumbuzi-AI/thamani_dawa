curl -X POST \
  "https://api.thamanidawa.com/partner/v1/shipments/7c9e6679-7425-40de-944b-e07fc1f90ae7/dispatch" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "event_time": "2026-12-02T09:35:00+03:00",
    "ssccs": [
      "061600000000000050"
    ]
  }'
