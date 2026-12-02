defmodule ThamaniDawa.Repo.Migrations.CreateManufacturerGenerationRequests do
  use Ecto.Migration

  def up do
    create table(:manufacturer_generation_requests) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false

      add :manufacturer_generation_operation_id,
          references(:manufacturer_generation_operations, on_delete: :delete_all),
          null: false

      add :manufacturer_batch_id, references(:manufacturer_batches, on_delete: :restrict),
        null: false

      add :manufacturer_product_id, references(:manufacturer_products, on_delete: :restrict),
        null: false

      add :kind, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :request_key, :string, null: false
      add :idempotency_key, :string
      add :chunk_index, :integer, null: false, default: 0
      add :shipper_index, :integer
      add :serial_count, :integer, null: false, default: 0
      add :shipper_count, :integer, null: false, default: 0
      add :units_per_shipper, :integer
      add :request_payload, :map
      add :response_payload, :map
      add :reconciliation_payload, :map
      add :allocated_serials, {:array, :string}, default: []
      add :allocated_ssccs, {:array, :string}, default: []
      add :error_message, :string
      add :error_reason, :string
      add :attempt_count, :integer, null: false, default: 0
      add :resend_count, :integer, null: false, default: 0
      add :local_serial_count_at_send, :integer, null: false, default: 0
      add :sent_at, :utc_datetime
      add :last_attempted_at, :utc_datetime
      add :reconciled_at, :utc_datetime
      add :completed_at, :utc_datetime
      add :lock_version, :integer, null: false, default: 1

      timestamps(type: :utc_datetime)
    end

    create index(:manufacturer_generation_requests, [:organization_id])
    create index(:manufacturer_generation_requests, [:manufacturer_generation_operation_id])
    create index(:manufacturer_generation_requests, [:manufacturer_batch_id])
    create index(:manufacturer_generation_requests, [:manufacturer_product_id])
    create index(:manufacturer_generation_requests, [:status])
    create index(:manufacturer_generation_requests, [:kind, :status])

    create unique_index(:manufacturer_generation_requests, [:request_key],
             name: :manufacturer_generation_requests_request_key_index
           )

    create unique_index(
             :manufacturer_generation_requests,
             [:manufacturer_generation_operation_id, :kind, :chunk_index],
             name: :manufacturer_generation_requests_operation_kind_chunk_index
           )

    execute("""
    CREATE INDEX manufacturer_generation_requests_inflight_lookup_index
    ON manufacturer_generation_requests (status, updated_at)
    WHERE status IN ('pending', 'sent', 'in_flight', 'reconciling', 'unknown', 'partial')
    """)

    execute("""
    CREATE UNIQUE INDEX manufacturer_generation_requests_one_in_flight_per_batch_index
    ON manufacturer_generation_requests (manufacturer_batch_id)
    WHERE status IN ('sent', 'in_flight', 'reconciling', 'unknown')
    """)
  end

  def down do
    drop index(:manufacturer_generation_requests, [:manufacturer_batch_id],
           name: :manufacturer_generation_requests_one_in_flight_per_batch_index
         )

    drop index(:manufacturer_generation_requests, [:status, :updated_at],
           name: :manufacturer_generation_requests_inflight_lookup_index
         )

    drop table(:manufacturer_generation_requests)
  end
end
