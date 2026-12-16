import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/orders",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "destination_gln": "0614141000029",
        "external_order_id": "ERP-001",
        "lines": [
            {
                "gtin": "00012345600012",
                "quantity": 2,
            },
        ],
        "ship_from_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
