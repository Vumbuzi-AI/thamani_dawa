import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/logistic-units",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "destination_gln": "0614141000029",
        "external_unit_id": "SHIPPER-001",
        "kind": "shipper",
        "serial_batch_id": "c2f4a1d0-6b1e-4a53-8f9a-1d2e3c4b5a69",
        "serials": [
            "000001",
            "000002",
        ],
        "ship_from_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
