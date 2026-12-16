// Node.js 18 or newer. Save as an .mjs file.

const response = await fetch("https://api.thamanidawa.com/partner/v1/stock/resolve", {
  method: "POST",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    "scan": "(00)061600000000000050",
    "site_gln": "0614141000012"
  }),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
