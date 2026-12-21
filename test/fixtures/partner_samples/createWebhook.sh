curl -X POST \
  "https://api.thamanidawa.com/partner/v1/webhooks" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "event_types": [
      "job.completed",
      "job.failed",
      "shipment.dispatched",
      "shipment.cancelled",
      "event.confirmed",
      "event.rejected",
      "event.unknown"
    ],
    "url": "https://erp.example.com/hooks/thamani"
  }'
