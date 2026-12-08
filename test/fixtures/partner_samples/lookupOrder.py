import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/orders",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    params={
        "external_order_id": "ERP-001",
        "ship_from_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
