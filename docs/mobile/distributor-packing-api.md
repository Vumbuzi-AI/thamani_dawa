# Distributor packing mobile API: packing model changes

See [Mobile permissions contract](permissions.md) for the effective permission
list returned at login and the permission required by each endpoint family.

This extends the distributor packing API (`/api/v1/distributor/mobile`, from
the `sean/api-sync-2026-11-23` branch). Sign-in, tokens, listing, search,
claim, release, submit and reopen are unchanged. What changes is how a
shipment is packed.

The server functions already exist in `ThamaniDawa.Distributor` on master.
The controller actions and routes below still have to be added to the
mobile controller.

## Who can pack a draft

Drafts are no longer assigned to a mobile user on the web. Any active mobile
user stationed at the shipment's origin site sees the draft in
`GET /shipments` and can claim it with `POST /shipments/:id/select`. Claiming
works as before: the first user to claim holds it until they release or
submit it.

## Three ways to pack

A shipment holds shippers. Each shipper now has a `kind`:

| kind | What it is | SSCC |
| --- | --- | --- |
| `new_shipper` | Loose units scanned into a new case (break bulk) | New SSCC issued on approval |
| `existing_shipper` | A received shipper, shipped with the same contents | New SSCC issued on approval; the original is retired |
| `existing_pallet` | A received pallet, shipped with the same contents | New SSCC issued on approval; the original is retired |
| `new_pallet` | Shippers of this shipment wrapped onto a new pallet | New SSCC issued on approval |

Every unit that leaves gets a new SSCC and label, whichever way it was
packed. The app never calculates contents. When it adds a received pallet or
shipper, the server puts every unit that SSCC still holds into the shipment.

### 1. Add a received pallet or shipper

When a full pallet or shipper SSCC is scanned, the app asks how it ships:
**Ship as received**, **Put on a new pallet** or **Break bulk**. Break bulk
is flow 2. The other two call:

```http
POST /api/v1/distributor/mobile/shipments/:id/units
{"sscc": "106141410000012345", "pack_as": "as_received"}
```

`pack_as` is `as_received` (default) or `new_pallet`.

- `as_received`: `201` returns the new shipper with `kind` `existing_pallet`
  or `existing_shipper`, `sscc: null` until approval, and its `items`.
- `new_pallet`: the unit goes onto the shipment's latest `new_pallet`, which
  is started if there is none. A received pallet goes on as its shippers
  (each an `existing_shipper`); one with no shippers returns
  `pallet_has_no_shippers`.

The unit must be at the shipment's origin site and must not have been
opened. `sscc` may be the bare 18 digits or carry the `00` AI.

Server function: `Distributor.add_unit(mobile_user, shipment_id, sscc, pack_as)`.

### 2. Break bulk into a new shipper

This is the existing flow. `POST /shipments/:id/shippers` creates a
`new_shipper`, then `POST /shippers/:shipper_id/items` scans units into it
with `raw_data_matrix`. Units can come from any received shipper. On
approval, the shipper each unit came from is marked **Opened** and can no
longer be shipped whole. So is the pallet that shipper sits on.

Scanning into a shipper that is not `new_shipper` returns `whole_unit`.

### 3. Wrap shippers onto a new pallet

```http
POST /api/v1/distributor/mobile/shipments/:id/pallets
{"shipper_ids": [41, 42, 43], "name": "Pallet 1"}
```

`201` returns the `new_pallet` shipper with its `children`. You can wrap
`new_shipper` and `existing_shipper` rows that are not already on a pallet.
You can't wrap a whole received pallet.

```http
DELETE /api/v1/distributor/mobile/pallets/:pallet_id
```

`204`. Takes the pallet apart; its shippers stay in the shipment.

Server functions: `Distributor.wrap_in_pallet(mobile_user, shipment_id, shipper_ids, attrs)`
and `Distributor.unwrap_pallet(mobile_user, pallet_id)`.

## Changes to existing endpoints

| Endpoint | Change |
| --- | --- |
| `DELETE /items/:item_id` | Refused with `whole_unit` for a unit inside a whole SSCC. Remove the whole unit with `DELETE /shippers/:shipper_id` instead. |
| `PATCH /items/:item_id` (move) | Allowed only between `new_shipper` rows. Otherwise `whole_unit`, or `invalid_shipper` for the target. |
| `DELETE /shippers/:shipper_id` | Deleting a `new_pallet` leaves its shippers in the shipment, unwrapped. |
| `POST /shipments/:id/submit` | New validation problem `empty_pallet` for a new pallet with no shippers on it. |

