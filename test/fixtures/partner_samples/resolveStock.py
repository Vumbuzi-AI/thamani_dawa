import os

import requests

response = requests.post(
    "https://api.thamanidawa.com/partner/v1/stock/resolve",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    json={
        "scan": "(00)061600000000000050",
        "site_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
