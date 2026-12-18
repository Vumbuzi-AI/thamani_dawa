# GS1 API requirements register

| Priority | Existing capability | Verified limitation | Affected workflow | Safe local behavior | Requested GS1 change |
| --- | --- | --- | --- | --- | --- |
| Critical | `create_sscc` | **Verified server-side** validation requires `order_number`, `to_address`, `facility_gln`, count and description. | Pallet labels for stock or destination-unassigned work. Serialization and shipper labels are unaffected. | Do not invent PO/destination; report a known blocked prerequisite, not reconciliation-required. | Permit stock-oriented independent SSCC allocation without a customer PO or final destination, or explicitly document a valid neutral value. |
| Critical | create endpoints | `create_serialised_datamatrix`, `create_sscc`, and `create_shipper_sscc` are non-idempotent and do not expose a caller request identity. | Timeout/restart during allocation. | Never blind-retry; retain durable intent and confirmed partial allocations. | Idempotency key/request reference, request-result lookup, and reconciliation support. |
| Critical | `get_sscc_contents` | It cannot know locally verified associations until a receiving sync API exists. | Distributor lookup and actual shipper exports. | Use locally verified contents; never overwrite them with empty remote results. | Idempotent receiving API for existing SGTIN→existing shipper SSCC and existing shipper SSCC→existing pallet SSCC relationships. |
| High | contents retrieval | Nested pallet content behavior is not documented. | Pallet downstream traceability. | Preserve local hierarchy. | Define nested pallet retrieval after synchronization. |
| Medium | `create_sscc` | One invocation allocates one SSCC; no documented independent bulk endpoint. | Large batch preparation. | Sequential durable allocation, preserving partial progress. | Optional bulk independent SSCC allocation with request identity. |
| High | `lookup_gcp` | The new GS1 Admin endpoint checks exact local company prefixes and lists their GLNs without the old 100-match search limit. Only absent prefixes fall back to Verified by GS1; the licence API supplies at most the licensee GLN, with `glns_complete:false`. | Verifying a contract manufacturer and discovering its locations. | Use the organization's token and the `lookup_gcp` approval; preserve inactive/not-found/provider-error distinctions and allow a known overseas GLN to be verified individually. | Deploy the endpoint and approve it for the member and SSO website before deploying this client. A full overseas GCP-to-GLNs directory remains unavailable. |
| High | Contract-manufacturing ship-from registration | Legacy GS1 deployments accept only member-owned origins. The new `register_contract_location` endpoint adds an exact GCP/GLN verified registration under the calling account; it uses existing `create_gln` API access and needs deployment on GS1 first. | Contract manufacturing labels under the product owner's account. | Register the exact factory GLN when saving a verified contract site, keep owner products/credentials, and stop if GS1 registration fails. Never substitute an owned GLN for the actual origin. | Deploy the new GS1 contract-location endpoints and their sandbox mirror before deploying the client bridge. No separate per-location approval is required. |

`create_serialised_datamatrix` is different: the inspected server implementation
does **not** include `order_number` in its required-parameter list when
`create_shippers` is false. The documentation marks it required, so the server
implementation is the currently verified behavior and should be re-confirmed
with the API team before production rollout.

## Allocation timing in this application

Product serialization always calls `create_serialised_datamatrix` with
`create_shippers: false`, even when the wizard's **Also create shipper labels**
option is on. That option is persisted in the durable generation operation and
batch before any GS1 request is made. The worker allocates all product serials
first, then mints final shippers one at a time inside the same durable run. Each
`create_shipper_sscc` call carries the next exact chunk of the GS1 serial
response, the verified destination GLN, and, when present, the customer PO. A
successful shipper is saved immediately as `completed` with its packed serials,
trade-item count, verification/completion timestamps, and pallet-eligible
party details. Its EPCIS packing event is recorded in the same local
transaction. No label scan is needed to confirm a generated shipper.

The wizard requires a positive, evenly dividing unit count per shipper and a
destination GLN chosen from the GS1 directory when this option is on. With the
option off, PO and destination remain optional and no shipper is created. The
batch can still be prepared for physical packing later; that step makes no GS1
call. When an uncertain response or a local save failure occurs after GS1
created a shipper, the operation is marked `reconciliation_required` and is
never blindly retried. A clear rejection fails the operation; earlier saved
shippers stay valid. A retried run resumes from saved database state and skips
serial chunks that already belong to a generated shipper.

The mobile during-packing flow remains a physical packing flow: after a full
scan it mints one shipper SSCC from the scanned serials and still requires the
applied label to be scanned for verification. Pallet SSCC allocation accepts
the PO and destination captured on completed shippers because `create_sscc`
genuinely requires them. Local verified contents and TrackIQ reporting remain
independent of the future GS1 aggregation-sync API.

These are requests for the GS1 API team, not endpoints implemented by this
application.
