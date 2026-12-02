defmodule ThamaniDawa.Repo.Migrations.AddStockSerialsAndReceiptReview do
  use Ecto.Migration

  def change do
    create table(:stock_serials) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :site_id, references(:sites, on_delete: :nilify_all)
      add :batch_id, references(:batches, on_delete: :nilify_all)
      add :logistic_unit_id, references(:logistic_units, on_delete: :nilify_all)
      add :goods_receipt_id, references(:goods_receipts, on_delete: :nilify_all)
      add :gtin, :string, null: false
      add :serial, :string, null: false
      add :status, :string, null: false, default: "in_stock"

      timestamps(type: :utc_datetime)
    end

    create unique_index(:stock_serials, [:organization_id, :gtin, :serial])
    create index(:stock_serials, [:logistic_unit_id])
    create index(:stock_serials, [:batch_id])
    create index(:stock_serials, [:organization_id, :status])

    alter table(:goods_receipts) do
      add :needs_review, :boolean, null: false, default: false
      add :reviewed_at, :utc_datetime
      add :reviewed_by_id, references(:users, on_delete: :nilify_all)
    end

    create index(:goods_receipts, [:organization_id, :needs_review])
  end
end
