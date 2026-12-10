defmodule ThamaniDawa.Repo.Migrations.RebuildFlatReceivedPlatformPallets do
  @moduledoc """
  Data repair. The mobile "receive sealed" endpoint used to store a pallet
  built in Thamani as one flat `:case` logistic unit with no shippers and,
  for sealed receipts, no stock serials, so it never showed under "Ship
  received SSCC".

  For each such unit this migration marks it a pallet, adds a child unit for
  every manufacturer shipper on it, and creates the missing stock serials
  from the manufacturer's records, each under its shipper.

  Pallets whose stock has already moved (a batch has less remaining than it
  received, or the unit isn't active) are left alone, because we can't tell
  which packs went.

  Plain SQL keeps this independent of the application's schemas.
  """
  use Ecto.Migration

  def up, do: Enum.each(statements(), &execute/1)

  @doc "The repair, statement by statement (also run by the tests)."
  def statements do
    [
      """
      CREATE TEMP TABLE flat_pallet_units ON COMMIT DROP AS
      SELECT u.id, u.organization_id, u.site_id, u.goods_receipt_id, p.id AS pallet_id
      FROM logistic_units u
      JOIN manufacturer_pallets p ON p.code = u.sscc
      WHERE u.kind = 'case'
        AND u.source = 'inbound'
        AND u.status = 'active'
        AND NOT EXISTS (SELECT 1 FROM logistic_units c WHERE c.parent_logistic_unit_id = u.id)
        AND NOT EXISTS (
          SELECT 1 FROM batches b
          WHERE b.organization_id = u.organization_id
            AND b.sscc = u.sscc
            AND b.remaining_quantity < b.quantity
        )
      """,
      """
      UPDATE logistic_units u
      SET kind = 'pallet', updated_at = now()
      FROM flat_pallet_units f
      WHERE u.id = f.id
      """,
      """
      INSERT INTO logistic_units
        (organization_id, sscc, kind, status, source, site_id, goods_receipt_id,
         parent_logistic_unit_id, inserted_at, updated_at)
      SELECT f.organization_id, s.code, 'case', 'active', 'inbound', f.site_id,
             f.goods_receipt_id, f.id, now(), now()
      FROM flat_pallet_units f
      JOIN manufacturer_shipper_ssccs s ON s.manufacturer_pallet_id = f.pallet_id
      ON CONFLICT (organization_id, sscc) DO NOTHING
      """,
      """
      INSERT INTO stock_serials
        (organization_id, site_id, batch_id, logistic_unit_id, goods_receipt_id,
         gtin, serial, status, inserted_at, updated_at)
      SELECT DISTINCT ON (f.organization_id, b.gtin, src.serial)
             f.organization_id, f.site_id, b.id, child.id, f.goods_receipt_id,
             b.gtin, src.serial, 'in_stock', now(), now()
      FROM flat_pallet_units f
      JOIN logistic_units pallet_unit ON pallet_unit.id = f.id
      JOIN manufacturer_shipper_ssccs s ON s.manufacturer_pallet_id = f.pallet_id
      JOIN logistic_units child
        ON child.organization_id = f.organization_id
       AND child.sscc = s.code
       AND child.parent_logistic_unit_id = f.id
      JOIN batches b
        ON b.organization_id = f.organization_id
       AND b.sscc = pallet_unit.sscc
       AND b.batch_no = s.batch
      JOIN LATERAL (
        SELECT ms.serial FROM manufacturer_serials ms
        WHERE ms.manufacturer_shipper_sscc_id = s.id
        UNION
        SELECT unnest(coalesce(s.packed_serials, ARRAY[]::varchar[]))
      ) src ON src.serial IS NOT NULL AND src.serial <> ''
      ON CONFLICT (organization_id, gtin, serial) DO UPDATE
        SET logistic_unit_id = EXCLUDED.logistic_unit_id,
            updated_at = now()
        WHERE stock_serials.logistic_unit_id IS NULL
           OR stock_serials.logistic_unit_id IN (SELECT id FROM flat_pallet_units)
      """
    ]
  end

  # The rebuilt structure is the correct one; there's nothing to undo.
  def down, do: :ok
end
