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
        "external_unit_id": "PALLET-001",
        "kind": "pallet",
        "order_number": "PO-1001",
        "ship_from_gln": "0614141000012",
        "ssccs": [
            "061600000000000050",
        ],
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
