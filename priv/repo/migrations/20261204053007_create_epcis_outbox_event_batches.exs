defmodule ThamaniDawa.Repo.Migrations.CreateEpcisOutboxEventBatches do
  use Ecto.Migration

  def up do
    create table(:epcis_outbox_event_batches, primary_key: false) do
      add :outbox_event_id, references(:epcis_outbox_events, on_delete: :delete_all),
        null: false

      add :manufacturer_batch_id, references(:manufacturer_batches, on_delete: :delete_all),
        null: false
    end

    create unique_index(:epcis_outbox_event_batches, [:outbox_event_id, :manufacturer_batch_id])
    create index(:epcis_outbox_event_batches, [:manufacturer_batch_id])

    execute """
    INSERT INTO epcis_outbox_event_batches (outbox_event_id, manufacturer_batch_id)
    SELECT DISTINCT x.event_id, x.batch_id FROM (
      SELECT e.id AS event_id, e.manufacturer_batch_id AS batch_id
      FROM epcis_outbox_events e
      WHERE e.manufacturer_batch_id IS NOT NULL

      UNION ALL
      SELECT e.id, sh.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_shipper_ssccs sh ON sh.id = e.source_id
      WHERE e.source_type = 'manufacturer_shipper_sscc'

      UNION ALL
      SELECT e.id, sh.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_shipper_ssccs sh ON sh.manufacturer_pallet_id = e.source_id
      WHERE e.source_type = 'manufacturer_pallet'

      UNION ALL
      SELECT e.id, sh.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_shipment_items i ON i.manufacturer_shipment_id = e.source_id
      JOIN manufacturer_shipper_ssccs sh ON sh.id = i.manufacturer_shipper_sscc_id
      WHERE e.source_type = 'manufacturer_shipment'

      UNION ALL
      SELECT e.id, s.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_serials s ON s.manufacturer_shipper_sscc_id = e.source_id
      WHERE e.source_type = 'manufacturer_shipper_sscc'

      UNION ALL
      SELECT e.id, sb.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_sscc_batches sb ON sb.manufacturer_shipper_sscc_id = e.source_id
      WHERE e.source_type = 'manufacturer_shipper_sscc'

      UNION ALL
      SELECT e.id, s.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_shipper_ssccs sh ON sh.manufacturer_pallet_id = e.source_id
      JOIN manufacturer_serials s ON s.manufacturer_shipper_sscc_id = sh.id
      WHERE e.source_type = 'manufacturer_pallet'

      UNION ALL
      SELECT e.id, sb.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_shipper_ssccs sh ON sh.manufacturer_pallet_id = e.source_id
      JOIN manufacturer_sscc_batches sb ON sb.manufacturer_shipper_sscc_id = sh.id
      WHERE e.source_type = 'manufacturer_pallet'

      UNION ALL
      SELECT e.id, s.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_shipment_items i ON i.manufacturer_shipment_id = e.source_id
      JOIN manufacturer_serials s ON s.manufacturer_shipper_sscc_id = i.manufacturer_shipper_sscc_id
      WHERE e.source_type = 'manufacturer_shipment'

      UNION ALL
      SELECT e.id, sb.manufacturer_batch_id
      FROM epcis_outbox_events e
      JOIN manufacturer_shipment_items i ON i.manufacturer_shipment_id = e.source_id
      JOIN manufacturer_sscc_batches sb
        ON sb.manufacturer_shipper_sscc_id = i.manufacturer_shipper_sscc_id
      WHERE e.source_type = 'manufacturer_shipment'
    ) x
    JOIN manufacturer_batches b ON b.id = x.batch_id
    WHERE x.batch_id IS NOT NULL
    """

    execute """
    UPDATE epcis_outbox_events e
    SET manufacturer_batch_id = l.batch_id
    FROM (
      SELECT outbox_event_id, MIN(manufacturer_batch_id) AS batch_id
      FROM epcis_outbox_event_batches
      GROUP BY outbox_event_id
    ) l
    WHERE l.outbox_event_id = e.id AND e.manufacturer_batch_id IS NULL
    """
  end

  def down do
    drop table(:epcis_outbox_event_batches)
  end
end
