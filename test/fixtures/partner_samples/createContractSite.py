import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/contract-manufacturers/12/sites",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "address": "Namanga Road, Kitengela",
        "gln": "6161234000017",
        "name": "Kitengela plant",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
