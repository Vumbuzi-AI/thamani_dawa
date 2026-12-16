# Flow documentation export - design handoff

Status: design previews and downloadable samples; application export behavior is not implemented by this work.

## Deliverables

- Manufacturer: `../pdf/thamani-dawa-manufacturer-flow-guide.pdf` and `thamani-dawa-manufacturer-flow-guide.md`.
- Distributor: `../pdf/thamani-dawa-distributor-flow-guide.pdf` and `thamani-dawa-distributor-flow-guide.md`.
- Four pages per PDF, with selectable text, 4 linked sources, API version, snapshot date, repository revision and source contract hash.
- Source: `docs/partner-api/openapi.yaml`, API version 1.0.0, snapshot 15 December 2026.

## Doop frames

Canvas: https://doop.design/c/LQFIZlhE35?page=OTgR3XKDpS

- Manufacturer export choices: `AmAaCKRYs6`.
- Distributor export choices: `55UFlWnUpR`.
- Manufacturer PDF cover: `pOVny85wiM`.
- Distributor PDF cover: `SluyM5k0gb`.

The export screens and covers use the canvas's TD token system and existing TD Button, Checkbox, Badge and PageHeader components. Brand Document Header, Footer and Detail Pair are shared with corporate templates. Brand Flow Step and Brand Export Summary are reusable additions.

## Proposed application behavior

1. Offer a flow export from the public docs. Visitors can choose Manufacturer or Distributor; this is a content filter, not an access grant.
2. Export PDF and a Markdown companion from the same structured documentation source. Keep actual operation IDs stable so agents can resolve them in OpenAPI and MCP discovery.
3. Include only operations marked live and matching the selected flow. Mark planned operations explicitly if a future export allows them; do not mix them silently into a runnable quickstart.
4. For a signed-in console export, default the selected flow to the organization's operating models. Private operation execution remains constrained by organization, site grants, credential grants and environment regardless of exported documentation.
5. Show contract version, snapshot date, source revision and working links to the latest docs, OpenAPI, llms.txt and MCP onboarding. A PDF is a snapshot, not proof that a capability is enabled.
6. Do not include bearer keys, OAuth tokens, webhook secrets, organization records, patient information, private request logs or authenticated response payloads in public exports.
7. Keep the PDF searchable and text-based with meaningful reading order. Do not ship full-page screenshots as technical documentation. Package Markdown beside it for LLM use.
8. Check pagination, missing fonts, code wrapping, link targets, text extraction and role/live-operation filtering before download.

## Reliability and MCP details preserved in the samples

- Idempotency keys are persisted per intended write; uncertain retries reuse the same key and payload.
- HTTP 202 is accepted work, not completion. Poll getJob and read listJobResults as required.
- Manufacturer manifests return 201; distributor allocation returns 202. Preparing labels or manifests does not dispatch physical goods.
- Sandbox isolation requires its own deployment, database and keys. A sandbox hostname alone is not isolation.
- Public docs MCP supplies reference material; API MCP requires OAuth or a scoped Partner API credential.
- MCP tool visibility follows integration role and grants. Writes also require mcp_writes_enabled; dispatchShipment is not exposed through production MCP.

## Validation

Both PDFs were reopened with pypdf and rendered with PDFium. Each has 4 pages and 4 link annotations. Manufacturer extraction contained 6,963 characters and all 13 selected operation IDs; distributor extraction contained 6,829 characters and all 12 selected operation IDs. Every selected operation was checked against the current source contract for live status and compatible role. All 8 rendered pages were visually reviewed for clipping, hierarchy, spacing, alignment and legibility.

No application source files were changed for these export samples.
