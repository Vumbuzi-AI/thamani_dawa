defmodule ThamaniDawa.Repo.Migrations.AddPartiesToManufacturerShipperRepacks do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_shipper_repacks) do
      add :parties, :map
    end
  end
end
