import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/webhooks",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "event_types": [
            "job.completed",
            "job.failed",
            "shipment.dispatched",
            "shipment.cancelled",
            "event.confirmed",
            "event.rejected",
            "event.unknown",
        ],
        "url": "https://erp.example.com/hooks/thamani",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
