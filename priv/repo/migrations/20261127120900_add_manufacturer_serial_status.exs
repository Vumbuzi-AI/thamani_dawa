defmodule ThamaniDawa.Repo.Migrations.AddManufacturerSerialStatus do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_serials) do
      add :status, :string, default: "available", null: false
    end
  end
end
