import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/gs1/glns",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    params={
        "q": "Mombasa",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
