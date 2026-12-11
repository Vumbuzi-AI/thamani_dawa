import os

import requests

response = requests.post(
    "https://api.thamanidawa.com/partner/v1/gs1/parse",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    json={
        "scan": "(01)00012345600012(17)271231(10)LOT1(21)ABC123",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
