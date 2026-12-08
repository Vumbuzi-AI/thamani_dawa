import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/receipts/incoming",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    params={
        "ship_to_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
