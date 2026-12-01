defmodule ThamaniDawa.Repo.Migrations.AddGenerationRequestIndexesAndBatchProgressFields do
  use Ecto.Migration

  def up do
    alter table(:manufacturer_generation_operations) do
      add :mode, :string
      add :request_status, :string
      add :last_error, :text
      add :last_error_reason, :string
      add :reconciled_at, :utc_datetime
      add :next_retry_at, :utc_datetime
      add :serials_confirmed_count, :integer, default: 0, null: false
      add :shippers_confirmed_count, :integer, default: 0, null: false
      add :generation_request_count, :integer, default: 0, null: false
    end

    alter table(:manufacturer_batches) do
      add :serials_generated_count, :integer, default: 0, null: false
      add :shippers_generated_count, :integer, default: 0, null: false
    end

    alter table(:manufacturer_shipper_ssccs) do
      add_if_not_exists :manufacturer_batch_id,
                        references(:manufacturer_batches, on_delete: :nilify_all)
    end

    flush()

    execute("""
    UPDATE manufacturer_batches b
    SET serials_generated_count = COALESCE(counts.cnt, 0)
    FROM (
      SELECT manufacturer_batch_id, COUNT(*)::integer AS cnt
      FROM manufacturer_serials
      GROUP BY manufacturer_batch_id
    ) counts
    WHERE b.id = counts.manufacturer_batch_id
      AND b.serials_generated_count = 0
    """)

    execute("""
    UPDATE manufacturer_batches b
    SET shippers_generated_count = COALESCE(counts.cnt, 0)
    FROM (
      SELECT sb.manufacturer_batch_id, COUNT(DISTINCT sb.manufacturer_shipper_sscc_id)::integer AS cnt
      FROM manufacturer_sscc_batches sb
      JOIN manufacturer_shipper_ssccs s ON s.id = sb.manufacturer_shipper_sscc_id
      WHERE s.status IN ('available', 'awaiting_verification', 'completed', 'in_transit', 'blocked')
      GROUP BY sb.manufacturer_batch_id
    ) counts
    WHERE b.id = counts.manufacturer_batch_id
      AND b.shippers_generated_count = 0
    """)

    execute("""
    UPDATE manufacturer_shipper_ssccs s
    SET manufacturer_batch_id = link.manufacturer_batch_id
    FROM (
      SELECT DISTINCT ON (manufacturer_shipper_sscc_id)
        manufacturer_shipper_sscc_id, manufacturer_batch_id
      FROM manufacturer_sscc_batches
      ORDER BY manufacturer_shipper_sscc_id, id ASC
    ) link
    WHERE s.id = link.manufacturer_shipper_sscc_id
      AND s.manufacturer_batch_id IS NULL
    """)

    execute("""
    UPDATE manufacturer_generation_operations o
    SET serials_confirmed_count = COALESCE((
      SELECT COUNT(*)::integer FROM manufacturer_serials s WHERE s.manufacturer_batch_id = o.manufacturer_batch_id
    ), 0),
    shippers_confirmed_count = COALESCE((
      SELECT COUNT(*)::integer
      FROM manufacturer_shipper_ssccs s
      WHERE s.generation_operation_id = o.id
    ), 0)
    WHERE o.serial_allocation_status = 'completed' OR o.sscc_allocation_status = 'completed'
    """)

    execute("""
    UPDATE manufacturer_generation_operations
    SET mode = CASE WHEN create_shippers THEN 'together' ELSE 'serials_only' END
    WHERE mode IS NULL
    """)

    execute("""
    CREATE INDEX IF NOT EXISTS manufacturer_serials_org_batch_serial_index
    ON manufacturer_serials (organization_id, manufacturer_batch_id, serial)
    """)

    execute("""
    CREATE INDEX IF NOT EXISTS manufacturer_serials_org_batch_id_index
    ON manufacturer_serials (organization_id, manufacturer_batch_id, id)
    """)

    execute("""
    CREATE INDEX IF NOT EXISTS manufacturer_shipper_ssccs_org_batch_inserted_index
    ON manufacturer_shipper_ssccs (organization_id, manufacturer_batch_id, inserted_at)
    """)

    execute("""
    CREATE INDEX IF NOT EXISTS manufacturer_shipper_ssccs_org_batch_id_index
    ON manufacturer_shipper_ssccs (organization_id, manufacturer_batch_id, id)
    """)

    execute("""
    CREATE INDEX IF NOT EXISTS manufacturer_generation_operations_org_status_index
    ON manufacturer_generation_operations (organization_id, status)
    """)
  end

  def down do
    drop_if_exists index(:manufacturer_generation_operations, [:organization_id, :status],
                     name: :manufacturer_generation_operations_org_status_index
                   )

    drop_if_exists index(
                     :manufacturer_shipper_ssccs,
                     [:organization_id, :manufacturer_batch_id, :id],
                     name: :manufacturer_shipper_ssccs_org_batch_id_index
                   )

    drop_if_exists index(
                     :manufacturer_shipper_ssccs,
                     [:organization_id, :manufacturer_batch_id, :inserted_at],
                     name: :manufacturer_shipper_ssccs_org_batch_inserted_index
                   )

    drop_if_exists index(:manufacturer_serials, [:organization_id, :manufacturer_batch_id, :id],
                     name: :manufacturer_serials_org_batch_id_index
                   )

    drop_if_exists index(
                     :manufacturer_serials,
                     [:organization_id, :manufacturer_batch_id, :serial],
                     name: :manufacturer_serials_org_batch_serial_index
                   )

    alter table(:manufacturer_shipper_ssccs) do
      remove_if_exists :manufacturer_batch_id, :bigint
    end

    alter table(:manufacturer_batches) do
      remove_if_exists :shippers_generated_count, :integer
      remove_if_exists :serials_generated_count, :integer
    end

    alter table(:manufacturer_generation_operations) do
      remove_if_exists :generation_request_count, :integer
      remove_if_exists :shippers_confirmed_count, :integer
      remove_if_exists :serials_confirmed_count, :integer
      remove_if_exists :next_retry_at, :utc_datetime
      remove_if_exists :reconciled_at, :utc_datetime
      remove_if_exists :last_error_reason, :string
      remove_if_exists :last_error, :text
      remove_if_exists :request_status, :string
      remove_if_exists :mode, :string
    end
  end
end
