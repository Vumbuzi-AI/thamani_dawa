import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/disposals",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "items": [
            {
                "batch_id": 3301,
                "quantity": 12,
            },
        ],
        "kind": "supplier_return",
        "reason": "Damaged in transit",
        "site_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
