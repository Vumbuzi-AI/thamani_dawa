// Node.js 18 or newer. Save as an .mjs file.
import { randomUUID } from "node:crypto";

// Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
const response = await fetch("https://api.thamanidawa.com/partner/v1/logistic-units", {
  method: "POST",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Idempotency-Key": randomUUID(),
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    "destination_gln": "0614141000029",
    "external_unit_id": "SHIPPER-001",
    "kind": "shipper",
    "serial_batch_id": "c2f4a1d0-6b1e-4a53-8f9a-1d2e3c4b5a69",
    "serials": [
      "000001",
      "000002"
    ],
    "ship_from_gln": "0614141000012"
  }),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
