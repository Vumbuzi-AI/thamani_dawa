defmodule ThamaniDawa.Repo.Migrations.AddSerialsAllocatedAtToGenerationOperations do
  use Ecto.Migration

  def up do
    alter table(:manufacturer_generation_operations) do
      add :serials_allocated_at, :utc_datetime
    end

    execute """
    UPDATE manufacturer_generation_operations
    SET serials_allocated_at = updated_at
    WHERE serial_allocation_status = 'completed' AND serials_allocated_at IS NULL
    """
  end

  def down do
    alter table(:manufacturer_generation_operations) do
      remove :serials_allocated_at
    end
  end
end
