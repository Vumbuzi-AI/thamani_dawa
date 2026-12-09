defmodule ThamaniDawa.Repo.Migrations.AddPickListToDistributorShipments do
  use Ecto.Migration

  def change do
    alter table(:distributor_shipments) do
      add :pick_list, {:array, :map}, null: false, default: []
    end
  end
end
