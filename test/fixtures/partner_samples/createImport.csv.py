import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/imports",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
        "Content-Type": "text/csv",
    },
    params={
        "mode": "validate",
        "ship_from_gln": "0614141000012",
    },
    data=open("manifest.csv", "rb").read(),
    timeout=30,
)
response.raise_for_status()
print(response.json())
