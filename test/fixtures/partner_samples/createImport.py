import os
import uuid

import requests

# Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
response = requests.post(
    "https://api.thamanidawa.com/partner/v1/imports",
    headers={
        "Authorization": f"Bearer {os.environ['TD_API_KEY']}",
        "Idempotency-Key": str(uuid.uuid4()),
    },
    json={
        "entries": [
            {
                "order": {
                    "destination_gln": "0614141000029",
                    "external_order_id": "ERP-001",
                    "lines": [
                        {
                            "gtin": "00012345600012",
                            "quantity": 2,
                        },
                    ],
                    "ship_from_gln": "0614141000012",
                },
                "shipment": {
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
            },
        ],
        "mode": "validate",
        "ship_from_gln": "0614141000012",
    },
    timeout=30,
)
response.raise_for_status()
print(response.json())
