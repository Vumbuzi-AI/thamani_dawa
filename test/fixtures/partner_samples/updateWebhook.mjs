// Node.js 18 or newer. Save as an .mjs file.

const response = await fetch("https://api.thamanidawa.com/partner/v1/webhooks/7c9e6679-7425-40de-944b-e07fc1f90ae7", {
  method: "PATCH",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    "active": false
  }),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
