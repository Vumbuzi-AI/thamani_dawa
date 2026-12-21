// Node.js 18 or newer. Save as an .mjs file.
import { randomUUID } from "node:crypto";

// Store the Idempotency-Key with your ERP transaction and reuse it when retrying.
const response = await fetch("https://api.thamanidawa.com/partner/v1/contract-manufacturers/12/sites", {
  method: "POST",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Idempotency-Key": randomUUID(),
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    "address": "Namanga Road, Kitengela",
    "gln": "6161234000017",
    "name": "Kitengela plant"
  }),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
