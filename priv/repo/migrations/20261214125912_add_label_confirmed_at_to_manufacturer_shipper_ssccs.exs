defmodule ThamaniDawa.Repo.Migrations.AddLabelConfirmedAtToManufacturerShipperSsccs do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_shipper_ssccs) do
      add :label_confirmed_at, :utc_datetime
    end
  end
end
