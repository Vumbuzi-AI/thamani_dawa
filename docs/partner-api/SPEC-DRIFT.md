# SPEC.md versus the code

Places where [SPEC.md](SPEC.md) and the running `/partner/v1` code disagree.
Until each one is decided, [openapi.yaml](openapi.yaml) follows the code.

## TODO: Idempotency-Key on every POST

- **SPEC.md** says every POST requires `Idempotency-Key`.
- **Code** does not require it on `POST /gs1/parse` and `POST /stock/resolve`
  (read-only lookups sent as POST), or on the webhook management calls
  (`POST /webhooks`, `PATCH /webhooks/{id}`, `DELETE /webhooks/{id}`,
  `POST /webhook-deliveries/{id}/redeliver`).
- **openapi.yaml** marks those six as keyless. The API MCP still sends a key on
  every write it makes, which the keyless routes ignore.
- **Decide:** require the key on the webhook writes (the lookups can stay
  keyless), or change SPEC.md.

## TODO: disposal kinds

- **SPEC.md** describes `POST /disposals` as "Destroy or expire", with supplier
  returns merged in as `kind: supplier_return`.
- **Code** accepts `kind: expiry` and `kind: supplier_return` only. There is no
  destroy kind.
- **openapi.yaml** documents `expiry` and `supplier_return`.
- **Decide:** add a destroy kind (for damage and other write-offs), or change
  SPEC.md.

## TODO: GET /products for both roles

- **SPEC.md** lists `GET /products` and `GET /products/{gtin}` for both roles.
- **Code** requires `products:read`, which only manufacturer integrations may
  hold (`Integration.allowed_grants/1`), so distributors always get 403.
- **openapi.yaml** marks both operations manufacturer-only.
- **Decide:** allow `products:read` for distributors, or change SPEC.md.

## TODO: GET /gs1/balance role

- **SPEC.md** lists `GET /gs1/balance` as manufacturer-only.
- **Code** checks only `gs1:read`, which distributors also hold, so a
  distributor integration passes the gate.
- **openapi.yaml** and the portal developer page list both roles for it.
- **Decide:** add a role check (manufacturer only), or change SPEC.md.

## Follow-up: per-operation error codes

The spec lists error codes once, globally, in `x-error-codes`. It does not say which codes each operation can return, so the docs reference pages show each operation's documented error statuses with a general meaning, not a per-operation code list. Adding an `x-error-codes` list (or response examples per code) to each operation would let the reference pages list the exact codes, as the design frame shows.

## Follow-up: EPCIS event per operation

The reference frame shows an "EPCIS event" section on write operations (for
example ObjectEvent · shipping on dispatch). The spec does not say which EPCIS
event each operation records: the event schemas exist, but no operation links to
one (no `x-epcis-event` or similar). The docs leave the section out rather than
guess. Add an `x-epcis-event` extension (event type, business step, disposition)
to each write operation that records one, and the reference page can render it.

