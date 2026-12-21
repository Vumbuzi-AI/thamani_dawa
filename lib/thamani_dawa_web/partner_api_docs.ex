defmodule ThamaniDawaWeb.PartnerApiDocs do
  @moduledoc """
  The Partner API reference shown in the portal (`/org/partner-api/docs`).

  Kept as data so the page can filter by the organization's roles and render
  consistent request/response blocks. `docs/partner-api/openapi.yaml` is the
  machine contract (see `ThamaniDawa.PartnerDocs.Spec`); for the published
  operations the two must agree, and a test checks their grants and roles.
  """

  alias ThamaniDawa.PartnerDocs.Spec

  @both [:distributor, :manufacturer]

  def base_path, do: "/partner/v1"

  @doc "The production API address shown in docs, whatever host serves the page."
  def base_url, do: "https://thamanidawa.com" <> base_path()

  def use_cases do
    [
      %{
        id: "manufacturer-production",
        role: "Manufacturer",
        title: "Serialize a production lot and build logistics units",
        outcome:
          "Issue GS1 serials, pack cases, aggregate a pallet and receive completion webhooks.",
        steps: [
          "Create a serial batch and persist the returned job and resource locations.",
          "Poll the job or consume job.completed, then page through the issued serials.",
          "Create shipper logistic units from actual serials, then a pallet from confirmed shipper SSCCs.",
          "Create the order and shipment only when the goods are ready to leave the plant.",
          "Dispatch with the physical event time and monitor the PPB EPCIS state."
        ]
      },
      %{
        id: "distributor-fulfilment",
        role: "Distributor",
        title: "Receive, allocate and dispatch serialized stock",
        outcome:
          "Book inbound SSCCs, prepare an ERP order and dispatch verified serialized items.",
        steps: [
          "Read incoming consignments or receive supplier SSCCs into the destination GLN.",
          "Read stock or resolve a scan before promising inventory to an order.",
          "Create an order using expected GTIN quantities.",
          "Attach parcels containing actual GTIN and serial pairs, or submit a validated bulk import.",
          "Wait for allocation confirmation, dispatch the confirmed SSCCs, and follow PPB reporting."
        ]
      },
      %{
        id: "bulk-migration",
        role: "Distributor",
        title: "Validate and submit a warehouse manifest",
        outcome: "Import many orders without allowing one bad shipment to corrupt valid work.",
        steps: [
          "Download the distributor manifest template and keep one serialized item per row.",
          "POST the CSV with mode=validate and correct every held row.",
          "POST the same logical file with mode=submit and a new idempotency key.",
          "Poll the job results or consume the job webhook; download CSV results for reconciliation.",
          "Retry only the held business references after correcting their data."
        ]
      },
      %{
        id: "reliable-integration",
        role: "Both roles",
        title: "Operate safely through timeouts and retries",
        outcome: "Avoid duplicate orders, serial batches, labels and dispatch events.",
        steps: [
          "Generate one idempotency key per logical POST and store it with the ERP transaction.",
          "Reuse the same key and byte-equivalent payload after a timeout. Keys are kept for 30 days.",
          "A request that failed does not use up its key: fix the cause and retry with the same key.",
          "Follow Location for every 202 response instead of submitting the operation again.",
          "Deduplicate webhook deliveries by event id and re-read the referenced resource.",
          "Store request IDs and external references for support and reconciliation."
        ]
      }
    ]
  end

  def openapi_yaml(server_url), do: Spec.openapi_yaml([%{url: server_url}])

  @doc "Sections whose endpoints at least one of `roles` may call."
  def sections(roles) do
    for section <- sections(),
        endpoints = Enum.filter(section.endpoints, &Enum.any?(&1.roles, fn r -> r in roles end)),
        endpoints != [],
        do: %{section | endpoints: endpoints}
  end

  def anchor(%{method: method, path: path}) do
    slug = path |> String.replace(~r/[^a-z0-9]+/i, "-") |> String.trim("-")
    String.downcase(method) <> "-" <> slug
  end

  def errors do
    [
      {400, "malformed_input / idempotency_key_required",
       "Bad JSON, or a POST without one Idempotency-Key."},
      {401, "unauthorized", "Missing, invalid, inactive or revoked key."},
      {403, "forbidden", "The integration lacks the grant this endpoint needs."},
      {404, "not_found", "Not found, or outside this integration's sites."},
      {409, "idempotency_conflict / reference_conflict / state_conflict / stock_conflict",
       "Changed replay, reused external reference, wrong state or stock moved."},
      {413, "request_too_large", "Body over the size limit (1 MiB by default)."},
      {422, "validation_failed", "A field failed validation; see details.fields."},
      {429, "rate_limited", "Write limit reached; wait Retry-After seconds."},
      {503, "upstream_unavailable", "GS1 could not be reached; retry later."}
    ]
  end

  defp sections do
    [
      %{
        id: "account",
        title: "Account and master data",
        intro: "Read who you are, where you may act from and the reference data you trade in.",
        endpoints: [
          ep(
            "GET",
            "/me",
            nil,
            @both,
            "Describe this integration: organization, role, grants and locations.",
            response:
              ~s|{"data": {"integration_id": "8c0e…", "namespace": "erp", "role": "manufacturer",
  "organization": {"id": 12, "name": "Acme Pharma"},
  "grants": ["events:read", "serial_batches:write"],
  "locations": [{"gln": "6164001000013", "name": "Ruaraka plant"}]}}|
          ),
          ep(
            "GET",
            "/locations",
            "locations:read",
            @both,
            "Sites and GLNs this integration may ship from.",
            response:
              ~s|{"data": [{"gln": "6164001000013", "name": "Ruaraka plant", "address": "Nairobi",
  "activities": ["manufacturing"], "gln_verified": true, "ppb_verification_status": "verified"}]}|
          ),
          ep(
            "GET",
            "/products",
            "products:read",
            [:manufacturer],
            "Your GTIN master, 100 per page. Filter with ?status=active.",
            response:
              ~s|{"data": [{"gtin": "06164001000026", "name": "Amoxicillin 500mg", "status": "active"}],
 "next_cursor": null}|
          ),
          ep("GET", "/products/{gtin}", "products:read", [:manufacturer], "One product by GTIN."),
          ep(
            "GET",
            "/gs1/gtin/{gtin}",
            "gs1:read",
            @both,
            "Verify any GTIN against the GS1 registry."
          ),
          ep(
            "GET",
            "/gs1/gln/{gln}",
            "gs1:read",
            @both,
            "Resolve a trading partner's GLN, on the platform first, then GS1.",
            response: ~s|{"data": {"gln": "6164001000033", "company": "Mediplus Distributors",
  "address": "Mombasa Rd", "po_box": null, "on_platform": true}}|
          ),
          ep(
            "POST",
            "/gs1/parse",
            "gs1:read",
            @both,
            "Turn a raw scanner read into GTIN, serial, lot, expiry and SSCC. No idempotency key needed.",
            request: ~s|{"scan": "(01)06164001000026(17)271231(10)LOT1(21)ABC123"}|,
            response:
              ~s|{"data": {"gtin": "06164001000026", "serial": "ABC123", "batch_no": "LOT1",
  "expiry_date": "2027-12-31", "production_date": null, "sscc": null, "gln": null}}|
          )
        ]
      },
      %{
        id: "manufacturing",
        title: "Serialization and packing",
        intro:
          "Issue serials for a lot through GS1, then aggregate them into shippers and pallets.",
        endpoints: [
          ep(
            "POST",
            "/serial-batches",
            "serial_batches:write",
            [:manufacturer],
            "Issue serials for a lot. Runs as a job: 202 with a Location to poll.",
            request: ~s|{"external_batch_id": "LOT-2026-114", "ship_from_gln": "6164001000013",
 "gtin": "06164001000026", "lot": "L114", "quantity": 5000,
 "production_date": "2026-12-01", "expiry_date": "2028-11-30"}|
          ),
          ep(
            "GET",
            "/serial-batches/{id}",
            "serial_batches:read",
            [:manufacturer],
            "Batch and generation state."
          ),
          ep(
            "GET",
            "/serial-batches/{id}/serials",
            "serial_batches:read",
            [:manufacturer],
            "Issued serials, 100 per page; packed tells you if one is in a shipper.",
            response:
              ~s|{"data": [{"serial": "A7K2P9", "state": "issued", "packed": false}], "next_cursor": "MTAx"}|
          ),
          ep(
            "POST",
            "/logistic-units",
            "logistic_units:write",
            [:manufacturer],
            "Pack serials into a shipper, or shipper SSCCs into a pallet. A parent SSCC is minted.",
            request: ~s|{"kind": "shipper", "external_unit_id": "CASE-0001",
 "ship_from_gln": "6164001000013", "destination_gln": "6164001000033",
 "serial_batch_id": "5b1d…", "serials": ["A7K2P9", "A7K2Q1"]}|
          ),
          ep(
            "GET",
            "/logistic-units/{id}",
            "logistic_units:read",
            [:manufacturer],
            "The confirmed SSCC and its contents."
          )
        ]
      },
      %{
        id: "shipping",
        title: "Orders, shipments and dispatch",
        intro:
          "Your ERP owns the order; Thamani Dawa allocates stock, dispatches and reports to PPB.",
        endpoints: [
          ep(
            "POST",
            "/orders",
            "orders:write",
            @both,
            "Create a draft order with expected quantities.",
            request: ~s|{"external_order_id": "ERP-001", "ship_from_gln": "6164001000013",
 "destination_gln": "6164001000033", "lines": [{"gtin": "06164001000026", "quantity": 2}]}|
          ),
          ep(
            "GET",
            "/orders",
            "orders:read",
            @both,
            "Find an order by ?external_order_id=…&ship_from_gln=…"
          ),
          ep("GET", "/orders/{id}", "orders:read", @both, "One order."),
          ep(
            "POST",
            "/orders/{order_id}/shipments",
            "shipments:write",
            @both,
            "Attach a manifest: parcels of items (distributor) or units by SSCC (manufacturer).",
            request: ~s|{"external_shipment_id": "SHIP-001",
 "units": [{"kind": "pallet", "sscc": "061640010000000057"}]}|
          ),
          ep(
            "GET",
            "/shipments",
            "shipments:read",
            @both,
            "Find a shipment by external reference."
          ),
          ep(
            "GET",
            "/shipments/{id}",
            "shipments:read",
            @both,
            "Shipment with allocation_state, physical_state and epcis_state."
          ),
          ep(
            "GET",
            "/outbound-shipments",
            "shipments:read",
            @both,
            "Shipments prepared in the portal or mobile app at your sites, newest first. Filter with ?status=shipped."
          ),
          ep(
            "GET",
            "/outbound-shipments/{id}",
            "shipments:read",
            @both,
            "One portal or mobile shipment, by an id such as distributor-4182."
          ),
          ep(
            "POST",
            "/shipments/{id}/dispatch",
            "shipments:dispatch",
            @both,
            "Record physical dispatch. Moves stock and queues the PPB shipping event.",
            request:
              ~s|{"event_time": "2026-12-02T09:35:00+03:00", "ssccs": ["061640010000000057"]}|
          ),
          ep(
            "POST",
            "/shipments/{id}/cancel",
            "shipments:write",
            @both,
            "Withdraw a shipment before dispatch. Frees its stock and the order's quantities. " <>
              "Returns 409 allocation_in_progress while GS1 labels are being issued; retry shortly.",
            request: ~s|{"reason": "Customer cancelled the order"}|
          ),
          ep(
            "POST",
            "/imports",
            "imports:write",
            [:distributor],
            "Bulk CSV or JSON intake. Use mode=validate first, then mode=submit."
          )
        ]
      },
      %{
        id: "warehouse",
        title: "Receiving, stock and write-offs",
        intro:
          "Receive deliveries into a warehouse, read stock, and request write-offs or supplier returns.",
        endpoints: [
          ep(
            "GET",
            "/receipts/incoming",
            "receipts:read",
            [:distributor],
            "Approved transfers from your own manufacturing sites addressed to ?ship_to_gln= and not yet received."
          ),
          ep(
            "POST",
            "/receipts",
            "receipts:write",
            [:distributor],
            "Receive a delivery: 1 to 100 SSCCs as one goods receipt, or a consignment_id from /receipts/incoming. " <>
              "Stock is booked and PPB is told. Send from_gln when the supplier is not on the platform. " <>
              "List serials that did not arrive in missing_serials: they stay out of stock and open a discrepancy.",
            request: ~s|{"ship_to_gln": "6164001000033", "ssccs": ["061640010000000057"],
 "from_gln": "6164001000013", "missing_serials": []}|,
            response:
              ~s|{"data": {"id": 812, "number": "GRN-2026-00812", "received_at": "2026-12-04T09:10:00Z",
  "ssccs": ["061640010000000057"], "consignment_id": null, "missing_serials": []}}|
          ),
          ep(
            "GET",
            "/receipts/{id}",
            "receipts:read",
            [:distributor],
            "A goods receipt: what was booked per SSCC, GTIN and lot, and units recorded as missing with their status."
          ),
          ep(
            "GET",
            "/stock",
            "stock:read",
            [:distributor],
            "Lots on hand at ?site_gln=, soonest expiry first. Filter ?filter=near_expiry or low.",
            response:
              ~s|{"data": [{"batch_id": 3301, "product_name": "Amoxicillin 500mg", "lot": "L114",
  "expiry_date": "2028-11-30", "units": 240, "opened": false, "needs_review": false}]}|
          ),
          ep(
            "POST",
            "/stock/resolve",
            "stock:read",
            [:distributor],
            "What a scan (SSCC or unit code) is at a site. No idempotency key needed.",
            request: ~s|{"site_gln": "6164001000033", "scan": "(00)061640010000000057"}|
          ),
          ep(
            "POST",
            "/disposals",
            "disposals:write",
            [:distributor],
            "Request an expiry write-off or a supplier return. It waits for an admin to approve it in the portal.",
            request:
              ~s|{"site_gln": "6164001000033", "kind": "supplier_return", "reason": "Damaged in transit",
 "items": [{"batch_id": 3301, "quantity": 12}]}|,
            response:
              ~s|{"data": {"id": 57, "kind": "supplier_return", "status": "pending", "items": [...]}}|
          ),
          ep(
            "GET",
            "/disposals/{id}",
            "disposals:read",
            [:distributor],
            "Status of a request: pending, approved or rejected (with rejection_reason)."
          )
        ]
      },
      %{
        id: "reporting",
        title: "PPB reporting and jobs",
        intro:
          "Follow every EPCIS event we send to the PPB Hub for you, and poll long-running jobs.",
        endpoints: [
          ep(
            "GET",
            "/events",
            "events:read",
            @both,
            "Your EPCIS events, newest first. Filter by ?type=shipping, ?state=rejected, ?since=ISO time.",
            response:
              ~s|{"data": [{"id": "1f3c…", "type": "shipping", "occurred_at": "2026-12-02T06:35:00Z",
  "epcis_state": "rejected", "attempts": 1,
  "rejection": {"source": "ppb_hub", "http_status": 400, "reason": "Unknown SGTIN"}}],
 "next_cursor": null}|
          ),
          ep(
            "GET",
            "/events/{id}",
            "events:read",
            @both,
            "One event including the EPCIS document sent."
          ),
          ep("GET", "/jobs/{id}", "jobs:read", @both, "State of an async job."),
          ep(
            "GET",
            "/jobs/{id}/results",
            "jobs:read",
            @both,
            "Paged job results; ?format=csv for a download."
          )
        ]
      },
      %{
        id: "gs1",
        title: "GS1 Kenya account",
        intro:
          "Read live from your GS1 Kenya member account, using the key stored in your organization settings.",
        endpoints: [
          ep(
            "GET",
            "/gs1/balance",
            "gs1:read",
            # The route checks only gs1:read, which distributors hold too
            # (docs/partner-api/SPEC-DRIFT.md).
            [:distributor, :manufacturer],
            "Your serialisation plan and how many codes you can still issue.",
            response:
              ~s|{"data": {"plan": "Standard", "status": "active", "quantity_limit": 100000,
  "generated": 42000, "remaining": 58000, "available": 58000, "next_billing_date": "2027-01-01"}}|
          ),
          ep(
            "GET",
            "/ssccs/{sscc}",
            "logistic_units:read",
            [:manufacturer],
            "What GS1 holds inside an SSCC you minted: every serial with GTIN, lot and dates.",
            response: ~s|{"data": {"sscc": "061640010000000057", "count": 24,
  "items": [{"gtin": "06164001000026", "serial": "A7K2P9", "lot": "L114",
             "production_date": "2026-12-01", "expiry_date": "2028-11-30"}]}}|
          )
        ]
      },
      %{
        id: "webhooks",
        title: "Webhooks",
        intro:
          "Get told when jobs finish, shipments dispatch and PPB accepts or rejects an event, instead of polling. " <>
            "Manage endpoints here or in the portal.",
        endpoints: [
          ep(
            "POST",
            "/webhooks",
            "webhooks:manage",
            @both,
            "Register an HTTPS endpoint. The signing secret is returned once.",
            request: ~s|{"url": "https://erp.example.com/hooks/thamani",
 "event_types": ["job.completed", "job.failed", "shipment.dispatched", "shipment.cancelled",
                 "event.confirmed", "event.rejected", "event.unknown"]}|,
            response: ~s|{"data": {"id": "b2c4…", "url": "https://erp.example.com/hooks/thamani",
  "event_types": ["job.completed"], "active": true, "secret": "whsec_…"}}|
          ),
          ep("GET", "/webhooks", "webhooks:manage", @both, "List your endpoints."),
          ep("PATCH", "/webhooks/{id}", "webhooks:manage", @both, "Pause or resume an endpoint.",
            request: ~s|{"active": false}|
          ),
          ep(
            "POST",
            "/webhooks/{id}/test",
            "webhooks:manage",
            @both,
            "Queue a signed webhook.test delivery to an active endpoint."
          ),
          ep("DELETE", "/webhooks/{id}", "webhooks:manage", @both, "Remove an endpoint."),
          ep(
            "GET",
            "/webhook-deliveries",
            "webhooks:manage",
            @both,
            "Delivery log, newest first. Filter with ?state=failed."
          ),
          ep(
            "POST",
            "/webhook-deliveries/{id}/redeliver",
            "webhooks:manage",
            @both,
            "Send a delivery again with the same event id."
          )
        ]
      }
    ]
  end

  def webhook_example do
    ~s|POST /hooks/thamani
Thamani-Signature: t=1764660900,v1=5f2b…
Thamani-Event-Id: 0b8e…
Thamani-Event-Type: shipment.dispatched

{"id": "0b8e…", "type": "shipment.dispatched", "created_at": "2026-12-02T06:35:00Z",
 "data": {"id": "…", "external_shipment_id": "SHIP-001", "physical_state": "dispatched",
          "epcis_state": "queued"}}|
  end

  def verify_example do
    ~s|# Python: verify before trusting the body
import hmac, hashlib, time

def verify(secret, header, raw_body):
    parts = dict(p.split("=", 1) for p in header.split(","))
    if abs(time.time() - int(parts["t"])) > 300:
        return False  # too old: possible replay
    signed = f"{parts['t']}.".encode() + raw_body
    expected = hmac.new(secret.encode(), signed, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, parts["v1"])|
  end

  defp ep(method, path, grant, roles, summary, opts \\ []) do
    %{
      method: method,
      path: path,
      grant: grant,
      roles: roles,
      summary: summary,
      request: opts[:request],
      response: opts[:response]
    }
  end
end
