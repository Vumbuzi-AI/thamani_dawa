# Mobile JSON API (`/api/v1`)

The mobile apps call `/api/v1`. Controllers live in
`lib/thamani_dawa_web/controllers/api/v1/` and call the same contexts as the
web portals, so the business rules stay in one place. Requests for every
endpoint below are in `docs/bruno/api-v1`.

## Conventions

- Success: `{"data": ...}`, plus `"meta"` on lists
  (`page`, `per_page`, `total`, `total_pages`; `?page=` and `?per_page=`,
  100 at most).
- Errors: `{"error": {"code", "message", "fields"?}}`. Apps branch on
  `code`; `fields` holds changeset errors on a 422 `validation_failed`.
- Staff writes need an `Idempotency-Key` header. A retry with the same key
  replays the first answer instead of doing the work twice.
- Ids in bodies can be numbers or numeric strings.

## Signing in

- Staff (every portal except packing): `POST /login` with email and
  password, `POST /token/refresh`, `POST /logout`, `GET /me`. `/me` lists
  the portals the user can open; the rules match `ThamaniDawaWeb.Portals`.
  `/me` also returns `capabilities`, the user's capability keys in their
  stored dotted form (`dist.receive`, `org.team.view`, ...) from
  `Authorization.scope_for_user/1`; admins hold every key for their
  organization's modules. Apps can hide what the server would refuse.
  `PATCH /me` with `name` and `email` is the web's account settings
  (`Accounts.update_profile`); roles and sites can't be changed there.
  Passwords need at least 6 characters, as on the web.
- Distributor packers: `POST /distributor/mobile/login` with `username` and
  `pin`, then `token/refresh`, `logout` and `me` under the same prefix.
  These are `Distributor.MobileUser` accounts with their own tokens
  (`Distributor.MobileAuth`: one-hour access, 30-day refresh). A staff
  token is refused on mobile routes, and a mobile token on staff routes.
  Wrong PINs lock the account (423) and repeated attempts are rate limited
  (429). `MobileAuth` now also signs in manufacturer packers, so the
  distributor routes check the organization still runs the distributor
  model: a packer from a manufacturer-only organization gets 403
  `account_inactive` at login, refresh and on every request.
- Manufacturer packers sign in under `/manufacturer` (`login`,
  `token/refresh`, `logout`, with an `X-Device-Id` header); see
  `ManufacturerSessionController` and `Plugs.ManufacturerApiAuth`.

## Catalog and warehouse stock

