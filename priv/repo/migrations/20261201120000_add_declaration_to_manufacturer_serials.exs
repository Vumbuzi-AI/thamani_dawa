defmodule ThamaniDawa.Repo.Migrations.AddDeclarationToManufacturerSerials do
  use Ecto.Migration

  def up do
    execute """
    ALTER TABLE manufacturer_serials
    ADD COLUMN IF NOT EXISTS manufacturer_serial_declaration_id bigint
    """

    execute """
    DO $$
    BEGIN
      IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'manufacturer_serials_manufacturer_serial_declaration_id_fkey'
      ) THEN
        ALTER TABLE manufacturer_serials
        ADD CONSTRAINT manufacturer_serials_manufacturer_serial_declaration_id_fkey
        FOREIGN KEY (manufacturer_serial_declaration_id)
        REFERENCES manufacturer_serial_declarations(id) ON DELETE SET NULL;
      END IF;
    END
    $$;
    """

    create_if_not_exists index(:manufacturer_serials, [:manufacturer_serial_declaration_id])
  end

  def down, do: :ok
end
