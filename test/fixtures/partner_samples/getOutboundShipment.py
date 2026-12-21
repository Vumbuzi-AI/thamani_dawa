import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/outbound-shipments/distributor-4182",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
