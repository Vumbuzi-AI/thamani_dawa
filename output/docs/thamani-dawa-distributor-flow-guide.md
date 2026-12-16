# Distributor integration

Receive stock. Prepare the order. Confirm dispatch.

API 1.0.0 | Snapshot 15 December 2026 | Source revision c8e71f9

A compact field guide for distributor integrations connecting ERP and warehouse systems to Thamani Dawa. Receive approved inbound deliveries, inspect site stock, then create serialized shipment manifests and report physical dispatch.

## Workflow

### 01. Identify the receiving site

Operations: `getMe + listLocations`

Confirm distributor role, environment and approved warehouse GLNs.

### 02. Receive the goods

Operations: `listIncomingReceipts -> createReceipt`

Find an approved inbound delivery or submit received SSCCs. A successful receipt books stock and queues the receiving event.

### 03. Inspect available stock

Operations: `listStock + resolveStock`

Review quantities and expiry at the site. Resolve scanned identifiers against stock before allocation.

### 04. Prepare the shipment

Operations: `createOrder -> createShipment`

Submit parcels containing actual GTIN and serial pairs. Allocation runs asynchronously; wait for its confirmed job and SSCCs.

### 05. Report departure

Operations: `dispatchShipment -> getShipment`

Report the real dispatch time and confirmed SSCCs; inspect EPCIS submission state separately.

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

| `listIncomingReceipts` | `GET /receipts/incoming` | `receipts:read` |

| `createReceipt` | `POST /receipts` | `receipts:write` |

| `listStock` | `GET /stock` | `stock:read` |

| `resolveStock` | `POST /stock/resolve` | `stock:read` |

| `createOrder` | `POST /orders` | `orders:write` |

| `createShipment` | `POST /orders/{order_id}/shipments` | `shipments:write` |

| `getShipment` | `GET /shipments/{id}` | `shipments:read` |

| `dispatchShipment` | `POST /shipments/{id}/dispatch` | `shipments:dispatch` |

| `getJob` | `GET /jobs/{id}` | `jobs:read` |

| `listJobResults` | `GET /jobs/{id}/results` | `jobs:read` |

## Request examples

### Receive a delivery

```sh

curl --request POST "$TD_API_BASE/receipts" \
  -H "Authorization: Bearer $TD_API_KEY" \
  -H "Content-Type: application/json" \
  -H "Idempotency-Key: example-distributor-001" \
  --data @request.json

```

```json

{
  "ship_to_gln": "0614141000012",
  "from_gln": "0614141000029",
  "ssccs": [
    "061600000000000050"
  ]
}

```

A successful request returns 201 and the goods-receipt resource. The contract accepts 1-100 SSCCs or a consignment_id from listIncomingReceipts. Stock booking and receiving-event queuing are distinct from eventual PPB submission confirmation.

### Prepare parcels for an order

```json

{
  "external_shipment_id": "SHIP-001",
  "parcels": [
    {
      "external_parcel_id": "CASE-001",
      "items": [
        {
          "gtin": "00012345600012",
          "serial": "000042"
        }
      ]
    }
  ]
}

```

POST this manifest to /orders/{order_id}/shipments after createOrder succeeds. Distributor GS1 allocation returns 202 with the job Location. Wait for confirmed allocation before dispatching. Reservations alone do not move physical stock.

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

- [Role quickstart](https://docs.thamanidawa.com/quickstart/distributor)

- [OpenAPI contract](https://docs.thamanidawa.com/openapi.yaml)

- [MCP onboarding](https://docs.thamanidawa.com/mcp-server)

- [Machine-readable entry point](https://docs.thamanidawa.com/llms.txt)

## Export provenance

Generated from `docs/partner-api/openapi.yaml`, repository revision `c8e71f9`. SHA-256 `9a82b8f8e15e8a812a8a7dd0856db384daaf624e78564e2898116f6384bc20d0`. Public sample; no secrets, patient records, organization records or usage logs.