- `GET /products` takes `search`, `category` and `status` (`active` or
  `inactive`, the web's Status filter).
- `GET /products/:id` includes `undispatched` (warehouse batches not yet
  sent to a site) and `pending_receipt` (dispatched batches the site has
  not confirmed).
- Products expose `strength`, `pack_uom`, `units_per_pack`,
  `net_content_quantity` and `net_content_uom`. Batches expose `status`,
  `serials`, `sscc`, `logistic_unit_id`, `zone` and `bin`.
- `POST /products/:id/batches`:
  - with `site_id`: received straight at that site, auto-approved, and the
    EPCIS facility receipt fires;
  - no `site_id`, single-site organization: received at its only site;
  - no `site_id`, multi-site organization: received into warehouse stock,
    as on the web.
  - A `site_id` that is not a number is 422 `invalid_site_id`; another
    organization's site is 404.
- `POST /batches/:id/dispatch` with `site_id` and `quantity` moves
  warehouse stock to a site. A batch already at a site is 422
  `already_dispatched`.

## Usable stock

Pharmacy and lab stock lists leave out batches that are disaggregated,
returned or expired (expiry on or before today), matching the web.

## Lab transactions

- `GET /lab/transactions`: lab payments at the current site, newest first
  (pharmacy and sale payments are left out, as on the web).
- `GET /lab/transactions/:id`: the web's transaction detail and receipt:
  `payment`, `lab_order`, `patient`, `items` (one line per test with `name`,
  `qty` and `amount`) and `time`. Another site's payment is 404.
- Lab orders carry `reference` (`LO-YYYY-NNNN`, from `LabOrders.reference/1`;
  there is no stored column). Payments carry `order_type` and `sale_id`.
- `GET /pharmacy/transactions` now leaves out lab payments, matching the
  web's pharmacy transactions page.
- Refunds are not in the API: the web's Refund button is disabled
  ("Refunds are not available yet") and there is no context function.

## Stock takes and disposals

Site staff work at their current site under `/pharmacy/...` (medicine) or
`/lab/...` (lab consumables):

- Stock takes: `stock-takes`, `stock-takes/:id/items` (add a batch),
  `PUT stock-takes/:id/items/:item_id` (`counted_quantity`), `submit`,
  `reopen`.
- Disposals: `kind` is `expiry` (write-off) or `returned` (supplier
  return). Add batches with a `quantity`, then `submit` or `reopen`.

Admins approve under `/org/stock-takes` and `/org/disposals`
(`approve`, and `reject` with `rejection_reason`). The stock-take queue is
also open to staff holding `dist.stock_take`, as on the web's
`/org/stock-takes`. Approving a disposal
re-checks stock; if it moved since submission the answer is 409
`stock_changed`.

## Recalls

Admins list recalls that touch their stock with `GET /org/recalls`
(`?status=open|closed` filters by the recall's status) and acknowledge one with
`POST /org/recalls/holders/:id/acknowledge`.

## Distributor staff

Under `/distributor`, for distributor staff and admins in an organization on
the distributor model, holding `dist.view` (like the web portal). Staff
stationed at a warehouse only see that warehouse's receipts, discrepancies
and returns. Resolving a discrepancy needs `dist.receive`; return writes
need `dist.returns` (the contexts' scope checks).

- `GET receipts`, `GET receipts/:id`: goods receipts with their batches and
  discrepancies.
- `GET discrepancies` (open only), `POST discrepancies/:id/resolve` with
  `status` `found`, `lost` or `stolen`. Lost and stolen need
  `resolution_reference` and fire the EPCIS event. Optional `outcome`
  (`supplier_sending_balance`, `credit_note`, `write_off`) and
  `resolution_note` record how it was settled; both come back on every
  discrepancy.
- `GET`/`POST customers`, `GET`/`PATCH customers/:id`. Customers carry
  `orders` (`open_orders`, `order_count`, `last_order_at`, `last_shipment`),
  matched on GLN like the web's customers list; it is null without a GLN.
  `GET customers?search=` matches name, GLN or address. `GET customers/:id`
  adds `recent_orders`, the five newest shipments to that customer.
- Customer returns: `POST customer-returns` (`customer_id`, `reason`,
  `notes`, `document_reference`; `site_id` only for staff with no station),
  `POST :id/items`, `DELETE :id/items/:item_id`, `POST :id/receive`,
  `PUT :id/items/:item_id` with `condition` (`sellable`, `damaged`,
  `quarantine`), `POST :id/inspect`, `POST :id/complete`. Completing puts
  each item away as a new batch and fires the EPCIS receiving event.

- Consignments from the organization's own plants (needs `dist.receive`,
  current site must be a distribution site): `GET consignments` lists
  approved own-site shipments to that site not yet received
  (`Manufacturing.list_incoming_shipments/2`), each with its `shippers`.
  `POST consignments/:id/receive` posts them into stock
  (`GoodsReceipts.receive_consignment/3`) and returns the goods receipt
  (201, with `manufacturer_shipment_id`). Again is 409 `already_received`;
  expired lines 422 `expired_stock`; shippers missing GTIN/lot/expiry 422
  `incomplete_contents`.
- `GET balance` (needs `dist.billing`): the GS1 Kenya serialisation balance
  read live with the organization's member API key, as on the web's
  billing page. `{"balance": {...} | null, "error": null | {"code",
  "message"}}`; codes `unconfigured`, `unauthorized`, `forbidden`,
  `unavailable`. Plan changes stay on GS1 Kenya.

Completing a customer return currently answers 422 `epcis_unbuildable`:
master builds its EPCIS receiving event with no SSCCs, and the web refuses
it the same way.

Receiving a scanned delivery (`GoodsReceipts.receive_delivery`) is web only
for now; see the open questions in the pull request.

## Team and roles

- `GET /org/team` needs admin or `org.team.view`; each member carries
  `capabilities` and `org_role_ids`.
- `GET /org/roles` (admin or `org.roles.manage`): roles with `capabilities`,
  `preset_key`, `protected`, `member_count`.
- `POST /org/team` and `PATCH /org/team/:id` (admin or `org.roles.manage`)
  accept `org_role_ids` and call `Authorization.assign_roles/3`. A PATCH
  with only `org_role_ids` leaves the rest of the member alone. Your own
  roles: 403 `cannot_edit_self`; capabilities you don't hold: 403
  `cannot_grant_unheld_capability`; unknown ids: 422 `invalid_role`; the
  last role manager: 422 `last_roles_manager`. Creating, editing and
  deleting roles is web only.

## Distributor packing (mobile users)

Under `/distributor/mobile`, with a mobile token:

- `GET shipments` (claimed or submitted by me), `GET shipments/search?order_number=`
  (drafts I can claim), `GET shipments/:id`.
- `POST shipments/:id/select` claims a draft, `release` lets it go.
- `POST shipments/:id/shippers`, `PATCH`/`DELETE shippers/:shipper_id`.
- `POST shippers/:shipper_id/items` with `raw_data_matrix` scans a pack.
  `DELETE items/:item_id` removes it; `PATCH items/:item_id` with
  `shipper_id` moves it.
- `POST shipments/:id/submit`, `POST shipments/:id/reopen`.

Writes answer with the whole shipment so the app redraws once. Mobile routes
don't take an `Idempotency-Key` yet, because the replay store is keyed to
staff users.
