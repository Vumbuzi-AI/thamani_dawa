defmodule ThamaniDawa.Repo.Migrations.AddBlockedReasonToManufacturerShipperSsccs do
  use Ecto.Migration

  def change do
    alter table(:manufacturer_shipper_ssccs) do
      add :blocked_reason, :string
    end
  end
end
