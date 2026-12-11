// Node.js 18 or newer. Save as an .mjs file.
import { randomUUID } from "node:crypto";

// Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
const response = await fetch("https://api.thamanidawa.com/partner/v1/orders/7c9e6679-7425-40de-944b-e07fc1f90ae7/shipments", {
  method: "POST",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Idempotency-Key": randomUUID(),
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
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
  }),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
