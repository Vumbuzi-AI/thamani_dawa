defmodule ThamaniDawa.Repo.Migrations.AddManufacturerShipmentToGoodsReceipts do
  use Ecto.Migration

  def change do
    alter table(:goods_receipts) do
      add :manufacturer_shipment_id, references(:manufacturer_shipments, on_delete: :nilify_all)
    end

    create unique_index(:goods_receipts, [:manufacturer_shipment_id])
  end
end
