defmodule ThamaniDawa.Repo.Migrations.AddManufacturerEpcisMode do
  use Ecto.Migration

  def up do
    alter table(:organizations) do
      add :manufacturer_epcis_mode, :string, null: false, default: "manual"
    end

    alter table(:manufacturer_serials) do
      add :commissioned_at, :utc_datetime
    end

    execute """
    UPDATE manufacturer_serials AS s
    SET commissioned_at = b.manufacturing_completed_at
    FROM manufacturer_batches AS b
    WHERE s.manufacturer_batch_id = b.id
      AND b.manufacturing_completed_at IS NOT NULL
      AND s.status <> 'unused'
    """
  end

  def down do
    alter table(:manufacturer_serials) do
      remove :commissioned_at
    end

    alter table(:organizations) do
      remove :manufacturer_epcis_mode
    end
  end
end
