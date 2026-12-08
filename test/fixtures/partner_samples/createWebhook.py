import os

import requests

response = requests.post(
    "https://api.thamanidawa.com/partner/v1/webhooks",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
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
