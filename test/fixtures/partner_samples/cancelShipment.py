import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/shipments/7c9e6679-7425-40de-944b-e07fc1f90ae7/cancel",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "reason": "Customer cancelled the order",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
