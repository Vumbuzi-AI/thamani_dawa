import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/orders/7c9e6679-7425-40de-944b-e07fc1f90ae7/shipments",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "external_shipment_id": "SHIP-001",
        "parcels": [
            {
                "external_parcel_id": "CASE-001",
                "items": [
                    {
                        "gtin": "00012345600012",
                        "serial": "000042",
                    },
                ],
            },
        ],
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
