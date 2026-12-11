import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/serial-batches/7c9e6679-7425-40de-944b-e07fc1f90ae7/serials",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
