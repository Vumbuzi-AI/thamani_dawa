defmodule ThamaniDawa.Repo.Migrations.AddManufacturerBatchToEpcisEvents do
  use Ecto.Migration

  def up do
    alter table(:epcis_outbox_events) do
      add :manufacturer_batch_id, references(:manufacturer_batches, on_delete: :nilify_all)
    end

    create index(:epcis_outbox_events, [:manufacturer_batch_id])

    execute "DELETE FROM epcis_outbox_events WHERE status = 'blocked'"
  end

  def down do
    drop index(:epcis_outbox_events, [:manufacturer_batch_id])

    alter table(:epcis_outbox_events) do
      remove :manufacturer_batch_id
    end
  end
end
