import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/gs1/gln/0614141000029",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
