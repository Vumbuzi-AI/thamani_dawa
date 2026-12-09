# Partner API changelog, newest first. Read by ThamaniDawa.PartnerDocs.Changelog
# at compile time for /changelog and /changelog.rss on the docs host.
#
# Each entry: date (nil for planned), version path, kind (:released or :planned),
# summary, and changes as {label, [routes]}. Dates follow the commits that added
# the routes.
[
  %{
    date: nil,
    version: "/partner/v1",
    kind: :planned,
    summary:
      "Planned routes let partners push their own serials, packing hierarchies and EPCIS events, decommission serials, unpack or repack logistic units and get labels for them. They also let partners trace one identifier, retry a rejected event and list active recalls.",
    changes: [
      {"Planned",
       [
         "POST /serial-batches/{id}/serials",
         "POST /hierarchies",
         "POST /events",
         "GET /trace/{identifier}",
         "GET /recalls",
         "POST /serial-batches/{id}/decommission",
         "POST /logistic-units/{id}/unpack",
         "GET /logistic-units/{id}/label",
         "POST /events/{id}/retry"
       ]}
    ]
  },
  %{
    date: ~D[2026-12-04],
    version: "/partner/v1",
    kind: :released,
    summary:
      "Adds master data, receiving and stock, events, webhooks, shipment cancel and GS1 Kenya account routes to the Partner API.",
    changes: [
      {"Added",
       [
         "GET /me",
         "GET /locations",
         "GET /products",
         "GET /gs1/gtin/{gtin}",
         "GET /gs1/gln/{gln}",
         "POST /gs1/parse"
       ]},
      {"Added",
       [
         "GET /receipts/incoming",
         "POST /receipts",
         "GET /stock",
         "POST /stock/resolve",
         "POST /disposals"
       ]},
      {"Added", ["GET /events", "GET /events/{id}"]},
      {"Added",
       [
         "GET /webhooks",
         "POST /webhooks",
         "PATCH /webhooks/{id}",
         "DELETE /webhooks/{id}",
         "POST /webhook-deliveries/{id}/redeliver"
       ]},
      {"Added", ["POST /shipments/{id}/cancel"]},
      {"Added", ["GET /gs1/balance", "GET /ssccs/{sscc}"]}
    ]
  },
  %{
    date: ~D[2026-12-02],
    version: "/partner/v1",
    kind: :released,
    summary: "Adds distributor bulk import.",
    changes: [{"Added", ["POST /imports"]}]
  },
  %{
    date: ~D[2026-11-17],
    version: "/partner/v1",
    kind: :released,
    summary:
      "First Partner API routes: orders, shipments, dispatch, serial batches, logistic units and jobs.",
    changes: [
      {"Added",
       ["POST /orders", "POST /orders/{order_id}/shipments", "POST /shipments/{id}/dispatch"]},
      {"Added", ["POST /serial-batches", "POST /logistic-units", "GET /jobs/{id}"]}
    ]
  }
]
