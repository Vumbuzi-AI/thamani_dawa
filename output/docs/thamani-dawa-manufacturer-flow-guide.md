# Manufacturer integration

Serialize a lot. Pack the goods. Confirm dispatch.

API 1.0.0 | Snapshot 15 December 2026 | Source revision c8e71f9

A compact field guide for manufacturer integrations connecting an ERP or packing system to Thamani Dawa. The ERP owns the order; Thamani Dawa owns serialized stock, packaging, dispatch and the EPCIS outbox.

## Workflow

### 01. Identify the site

Operations: `getMe + listLocations`

Confirm manufacturer role, environment and approved manufacturing GLNs.

### 02. Issue serials

Operations: `createSerialBatch -> getJob`

Submit the product, lot, quantity and dates. Wait for the generation job to be confirmed.

### 03. Pack actual stock

Operations: `listSerials -> packLogisticUnit`

Page through issued serials. Pack shippers from distinct serials, then pallets from confirmed child SSCCs.

### 04. Prepare the shipment

Operations: `createOrder -> createShipment`

Create the order, then a manifest containing confirmed shipper or pallet SSCCs. Manufacturer manifests return 201.

### 05. Report departure

Operations: `dispatchShipment -> getShipment`

Report actual event time and all confirmed SSCCs. Follow physical_state and epcis_state independently.

## Before the first request

### Identity

Create a Partner API integration in the organization console. The integration role, approved sites and grants define access. The secret is displayed once; store it server-side and never in this export.

### Environment

Build against the sandbox first. Sandbox isolation requires a separately configured deployment, database and keys (TD_ENVIRONMENT=sandbox). A different hostname alone does not isolate data.

### Request conventions

Use HTTPS and Authorization: Bearer $TD_API_KEY. Keep GTINs, GLNs, serials and SSCCs as strings to preserve leading zeros. Send JSON with Content-Type: application/json.

### Capability discovery

Start with getMe, then listLocations for approved sites. Confirm the role, grants and environment returned by the API before writing. This guide is a public reference, not an authorization grant.

## Live operation reference

| Operation ID | Method and path | Grant |

| --- | --- | --- |

| `getMe` | `GET /me` | `none` |

| `listLocations` | `GET /locations` | `locations:read` |

| `createSerialBatch` | `POST /serial-batches` | `serial_batches:write` |

| `getSerialBatch` | `GET /serial-batches/{id}` | `serial_batches:read` |

| `listSerials` | `GET /serial-batches/{id}/serials` | `serial_batches:read` |

| `packLogisticUnit` | `POST /logistic-units` | `logistic_units:write` |

| `getLogisticUnit` | `GET /logistic-units/{id}` | `logistic_units:read` |

| `createOrder` | `POST /orders` | `orders:write` |

| `createShipment` | `POST /orders/{order_id}/shipments` | `shipments:write` |

| `getShipment` | `GET /shipments/{id}` | `shipments:read` |

| `dispatchShipment` | `POST /shipments/{id}/dispatch` | `shipments:dispatch` |

| `getJob` | `GET /jobs/{id}` | `jobs:read` |

| `listJobResults` | `GET /jobs/{id}/results` | `jobs:read` |

## Request examples

### Issue a serial batch

```sh

curl --request POST "$TD_API_BASE/serial-batches" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Content-Type: application/json" \
  -H "Idempotency-Key: example-manufacturer-001" \
  --data @request.json

```

```json

{
  "external_batch_id": "LOT-2026-114",
  "ship_from_gln": "0614141000012",
  "gtin": "00012345600012",
  "lot": "L114",
  "quantity": 5000,
  "production_date": "2026-12-01",
  "expiry_date": "2028-11-30"
}

```

The contract returns 202 with a Location header identifying the job. Store the job ID, wait for confirmation, then use getSerialBatch and listSerials to retrieve the generated stock.

### Pack a shipper after generation confirms

```json

{
  "kind": "shipper",
  "external_unit_id": "SHIPPER-001",
  "ship_from_gln": "0614141000012",
  "destination_gln": "0614141000029",
  "serial_batch_id": "c2f4a1d0-6b1e-4a53-8f9a-1d2e3c4b5a69",
  "serials": [
    "000001",
    "000002"
  ]
}

```

Use actual distinct serials from the confirmed batch. Packing is asynchronous (202). For a pallet, submit kind=pallet and confirmed child ssccs. The packing order_number is label metadata and does not create a business order or shipment.

## Reliable automation

### Idempotency

Persist a unique Idempotency-Key for each intended write. Retry the same request with the same key after uncertain transport failure. Use a new key for a new business action; do not change the payload behind a reused key. The header accepts 1-128 printable ASCII characters.

### Queued work

HTTP 202 means accepted, not completed. Save the resource IDs and Location header, then poll getJob. Read listJobResults when needed. Only use confirmed generated serials or confirmed logistics units in subsequent steps.

### Failures and retries

401: check credential validity and target environment. 403: request the missing scope or approved site. 409: inspect the conflicting business state before retrying. 422: correct the request data. 429: honor Retry-After and back off. Retain request IDs and resource references, not secrets.

### Physical events

Preparing a label or manifest never reports physical dispatch. Call dispatchShipment only when goods actually leave, with a whole-second event_time including an offset and the full set of confirmed SSCCs. Inspect EPCIS state separately from allocation and physical state.

## MCP

Public documentation MCP: https://docs.thamanidawa.com/mcp. Authenticated API MCP: https://api.thamanidawa.com/mcp, or https://sandbox-api.thamanidawa.com/mcp for a separately isolated sandbox. OAuth or Partner API bearer credentials act as one integration. Tool discovery respects role and grants. Write tools require mcp_writes_enabled. dispatchShipment is excluded from production MCP.

## Sources

- [Role quickstart](https://docs.thamanidawa.com/quickstart/manufacturer)

- [OpenAPI contract](https://docs.thamanidawa.com/openapi.yaml)

- [MCP onboarding](https://docs.thamanidawa.com/mcp-server)

- [Machine-readable entry point](https://docs.thamanidawa.com/llms.txt)

## Export provenance

Generated from `docs/partner-api/openapi.yaml`, repository revision `c8e71f9`. SHA-256 `9a82b8f8e15e8a812a8a7dd0856db384daaf624e78564e2898116f6384bc20d0`. Public sample; no secrets, patient records, organization records or usage logs.
