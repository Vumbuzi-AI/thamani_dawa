import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/serial-batches",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "expiry_date": "2028-11-30",
        "external_batch_id": "LOT-2026-114",
        "gtin": "00012345600012",
        "lot": "L114",
        "production_date": "2026-12-01",
        "quantity": 5000,
        "ship_from_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
