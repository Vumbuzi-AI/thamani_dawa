defmodule ThamaniDawa.Repo.Migrations.CreateGoodsReceiptWriteOffs do
  use Ecto.Migration

  def change do
    create table(:goods_receipt_write_offs) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :goods_receipt_id, references(:goods_receipts, on_delete: :delete_all), null: false
      add :product_id, references(:products, on_delete: :nilify_all)
      add :site_id, references(:sites, on_delete: :nilify_all)
      add :kind, :string, null: false
      add :gtin, :string
      add :batch_no, :string
      add :sscc, :string
      add :expiry_date, :date
      add :quantity, :integer, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:goods_receipt_write_offs, [:goods_receipt_id])
  end
end
