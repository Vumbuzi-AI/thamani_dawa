// Node.js 18 or newer. Save as an .mjs file.

const response = await fetch("https://api.thamanidawa.com/partner/v1/shipments?external_shipment_id=SHIP-001&ship_from_gln=0614141000012", {
  method: "GET",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
  },
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
