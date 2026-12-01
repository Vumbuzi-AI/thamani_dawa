defmodule ThamaniDawa.Repo.Migrations.AddPackedAtToManufacturerShipperSsccs do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_shipper_ssccs) do
      add :packed_at, :utc_datetime
      add :packed_by_id, references(:users, on_delete: :nilify_all)
    end
  end
end
