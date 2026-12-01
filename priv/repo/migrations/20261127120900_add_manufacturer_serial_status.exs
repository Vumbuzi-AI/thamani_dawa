defmodule ThamaniDawa.Repo.Migrations.AddManufacturerSerialStatus do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_serials) do
      add :status, :string, default: "available", null: false

      add :manufacturer_serial_declaration_id,
          references(:manufacturer_serial_declarations, on_delete: :nilify_all)
    end

    create index(:manufacturer_serials, [:manufacturer_serial_declaration_id])
  end
end
