defmodule ThamaniDawa.Repo.Migrations.BackfillShipperSsccStatuses do
  use Ecto.Migration

  def up do
    execute """
    UPDATE manufacturer_shipper_ssccs
    SET status = 'completed',
        completed_at = COALESCE(completed_at, updated_at)
    WHERE status = 'available'
      AND (
        EXISTS (
          SELECT 1
          FROM manufacturer_serials
          WHERE manufacturer_serials.manufacturer_shipper_sscc_id = manufacturer_shipper_ssccs.id
        )
        OR (
          packed_serials IS NOT NULL
          AND cardinality(packed_serials) > 0
        )
      )
    """

    execute """
    UPDATE manufacturer_shipper_ssccs
    SET status = 'in_transit'
    WHERE status != 'blocked'
      AND EXISTS (
      SELECT 1
      FROM manufacturer_shipment_items
      INNER JOIN manufacturer_shipments
        ON manufacturer_shipments.id = manufacturer_shipment_items.manufacturer_shipment_id
      WHERE manufacturer_shipment_items.manufacturer_shipper_sscc_id = manufacturer_shipper_ssccs.id
        AND manufacturer_shipments.status = 'approved'
    )
    """

    execute """
    UPDATE manufacturer_pallets
    SET status = 'in_transit'
    WHERE EXISTS (
      SELECT 1
      FROM manufacturer_shipper_ssccs
      INNER JOIN manufacturer_shipment_items
        ON manufacturer_shipment_items.manufacturer_shipper_sscc_id = manufacturer_shipper_ssccs.id
      INNER JOIN manufacturer_shipments
        ON manufacturer_shipments.id = manufacturer_shipment_items.manufacturer_shipment_id
      WHERE manufacturer_shipper_ssccs.manufacturer_pallet_id = manufacturer_pallets.id
        AND manufacturer_shipments.status = 'approved'
    )
    """

    execute """
    UPDATE manufacturer_shipper_ssccs
    SET status = 'available'
    WHERE status = 'assigned'
    """
  end

  def down do
    :ok
  end
end
