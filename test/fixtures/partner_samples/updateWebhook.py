import os

import requests

response = requests.patch(
    "https://api.thamanidawa.com/partner/v1/webhooks/7c9e6679-7425-40de-944b-e07fc1f90ae7",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    json={
        "active": False,
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
