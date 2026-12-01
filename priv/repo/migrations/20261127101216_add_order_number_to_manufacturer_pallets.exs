defmodule ThamaniDawa.Repo.Migrations.AddOrderNumberToManufacturerPallets do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_pallets) do
      add :order_number, :string
    end
  end
end
