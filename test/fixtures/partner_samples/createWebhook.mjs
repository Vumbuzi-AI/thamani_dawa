// Node.js 18 or newer. Save as an .mjs file.

const response = await fetch("https://api.thamanidawa.com/partner/v1/webhooks", {
  method: "POST",
  headers: {
    Authorization: `Bearer ${process.env.TD_API_KEY}`,
    "Content-Type": "application/json",
  },
  body: JSON.stringify({
    "event_types": [
      "job.completed",
      "job.failed",
      "shipment.dispatched",
      "shipment.cancelled",
      "event.confirmed",
      "event.rejected",
      "event.unknown"
    ],
    "url": "https://erp.example.com/hooks/thamani"
  }),
});
if (!response.ok) {
  throw new Error(`${response.status} ${await response.text()}`);
}
console.log(await response.json());
