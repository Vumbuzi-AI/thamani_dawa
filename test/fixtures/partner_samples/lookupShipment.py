import os

import requests

response = requests.get(
    "https://api.thamanidawa.com/partner/v1/shipments",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
    },
    params={
        "external_shipment_id": "SHIP-001",
        "ship_from_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
