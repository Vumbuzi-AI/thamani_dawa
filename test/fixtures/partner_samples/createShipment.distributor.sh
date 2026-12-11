curl -X POST \
  "https://api.thamanidawa.com/partner/v1/orders/7c9e6679-7425-40de-944b-e07fc1f90ae7/shipments" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Idempotency-Key: $(uuidgen)" \
  -H "Content-Type: application/json" \
  -d '{
    "external_shipment_id": "SHIP-001",
    "parcels": [
      {
        "external_parcel_id": "CASE-001",
        "items": [
          {
            "gtin": "00012345600012",
            "serial": "000042"
          }
        ]
      }
    ]
  }'
