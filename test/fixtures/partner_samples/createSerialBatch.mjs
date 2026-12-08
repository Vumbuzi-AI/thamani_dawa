// Node.js 18 or newer. Save as an .mjs file.
import { randomUUID } from "node:crypto";

// Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
const response = await fetch("https://api.thamanidawa.com/partner/v1/serial-batches", {
  method: "POST",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Idempotency-Key": randomUUID(),
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    "expiry_date": "2028-11-30",
    "external_batch_id": "LOT-2026-114",
    "gtin": "00012345600012",
    "lot": "L114",
    "production_date": "2026-12-01",
    "quantity": 5000,
    "ship_from_gln": "0614141000012"
  }),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
