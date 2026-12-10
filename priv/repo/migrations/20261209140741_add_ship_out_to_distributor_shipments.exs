defmodule ThamaniDawa.Repo.Migrations.AddShipOutToDistributorShipments do
  use Ecto.Migration

  def up do
    alter table(:distributor_shipments) do
      add :shipped_at, :utc_datetime
      add :shipped_by_id, references(:users, on_delete: :nilify_all)
      add :pending_unpack, {:array, :map}, null: false, default: []
    end

    # Shipments approved before ship-out existed already sent their events.
    execute """
    UPDATE distributor_shipments
    SET shipped_at = approved_at, shipped_by_id = approved_by_id
    WHERE status = 'approved'
    """
  end

  def down do
    alter table(:distributor_shipments) do
      remove :pending_unpack
      remove :shipped_by_id
      remove :shipped_at
    end
  end
end
