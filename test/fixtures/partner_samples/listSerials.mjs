// Node.js 18 or newer. Save as an .mjs file.

const response = await fetch("https://api.thamanidawa.com/partner/v1/serial-batches/7c9e6679-7425-40de-944b-e07fc1f90ae7/serials", {
  method: "GET",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
  },
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