## Shipper payload

The shipper object gains three fields. A `new_pallet` has no `items`; its
contents are its `children`.

```json
{
  "id": 41,
  "sequence": 1,
  "kind": "existing_shipper",
  "name": "Shipper 106141410000012345",
  "sscc": "106141410000012345",
  "parent_shipper_id": 50,
  "unit_count": 12,
  "items": [ ... ]
}
```

Serializer change: add `kind: shipper.kind` and
`parent_shipper_id: shipper.parent_shipper_id` to `Serializer.shipper/1`.
For a `new_pallet`, also add `children` as a list of shipper ids.
Show the app's packing list as a tree: pallets, then the shippers on them,
then loose shippers.

## New error codes

All are `422` with the usual `{"error": {"code", "message"}}` envelope.

| code | When | Suggested message |
| --- | --- | --- |
| `unit_not_found` | No received unit with that SSCC at this site | "This SSCC isn't in stock at this warehouse." |
| `unit_opened` | The unit was opened by an earlier break bulk | "This unit has been opened. Scan its units one by one." |
| `unit_shipped` | The unit already went out | "This unit has already been shipped." |
| `unit_empty` | No units left in stock inside it | "There's nothing left in this unit." |
| `pallet_has_no_shippers` | `pack_as: new_pallet` on a pallet that has no shippers | "This pallet has no shippers to move." |
| `already_in_shipment` | It, its pallet, or a shipper on it is already in this shipment | "This unit is already in the shipment." |
| `whole_unit` | Scanning into, or removing a unit from, a whole SSCC | "This shipper ships whole, so its packs can't be changed. To change them, remove it and scan the packs into a new shipper." |
| `no_shippers` | Wrap called with no shipper ids | "Choose the shippers to put on the pallet." |
| `invalid_shipper` | A shipper can't be wrapped or moved to | "That shipper can't go on a pallet." |

Errors when scanning a pack into a shipper (`POST /shippers/:shipper_id/scans`).
Show the `message` to the packer and branch on `code`:

| code | When |
| --- | --- |
| `serial_already_shipped` | The pack is on another shipment |
| `parsed_mismatch` | The `gtin`, `batch`, `serial` or dates the app sent differ from, or are not in, `raw_data_matrix`. Send `raw_data_matrix` alone to avoid it |
| `unreadable` | `raw_data_matrix` is not a GS1 code, such as a bare serial |
| `missing_gtin` / `missing_serial` | The code lacks that element, such as an SSCC label scanned as a pack |
| `missing_data_matrix` | `raw_data_matrix` was empty or not sent |
| `gtin_not_found` | No product has that GTIN |
| `invalid_state` | The shipment is no longer a draft |

`POST /shipments/:id/stock/import` puts a received shipper's in-stock packs in a
`new_shipper`, so more packs can be scanned into it. A shipper added whole on
the web is an `existing_shipper` and can't be added to.

The existing codes `duplicate_scan` and `serial_already_shipped` also apply to
`POST /shipments/:id/units`, when a unit inside the SSCC was already scanned
or is in another shipment.

## Approval (web, for reference)

Approval runs on the web and is not part of this API, but the app shows its
outcome:

- A new SSCC is issued for every row: shippers first, then new pallets
  over their shippers' new SSCCs.
- Each SSCC is saved as soon as GS1 returns it. If GS1 fails part-way, the
  shipment stays `submitted`, and a retry issues only the SSCCs still missing.
- While an approval is running, reject and item removal return
  `approval_in_progress`.
- After approval, every received unit that gave up contents is unpacked in
  EPCIS (its original SSCC is retired). It is Opened while packs remain in
  it, and decommissioned once it is empty. The shipping event lists only the top-level
  SSCCs: pallets, and shippers not on a pallet.

## Supplier returns

A return to a supplier is a shipment with `is_return: true`. It appears in
`GET /shipments` and is claimed, packed and submitted like any other
shipment. The shipment payload gains two fields: `return_reason` (`expired`,
`near_expiry`, `damaged`, `recall`, `wrong_item`, `overstock` or `other`)
and `goods_receipt_id`. Show the app a "Return" badge and the reason.

When `goods_receipt_id` is set, only units received on that receipt can go
back. Submitting anything else fails with the validation problem
`not_from_receipt`. Intact received shippers or pallets go back with the same contents
through `POST /shipments/:id/units`, under a new SSCC. Loose units go into a new
shipper, which gets a new SSCC on approval.

Serializer change: add `return_reason` and `goods_receipt_id` to
`Serializer.shipment/1`.
