import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/contract-manufacturers/12",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
