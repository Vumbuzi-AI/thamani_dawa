defmodule ThamaniDawa.Repo.Migrations.AddManufacturerSerialsWrittenOffIndex do
  use Ecto.Migration

  def change do
    create index(:manufacturer_serials, [:organization_id, :manufacturer_batch_id],
             where: "manufacturer_shipper_sscc_id IS NULL AND status IN ('damaged', 'unused')",
             name: :manufacturer_serials_written_off_index
           )
  end
end
