// Node.js 18 or newer. Save as an .mjs file.
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

// Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
const response = await fetch("https://api.thamanidawa.com/partner/v1/imports?mode=validate&ship_from_gln=0614141000012", {
  method: "POST",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Idempotency-Key": randomUUID(),
    "Content-Type": "text/csv",
  },
  body: readFileSync("manifest.csv"),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
