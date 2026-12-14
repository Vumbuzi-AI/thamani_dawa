# Mobile permissions contract

The server is the source of truth for mobile access. A mobile user receives an
explicit list of dotted permission keys. The app must use that list to hide or
disable unavailable modules, but it must still handle `403 forbidden` because
every protected endpoint is enforced server-side.

## Session payload

Successful login, token refresh, and `GET /me` return the permissions on the
session user:

```json
{
  "user": {
    "id": "42",
    "organization_type": "distributor",
    "permissions": ["dist.receive", "dist.view"]
  }
}
```

Store the latest `user.permissions` after login or refresh. Permission changes
revoke the user's current mobile sessions, so the next login always receives
the new list. Do not infer access from `role`; it is retained only as a legacy
display value.

## Manufacturer permissions

| Key | Mobile responsibility / endpoints |
| --- | --- |
| `mfg.view` | Read manufacturing batches and resolve scans. |
| `mfg.batch.parties.edit` | `PUT /api/v1/manufacturer/batches/:id/parties`. |
| `mfg.aggregate.shipper` | Open a box; scan, remove and save its serials. |
| `mfg.shippers.generate` | Request or assign a shipper SSCC in the aggregation-session API. |
| `mfg.aggregate.pallet` | List destinations, open/read a pallet, scan shippers, mint, verify or release it. |
| `mfg.shipment.prepare` | List pallets ready for dispatch. |
| `mfg.shipment.dispatch` | Ship a completed pallet. This also implies shipment preparation. |

Web-only manufacturer permissions such as `mfg.serials.generate` and
`mfg.labels.print` can still be assigned to web staff roles. They currently
have no mobile endpoint.

## Distributor permissions

| Key | Mobile responsibility / endpoints |
| --- | --- |
| `dist.view` | List/search/read shipments, labels, pick lists and packing slips. |
| `dist.receive` | All `/api/v1/distributor/receiving/*` endpoints. |
| `dist.shipment.prepare` | Claim/release a shipment and prepare its packing plan. |
| `dist.pack.shipper` | Resolve/import outbound stock; create/edit/remove shippers; scan, move or remove packs. |
| `dist.aggregate.pallet` | Create, populate, unwrap or remove shippers from outbound pallets. It implies shipper packing. |
| `dist.shipment.dispatch` | Submit a packed shipment. It implies shipment preparation. |
| `dist.returns` | Work with supplier/customer returns. Supplier returns appear in the normal shipment list and still require the relevant packing and dispatch permissions. No separate return-only mobile endpoint exists yet. |

Other distributor permissions (`dist.disposals`, `dist.stock.take`, and
`dist.customers.manage`) are currently web responsibilities and should not
create mobile navigation until matching mobile endpoints are introduced.

## Client rules

1. Build module navigation from `permissions`, never from organization type alone.
2. A screen that needs several operations may be visible with the read key, but each action button must check its specific key.
3. Treat `403 forbidden` as a stable authorization result: show “You do not have permission for this action,” refresh the session once, and do not retry the mutation automatically.
4. Treat unknown permission keys as disabled. This keeps older clients safe when the server adds a new capability.
5. Do not expand implied permissions locally. The server stores the expanded list and returns the effective keys.

## Suggested app modules

- Manufacturer shipper operator: `mfg.view`, `mfg.aggregate.shipper`, optionally `mfg.shippers.generate`.
- Manufacturer pallet operator: `mfg.view`, `mfg.aggregate.pallet`.
- Manufacturer dispatch officer: `mfg.view`, `mfg.shipment.prepare`, `mfg.shipment.dispatch`.
- Distributor receiving officer: `dist.view`, `dist.receive`.
- Distributor shipper packer: `dist.view`, `dist.pack.shipper`.
- Distributor pallet operator: `dist.view`, `dist.pack.shipper`, `dist.aggregate.pallet`.
- Distributor returns operator: `dist.view`, `dist.returns`, plus the packing/dispatch keys required by the return workflow.

